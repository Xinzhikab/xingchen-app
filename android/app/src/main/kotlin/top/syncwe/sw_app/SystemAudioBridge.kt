package top.syncwe.sw_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.OrientationAwareScreenCapturer
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryCodec
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * Android 10+ 手机内部音频采集（AudioPlaybackCapture）与远端 PCM 实时播放桥。
 *
 * 采样参数：24kHz / 单声道 / 16-bit PCM，每帧 20ms = 480 samples = 960 bytes。
 * - 发送端：从当前 flutter_webrtc 屏幕共享的 OrientationAwareScreenCapturer 复用已授权的 MediaProjection，
 *   采集 USAGE_MEDIA / USAGE_GAME / USAGE_UNKNOWN 音频，经 EventChannel 推送给 Dart 层的 WebRTC DataChannel。
 * - 接收端：通过零拷贝 BinaryCodec BasicMessageChannel 接收 PCM 帧，在独立线程写入 AudioTrack（USAGE_MEDIA）播放。
 */
class SystemAudioBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {

    companion object {
        private const val TAG = "SystemAudioBridge"
        const val EVENT_CHANNEL = "top.syncwe.sw_app/screen_audio_stream"
        const val PLAY_CHANNEL = "top.syncwe.sw_app/screen_audio_play"
        private const val SAMPLE_RATE = 24000
        private const val FRAME_BYTES = 960 // 20ms @ 24kHz mono 16-bit
        private const val MAX_PLAY_QUEUE = 12 // 最多缓存 240ms，防网络抖动堆积延迟
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private val playChannel = BasicMessageChannel(messenger, PLAY_CHANNEL, BinaryCodec.INSTANCE)

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    // ---- 采集端 ----
    private val capturing = AtomicBoolean(false)
    private var captureThread: Thread? = null
    private var audioRecord: AudioRecord? = null

    // ---- 播放端 ----
    private val playing = AtomicBoolean(false)
    private var playThread: Thread? = null
    private var audioTrack: AudioTrack? = null
    private val playQueue = LinkedBlockingQueue<ByteArray>(MAX_PLAY_QUEUE)
    @Volatile
    private var playbackMuted: Boolean = false

    init {
        eventChannel.setStreamHandler(this)
        playChannel.setMessageHandler { message, reply ->
            if (message != null && !playbackMuted) {
                val len = message.remaining()
                if (len > 0) {
                    val bytes = ByteArray(len)
                    message.get(bytes)
                    enqueuePlayFrame(bytes)
                }
            }
            reply.reply(null)
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    /**
     * 启动手机内部音频采集（必须先由 flutter_webrtc 启动屏幕共享并拿到 trackId）。
     */
    fun startCapture(trackId: String): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return mapOf("ok" to false, "error" to "手机内部音频采集需要 Android 10 及以上系统")
        }
        val hasAudioPerm = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasAudioPerm) {
            return mapOf("ok" to false, "error" to "需要录音权限才能采集手机内部音频")
        }

        stopCapture()

        val projection = findActiveMediaProjection(trackId)
            ?: return mapOf("ok" to false, "error" to "未找到活跃的录屏会话，请重新开启屏幕共享")

        return try {
            val captureConfig = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()

            val audioFormat = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(SAMPLE_RATE)
                .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .build()

            val minBuf = AudioRecord.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            ).coerceAtLeast(FRAME_BYTES * 2)

            val record = AudioRecord.Builder()
                .setAudioFormat(audioFormat)
                .setBufferSizeInBytes((minBuf * 2).coerceAtLeast(FRAME_BYTES * 4))
                .setAudioPlaybackCaptureConfig(captureConfig)
                .build()

            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                return mapOf("ok" to false, "error" to "系统音频采集初始化失败")
            }

            audioRecord = record
            capturing.set(true)
            record.startRecording()

            captureThread = Thread({
                runCaptureLoop(record)
            }, "sw-sys-audio-cap").apply {
                priority = Thread.MAX_PRIORITY
                start()
            }
            Log.i(TAG, "system audio capture started (trackId=$trackId, ${SAMPLE_RATE}Hz mono)")
            mapOf("ok" to true)
        } catch (e: Throwable) {
            Log.w(TAG, "startCapture failed: ${e.message}", e)
            stopCapture()
            mapOf("ok" to false, "error" to (e.message ?: "启动手机音频采集失败"))
        }
    }

    fun stopCapture() {
        capturing.set(false)
        val rec = audioRecord
        audioRecord = null
        try {
            rec?.stop()
        } catch (_: Throwable) {}
        try {
            rec?.release()
        } catch (_: Throwable) {}
        val t = captureThread
        captureThread = null
        if (t != null && t !== Thread.currentThread()) {
            try {
                t.join(250)
            } catch (_: Throwable) {}
        }
    }

    fun setPlaybackMuted(muted: Boolean) {
        playbackMuted = muted
        if (muted) {
            playQueue.clear()
        }
    }

    fun stopPlayback() {
        playing.set(false)
        playQueue.clear()
        val t = playThread
        playThread = null
        t?.interrupt()
        val track = audioTrack
        audioTrack = null
        try {
            track?.pause()
            track?.flush()
            track?.stop()
        } catch (_: Throwable) {}
        try {
            track?.release()
        } catch (_: Throwable) {}
    }

    fun release() {
        stopCapture()
        stopPlayback()
        eventChannel.setStreamHandler(null)
        playChannel.setMessageHandler(null)
    }

    private fun runCaptureLoop(record: AudioRecord) {
        val buf = ByteArray(FRAME_BYTES)
        var silentStreak = 0
        while (capturing.get()) {
            val read = try {
                record.read(buf, 0, FRAME_BYTES)
            } catch (_: Throwable) {
                break
            }
            if (read <= 0) {
                if (read < 0) break
                continue
            }
            // 静音门限：连续 15 帧（300ms）全静音时暂停发包省流量，一旦有声音立刻恢复
            var peak = 0
            var i = 0
            while (i + 1 < read) {
                val sample = (buf[i].toInt() and 0xFF) or (buf[i + 1].toInt() shl 8)
                val signed = if (sample >= 32768) sample - 65536 else sample
                val a = abs(signed)
                if (a > peak) peak = a
                i += 2
            }
            if (peak < 16) {
                silentStreak++
                if (silentStreak > 15) continue
            } else {
                silentStreak = 0
            }

            val sink = eventSink ?: continue
            val chunk = buf.copyOf(read)
            mainHandler.post {
                try {
                    sink.success(chunk)
                } catch (_: Throwable) {}
            }
        }
    }

    private fun enqueuePlayFrame(frame: ByteArray) {
        if (!playing.get()) {
            ensurePlaybackStarted()
        }
        if (!playing.get()) return
        if (!playQueue.offer(frame)) {
            playQueue.poll() // 丢弃最旧一帧保持实时低延迟
            playQueue.offer(frame)
        }
    }

    @Synchronized
    private fun ensurePlaybackStarted() {
        if (playing.get()) return
        try {
            val minBuf = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            ).coerceAtLeast(FRAME_BYTES * 3)

            val track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(SAMPLE_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build(),
                )
                .setBufferSizeInBytes((minBuf * 2).coerceAtLeast(FRAME_BYTES * 6))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()

            if (track.state != AudioTrack.STATE_INITIALIZED) {
                track.release()
                return
            }
            track.play()
            audioTrack = track
            playing.set(true)
            playThread = Thread({
                runPlaybackLoop(track)
            }, "sw-sys-audio-play").apply {
                priority = Thread.MAX_PRIORITY
                start()
            }
            Log.i(TAG, "system audio playback started (${SAMPLE_RATE}Hz mono)")
        } catch (e: Throwable) {
            Log.w(TAG, "ensurePlaybackStarted failed: ${e.message}")
            stopPlayback()
        }
    }

    private fun runPlaybackLoop(track: AudioTrack) {
        while (playing.get()) {
            val frame = try {
                playQueue.poll(300, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                break
            } ?: continue
            if (playbackMuted) continue
            try {
                track.write(frame, 0, frame.size)
            } catch (_: Throwable) {
                break
            }
        }
    }

    /**
     * 从 flutter_webrtc 当前活跃的 OrientationAwareScreenCapturer 获取已授权的 MediaProjection 实例。
     * flutter_webrtc 的 proguard-rules.pro 已完整保留 com.cloudwebrtc.webrtc.**。
     */
    private fun findActiveMediaProjection(trackId: String): MediaProjection? {
        repeat(6) { attempt ->
            try {
                val plugin = FlutterWebRTCPlugin.sharedSingleton ?: return null
                val mchField = plugin.javaClass.getDeclaredField("methodCallHandler")
                mchField.isAccessible = true
                val mch = mchField.get(plugin) ?: return null

                val gumField = mch.javaClass.getDeclaredField("getUserMediaImpl")
                gumField.isAccessible = true
                val gum = gumField.get(mch) ?: return null

                val capMapField = gum.javaClass.getDeclaredField("mVideoCapturers")
                capMapField.isAccessible = true
                @Suppress("UNCHECKED_CAST")
                val capMap = capMapField.get(gum) as? Map<*, *> ?: return null

                // 优先按 trackId 查找，兜底遍历寻找任意活跃的 OrientationAwareScreenCapturer
                val candidates = ArrayList<Any>()
                if (trackId.isNotEmpty()) {
                    capMap[trackId]?.let { candidates.add(it) }
                }
                for (v in capMap.values) {
                    if (v != null && !candidates.contains(v)) {
                        candidates.add(v)
                    }
                }

                for (info in candidates) {
                    val capturerField = info.javaClass.getDeclaredField("capturer")
                    capturerField.isAccessible = true
                    val capturer = capturerField.get(info)
                    if (capturer is OrientationAwareScreenCapturer) {
                        val mpField = capturer.javaClass.getDeclaredField("mediaProjection")
                        mpField.isAccessible = true
                        val mp = mpField.get(capturer) as? MediaProjection
                        if (mp != null) return mp
                    }
                }
            } catch (e: Throwable) {
                Log.w(TAG, "findActiveMediaProjection attempt=$attempt err=${e.message}")
            }
            try {
                Thread.sleep(80)
            } catch (_: InterruptedException) {
                return null
            }
        }
        return null
    }
}
