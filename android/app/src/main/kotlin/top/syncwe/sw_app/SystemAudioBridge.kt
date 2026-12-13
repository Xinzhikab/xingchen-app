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
import android.os.Process
import android.util.Log
import androidx.core.content.ContextCompat
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.OrientationAwareScreenCapturer
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryCodec
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import java.lang.reflect.Constructor
import java.lang.reflect.Method
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.abs
import kotlin.math.max

/**
 * 方案 B（真·系统双通道）音频与高帧率录屏控制桥：
 * - 人声语音：走 WebRTC 标准通话轨道（`USAGE_VOICE_COMMUNICATION` / 系统「通话音量」）。
 * - 共享视频/App 声音：走独立预协商通道 `sw-sys-audio`（id=7, PR-SCTP 120ms 有序）→
 *   接收端由独立 `AudioTrack(USAGE_MEDIA, CONTENT_TYPE_MUSIC)` 播放（系统「媒体音量」），
 *   系统音量面板里通话音量与媒体音量彻底分离、各调各的！
 *
 * 流畅度保障：
 * 1. 零主线程 / 零 Dart 跳转直发：采集线程（URGENT_AUDIO）直接通过缓存反射调用原生 WebRTC
 *    `DataChannel.send()`，切后台刷抖音/B站/打游戏不卡音。
 * 2. 40ms 帧长（25 pkt/s）+ 帧内自包含 4-bit IMA-ADPCM（48kHz→24kHz，484B/帧，~96.8kbps）。
 * 3. 接收端 120ms（3 帧）自适应抖动缓冲 + 上限 8 帧防积压 + 20ms 平滑淡出/5ms 淡入 PLC。
 * 4. 保留 Piik 60fps 硬件视频解锁（锁 capturer 尺寸 + `VideoSource.setIsScreencast(false)` + `adaptOutputFormat`）。
 */
class SystemAudioBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {

    companion object {
        private const val TAG = "SystemAudioBridge"
        const val EVENT_CHANNEL = "top.syncwe.sw_app/screen_audio_stream"
        const val PLAY_CHANNEL = "top.syncwe.sw_app/screen_audio_play"
        private const val AUDIO_DC_LABEL = "sw-sys-audio"

        private const val NATIVE_RATE = 48000
        private const val CAP_SAMPLES_40MS = 1920 // 40ms @ 48kHz mono
        private const val CAP_BYTES_40MS = CAP_SAMPLES_40MS * 2 // 3840 bytes
        private const val WIRE_SAMPLES_40MS = 960 // 40ms @ 24kHz mono
        private const val ADPCM_MAGIC_V1: Byte = 0xA1.toByte()
        private const val ADPCM_MAGIC_V2: Byte = 0xA2.toByte()
        private const val V2_HEADER_BYTES = 10 // magic(1) + pred(2) + idx(1) + seq(2) + sendMs(4)

        private const val MAX_SCTP_BUFFERED_BYTES = 16384L // 16KB 拥塞背压上限
        private const val SILENCE_HOLDOVER_FRAMES = 38 // ~1.52s 挂起尾音

        private const val DEFAULT_TARGET_DELAY_MS = 120
        private const val MAX_PLAY_QUEUE = 6 // 240ms 硬上限，超限丢最旧保音画同步

        private val INDEX_TABLE = intArrayOf(
            -1, -1, -1, -1, 2, 4, 6, 8,
            -1, -1, -1, -1, 2, 4, 6, 8,
        )
        private val STEP_TABLE = intArrayOf(
            7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31,
            34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143,
            157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658,
            724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024,
            3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
            15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
        )
    }

    /** 缓存反射句柄，避免编译期依赖 org.webrtc.DataChannel，零反射查找开销直发二进制帧 */
    private class NativeDcHandle(
        val dc: Any,
        val stateMethod: Method,
        val bufferedAmountMethod: Method,
        val sendMethod: Method,
        val bufferCtor: Constructor<*>,
    ) {
        fun isOpen(): Boolean {
            return try {
                stateMethod.invoke(dc)?.toString() == "OPEN"
            } catch (_: Throwable) {
                false
            }
        }

        fun bufferedAmount(): Long {
            return try {
                (bufferedAmountMethod.invoke(dc) as? Number)?.toLong() ?: 0L
            } catch (_: Throwable) {
                0L
            }
        }

        fun sendBinary(payload: ByteArray): Boolean {
            return try {
                val buf = bufferCtor.newInstance(ByteBuffer.wrap(payload), true)
                (sendMethod.invoke(dc, buf) as? Boolean) == true
            } catch (_: Throwable) {
                false
            }
        }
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
    private var encStepIndex: Int = 24
    private var encSeq: Int = 0

    // ---- 播放端（独立媒体通道 AudioTrack + 动态水位抖动缓冲 + 乱序丢弃 + PLC）----
    private val playing = AtomicBoolean(false)
    private var playThread: Thread? = null
    private var audioTrack: AudioTrack? = null
    private val playQueue = LinkedBlockingQueue<ByteArray>(MAX_PLAY_QUEUE)
    private val playedFrames = AtomicLong(0L)
    private val underrunCount = AtomicLong(0L)
    private val droppedStaleFrames = AtomicLong(0L)
    @Volatile
    private var playbackMuted: Boolean = false
    @Volatile
    private var playbackGain: Float = 1.0f
    @Volatile
    private var targetDelayMs: Int = DEFAULT_TARGET_DELAY_MS
    private var lastPlayedSeq: Int = -1

    init {
        eventChannel.setStreamHandler(this)
        playChannel.setMessageHandler { message, reply ->
            if (message != null && !playbackMuted && playbackGain > 0.005f) {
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

    /** 保留空实现兼容既有 MethodChannel 调用（方案 B 下人声与视频声独立分轨） */
    fun setMicMuted(@Suppress("UNUSED_PARAMETER") muted: Boolean) {}
    fun setMixGains(@Suppress("UNUSED_PARAMETER") mic: Float, sys: Float) {
        setPlaybackVolume(sys)
    }

    fun setPlaybackMuted(muted: Boolean) {
        playbackMuted = muted
        if (muted) {
            playQueue.clear()
        }
    }

    fun setPlaybackVolume(gain: Float) {
        val g = gain.coerceIn(0f, 1.6f)
        playbackGain = g
        if (g <= 0.005f) {
            playQueue.clear()
        }
        try {
            audioTrack?.setVolume(g.coerceIn(0f, 1f))
        } catch (_: Throwable) {}
    }

    /** 根据视频侧 jitterBufferDelay 动态调整音频目标缓冲水位（80~240ms），缓解双通道音画不同步 */
    fun setTargetAudioDelayMs(delayMs: Int) {
        targetDelayMs = delayMs.coerceIn(80, 240)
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
                .excludeUid(Process.myUid())
                .build()

            val audioFormat = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(NATIVE_RATE)
                .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .build()

            val minBuf = AudioRecord.getMinBufferSize(
                NATIVE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            val bufBytes = max(minBuf * 2, CAP_BYTES_40MS * 4)

            val rec = AudioRecord.Builder()
                .setAudioFormat(audioFormat)
                .setBufferSizeInBytes(bufBytes)
                .setAudioPlaybackCaptureConfig(captureConfig)
                .build()

            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                rec.release()
                return mapOf("ok" to false, "error" to "系统音频采集器初始化失败")
            }

            encStepIndex = 24
            audioRecord = rec
            capturing.set(true)
            rec.startRecording()
            emitState("ready")

            captureThread = Thread({
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
                } catch (_: Throwable) {}
                captureLoop(rec)
            }, "sw-sys-audio-cap").apply {
                isDaemon = true
                start()
            }

            Log.i(TAG, "system audio capture started (dual-channel media, 48kHz→24kHz 40ms ADPCM, direct-DC)")
            mapOf("ok" to true)
        } catch (t: Throwable) {
            Log.e(TAG, "startCapture failed", t)
            stopCapture()
            mapOf("ok" to false, "error" to (t.message ?: t.javaClass.simpleName))
        }
    }

    fun stopCapture() {
        capturing.set(false)
        val rec = audioRecord
        audioRecord = null
        if (rec != null) {
            try { rec.stop() } catch (_: Throwable) {}
            try { rec.release() } catch (_: Throwable) {}
        }
        val t = captureThread
        captureThread = null
        if (t != null && t !== Thread.currentThread()) {
            try { t.join(400) } catch (_: Throwable) {}
        }
        emitState("idle")
    }

    fun stopPlayback() {
        playing.set(false)
        playQueue.clear()
        val t = playThread
        playThread = null
        if (t != null && t !== Thread.currentThread()) {
            try { t.join(400) } catch (_: Throwable) {}
        }
        val tr = audioTrack
        audioTrack = null
        if (tr != null) {
            try { tr.pause() } catch (_: Throwable) {}
            try { tr.flush() } catch (_: Throwable) {}
            try { tr.stop() } catch (_: Throwable) {}
            try { tr.release() } catch (_: Throwable) {}
        }
    }

    fun dispose() {
        stopCapture()
        stopPlayback()
        eventChannel.setStreamHandler(null)
        playChannel.setMessageHandler(null)
    }

    fun release() = dispose()

    /**
     * 物理切换屏幕采集分辨率（同步更新 OrientationAwareScreenCapturer 的 width/height 字段，
     * 并通过 VideoSource.setIsScreencast(false) + adaptOutputFormat 解锁 60fps 硬件高帧管线）。
     */
    fun setCaptureQuality(trackId: String, maxShortEdge: Int, fps: Int): Boolean {
        return try {
            val plugin = FlutterWebRTCPlugin.sharedSingleton ?: return false
            val handler = readField(plugin, "methodCallHandler") ?: return false
            val gum = readField(handler, "getUserMediaImpl") ?: return false
            val map = readField(gum, "mVideoCapturers") as? Map<*, *> ?: return false

            val candidates = ArrayList<Any>()
            if (trackId.isNotEmpty()) {
                map[trackId]?.let { candidates.add(it) }
            }
            for (v in map.values) {
                if (v != null && !candidates.contains(v)) {
                    candidates.add(v)
                }
            }

            val wm = context.getSystemService(Context.WINDOW_SERVICE) as? android.view.WindowManager
            var baseW = 1080
            var baseH = 2400
            if (wm != null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val b = wm.maximumWindowMetrics.bounds
                    if (b.width() > 0 && b.height() > 0) {
                        baseW = b.width()
                        baseH = b.height()
                    }
                } else {
                    val dm = android.util.DisplayMetrics()
                    @Suppress("DEPRECATION")
                    wm.defaultDisplay?.getRealMetrics(dm)
                    if (dm.widthPixels > 0 && dm.heightPixels > 0) {
                        baseW = dm.widthPixels
                        baseH = dm.heightPixels
                    }
                }
            }

            val shortSide = minOf(baseW, baseH).coerceAtLeast(360)
            val clampedEdge = maxShortEdge.coerceIn(480, 720)
            val scale = if (shortSide > clampedEdge) {
                clampedEdge.toDouble() / shortSide.toDouble()
            } else {
                1.0
            }
            val targetW = (((baseW * scale).toInt() / 16) * 16).coerceAtLeast(320)
            val targetH = (((baseH * scale).toInt() / 16) * 16).coerceAtLeast(320)
            val targetFps = fps.coerceIn(15, 30)

            for (info in candidates) {
                val capturer = readField(info, "capturer") ?: continue
                if (capturer is OrientationAwareScreenCapturer ||
                    capturer.javaClass.simpleName.contains("ScreenCapturer")
                ) {
                    writeIntField(capturer, "width", targetW)
                    writeIntField(capturer, "height", targetH)
                    val m = capturer.javaClass.getMethod(
                        "changeCaptureFormat",
                        Int::class.javaPrimitiveType,
                        Int::class.javaPrimitiveType,
                        Int::class.javaPrimitiveType,
                    )
                    m.invoke(capturer, targetW, targetH, targetFps)
                    val unlocked = unlockVideoSourceHighFps(capturer, targetW, targetH, targetFps)
                    Log.i(
                        TAG,
                        "screen capture format locked → ${targetW}x${targetH}@${targetFps}fps " +
                            "(maxShort=$clampedEdge, fullMotionUnlocked=$unlocked)",
                    )
                    return true
                }
            }
            false
        } catch (t: Throwable) {
            Log.w(TAG, "setCaptureQuality failed: $t")
            false
        }
    }

    private fun unlockVideoSourceHighFps(
        capturer: Any,
        targetW: Int,
        targetH: Int,
        targetFps: Int,
    ): Boolean {
        return try {
            val observer = readField(capturer, "capturerObserver") ?: return false
            val videoSource = readField(observer, "this\$0") ?: return false
            val cls = videoSource.javaClass

            try {
                val setSc = cls.getMethod("setIsScreencast", Boolean::class.javaPrimitiveType)
                // 30fps 原画超清档开启 screencast 模式：关闭摄像头 QualityScaler 激进降分辨率，
                // 专为文字与 UI 锐度优化；60fps 高帧档切换 full-motion 解锁 60fps 硬编管线。
                setSc.invoke(videoSource, targetFps <= 30)
            } catch (t: Throwable) {
                Log.w(TAG, "VideoSource.setIsScreencast err: $t")
            }

            val shortSide = minOf(targetW, targetH)
            val longSide = maxOf(targetW, targetH)
            try {
                val adapt5 = cls.getMethod(
                    "adaptOutputFormat",
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                )
                adapt5.invoke(videoSource, longSide, shortSide, shortSide, longSide, targetFps)
            } catch (_: Throwable) {
                val adapt3 = cls.getMethod(
                    "adaptOutputFormat",
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                )
                adapt3.invoke(videoSource, targetW, targetH, targetFps)
            }
            true
        } catch (t: Throwable) {
            Log.w(TAG, "unlockVideoSourceHighFps failed: $t")
            false
        }
    }

    private fun captureLoop(rec: AudioRecord) {
        val pendingFallback = AtomicBoolean(false)
        val pcm48 = ShortArray(CAP_SAMPLES_40MS)
        val pcm24 = ShortArray(WIRE_SAMPLES_40MS)
        var holdoverLeft = SILENCE_HOLDOVER_FRAMES
        var lastState = "ready"
        var statFrames = 0
        var statNonZero = 0
        var statDirect = 0
        var statFallback = 0
        var statBpDrop = 0
        var statMaxPeak = 0
        var lastStatMs = System.currentTimeMillis()
        var cachedDcs: List<NativeDcHandle> = emptyList()
        var lastDcRefreshMs = 0L

        while (capturing.get()) {
            val read = try {
                rec.read(pcm48, 0, pcm48.size, AudioRecord.READ_BLOCKING)
            } catch (t: Throwable) {
                Log.w(TAG, "AudioRecord.read err: $t")
                break
            }
            if (read <= 0) continue

            var peak = 0
            for (i in 0 until read) {
                val a = abs(pcm48[i].toInt())
                if (a > peak) peak = a
            }
            statFrames++
            if (peak > 12) statNonZero++
            if (peak > statMaxPeak) statMaxPeak = peak

            val silenced = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try { rec.activeRecordingConfiguration?.isClientSilenced == true } catch (_: Throwable) { false }
            } else false

            val nowState = when {
                silenced -> "silenced"
                peak > 12 -> "streaming"
                else -> "ready"
            }
            if (nowState != lastState) {
                lastState = nowState
                emitState(nowState)
            }

            if (peak > 12) {
                holdoverLeft = SILENCE_HOLDOVER_FRAMES
            } else if (holdoverLeft > 0) {
                holdoverLeft--
            }

            val now = System.currentTimeMillis()
            val needRefreshDc = cachedDcs.isEmpty() ||
                (now - lastDcRefreshMs >= 5000L) ||
                cachedDcs.none { it.isOpen() }
            if (needRefreshDc) {
                cachedDcs = findOpenAudioDataChannels()
                lastDcRefreshMs = now
            }

            if (holdoverLeft > 0 && read == CAP_SAMPLES_40MS && !silenced) {
                // 48kHz → 24kHz 2:1 均值下采样
                for (i in 0 until WIRE_SAMPLES_40MS) {
                    val idx = i shl 1
                    pcm24[i] = ((pcm48[idx].toInt() + pcm48[idx + 1].toInt()) shr 1).toShort()
                }
                val encoded = encodeAdpcm(pcm24)
                var sentDirect = false
                if (cachedDcs.isNotEmpty()) {
                    for (handle in cachedDcs) {
                        if (!handle.isOpen()) continue
                        if (handle.bufferedAmount() > MAX_SCTP_BUFFERED_BYTES) {
                            statBpDrop++
                            sentDirect = true
                            continue
                        }
                        if (handle.sendBinary(encoded)) {
                            sentDirect = true
                        }
                    }
                }
                if (sentDirect) {
                    statDirect++
                } else {
                    if (!pendingFallback.compareAndSet(false, true)) {
                        statBpDrop++
                        continue
                    }
                    statFallback++
                    mainHandler.post {
                        try { if (capturing.get()) eventSink?.success(encoded) } catch (_: Throwable) {}
                        finally { pendingFallback.set(false) }
                    }
                }
            }

            if (now - lastStatMs >= 3000L) {
                Log.i(
                    TAG,
                    "cap dual(3s): frames=$statFrames nonZero=$statNonZero direct=$statDirect " +
                        "fb=$statFallback bpDrop=$statBpDrop peak=$statMaxPeak silenced=$silenced dcs=${cachedDcs.size}",
                )
                statFrames = 0
                statNonZero = 0
                statDirect = 0
                statFallback = 0
                statBpDrop = 0
                statMaxPeak = 0
                lastStatMs = now
            }
        }
    }

    private fun enqueuePlayFrame(bytes: ByteArray) {
        ensurePlaybackStarted()
        val targetFrames = (targetDelayMs / 40).coerceIn(2, 5)
        val highWatermark = (targetFrames + 1).coerceIn(3, MAX_PLAY_QUEUE)
        while (playQueue.size >= highWatermark) {
            if (playQueue.poll() != null) {
                droppedStaleFrames.incrementAndGet()
            }
        }
        playQueue.offer(bytes)
    }

    @Synchronized
    private fun ensurePlaybackStarted() {
        if (playing.get() && audioTrack != null) return
        try {
            val minBuf = AudioTrack.getMinBufferSize(
                NATIVE_RATE,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            // 收紧 AudioTrack 内部缓冲至 ~120ms（3 帧），防止底层硬件缓冲积压导致声音越拖越慢
            val bufBytes = max(minBuf * 2, CAP_BYTES_40MS * 3)
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            val fmt = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(NATIVE_RATE)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build()
            val tr = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(fmt)
                .setBufferSizeInBytes(bufBytes)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            tr.setVolume(playbackGain.coerceIn(0f, 1f))
            tr.play()
            audioTrack = tr
            playing.set(true)
            playedFrames.set(0L)
            underrunCount.set(0L)
            droppedStaleFrames.set(0L)
            lastPlayedSeq = -1
            playThread = Thread({
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
                } catch (_: Throwable) {}
                playbackLoop(tr)
            }, "sw-sys-audio-play").apply {
                isDaemon = true
                start()
            }
            Log.i(TAG, "system audio playback started (USAGE_MEDIA / STREAM_MUSIC, 48kHz, targetDelay=${targetDelayMs}ms)")
        } catch (t: Throwable) {
            Log.e(TAG, "ensurePlaybackStarted failed", t)
            stopPlayback()
        }
    }

    private fun playbackLoop(tr: AudioTrack) {
        var prebuffering = true
        var lastSample = 0
        var fadeInPending = false
        val plcBuf = ShortArray(CAP_SAMPLES_40MS / 2) // 20ms 平滑淡出静音缓冲

        while (playing.get()) {
            val targetFrames = (targetDelayMs / 40).coerceIn(2, 5)
            if (prebuffering) {
                var waited = 0
                val maxWaitMs = (targetFrames * 45 + 40).coerceIn(120, 260)
                while (playing.get() && playQueue.size < targetFrames && waited < maxWaitMs) {
                    try { Thread.sleep(10) } catch (_: InterruptedException) { break }
                    waited += 10
                }
                if (!playing.get()) break
                if (playQueue.isEmpty()) continue
                prebuffering = false
                fadeInPending = true
            }

            // 若排队超过目标水位 + 1 帧，主动丢弃最旧帧追齐最新画面
            while (playQueue.size > targetFrames + 1) {
                if (playQueue.poll() != null) {
                    droppedStaleFrames.incrementAndGet()
                }
            }

            val pkt = try {
                playQueue.poll(60L, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                break
            }

            if (pkt == null) {
                // 欠载平滑 PLC：20ms 线性淡出到 0，消除爆音咔哒声并重新预缓冲
                if (abs(lastSample) > 8) {
                    val n = plcBuf.size
                    for (i in 0 until n) {
                        plcBuf[i] = ((lastSample * (n - i)) / n).toShort()
                    }
                    try { tr.write(plcBuf, 0, n) } catch (_: Throwable) {}
                    lastSample = 0
                }
                underrunCount.incrementAndGet()
                prebuffering = true
                lastPlayedSeq = -1
                continue
            }

            if (playbackMuted || playbackGain <= 0.005f) continue

            // v2 无序包（0xA2）检查 16 位序号：乱序迟到旧包直接丢弃，避免回放过去声音
            if (pkt.size >= V2_HEADER_BYTES && pkt[0] == ADPCM_MAGIC_V2) {
                val seq = (pkt[4].toInt() and 0xFF) or ((pkt[5].toInt() and 0xFF) shl 8)
                if (lastPlayedSeq >= 0) {
                    val diff = (seq - lastPlayedSeq) and 0xFFFF
                    if (diff == 0 || diff >= 0x8000) {
                        droppedStaleFrames.incrementAndGet()
                        continue
                    }
                }
                lastPlayedSeq = seq
            }

            val pcm48 = decodePacketTo48k(pkt) ?: continue
            // 软件增益（支持滑块 100%~160% 放大）
            val gain = playbackGain
            if (gain > 1.01f) {
                for (i in pcm48.indices) {
                    pcm48[i] = (pcm48[i] * gain).toInt().coerceIn(-32768, 32767).toShort()
                }
            }
            if (fadeInPending) {
                fadeInPending = false
                val ramp = minOf(240, pcm48.size) // 5ms 淡入防爆音
                for (i in 0 until ramp) {
                    pcm48[i] = ((pcm48[i].toInt() * i) / ramp).toShort()
                }
            }
            if (pcm48.isNotEmpty()) {
                lastSample = pcm48[pcm48.size - 1].toInt()
                try {
                    tr.write(pcm48, 0, pcm48.size)
                } catch (t: Throwable) {
                    Log.w(TAG, "AudioTrack.write err: $t")
                    break
                }
                val n = playedFrames.incrementAndGet()
                if (n == 1L || n % 150L == 0L) {
                    Log.i(
                        TAG,
                        "play dual(media): frames=$n queue=${playQueue.size} target=$targetFrames " +
                            "underruns=${underrunCount.get()} dropped=${droppedStaleFrames.get()} pktLen=${pkt.size}",
                    )
                }
            }
        }
    }

    private fun encodeAdpcm(pcm24: ShortArray): ByteArray {
        val sampleCount = pcm24.size
        val out = ByteArray(V2_HEADER_BYTES + (sampleCount + 1) / 2)
        var predictor = pcm24[0].toInt()
        var index = encStepIndex.coerceIn(0, 88)
        val seq = encSeq and 0xFFFF
        encSeq = (encSeq + 1) and 0xFFFF
        val sendMs = (System.currentTimeMillis() and 0xFFFFFFFFL).toInt()
        out[0] = ADPCM_MAGIC_V2
        out[1] = (predictor and 0xFF).toByte()
        out[2] = ((predictor shr 8) and 0xFF).toByte()
        out[3] = index.toByte()
        out[4] = (seq and 0xFF).toByte()
        out[5] = ((seq shr 8) and 0xFF).toByte()
        out[6] = (sendMs and 0xFF).toByte()
        out[7] = ((sendMs shr 8) and 0xFF).toByte()
        out[8] = ((sendMs shr 16) and 0xFF).toByte()
        out[9] = ((sendMs shr 24) and 0xFF).toByte()

        var outPos = V2_HEADER_BYTES
        var highNibble = false
        var curByte = 0

        for (i in 0 until sampleCount) {
            val sample = pcm24[i].toInt()
            var diff = sample - predictor
            var nibble = 0
            if (diff < 0) {
                nibble = 8
                diff = -diff
            }
            val step = STEP_TABLE[index]
            var delta = step shr 3
            if (diff >= step) {
                nibble = nibble or 4
                diff -= step
                delta += step
            }
            if (diff >= (step shr 1)) {
                nibble = nibble or 2
                diff -= (step shr 1)
                delta += (step shr 1)
            }
            if (diff >= (step shr 2)) {
                nibble = nibble or 1
                delta += (step shr 2)
            }
            predictor = if ((nibble and 8) != 0) predictor - delta else predictor + delta
            predictor = predictor.coerceIn(-32768, 32767)
            index = (index + INDEX_TABLE[nibble]).coerceIn(0, 88)

            if (!highNibble) {
                curByte = nibble and 0x0F
                highNibble = true
            } else {
                out[outPos++] = (curByte or ((nibble and 0x0F) shl 4)).toByte()
                highNibble = false
            }
        }
        if (highNibble && outPos < out.size) {
            out[outPos] = curByte.toByte()
        }
        encStepIndex = index
        return out
    }

    private fun decodePacketTo48k(pkt: ByteArray): ShortArray? {
        if (pkt.size < 6) return null
        val headerLen = when (pkt[0]) {
            ADPCM_MAGIC_V1 -> 4
            ADPCM_MAGIC_V2 -> if (pkt.size >= V2_HEADER_BYTES + 2) V2_HEADER_BYTES else return null
            else -> return null
        }
        var predictor = (pkt[1].toInt() and 0xFF) or (pkt[2].toInt() shl 8)
        var index = (pkt[3].toInt() and 0xFF).coerceIn(0, 88)
        val nibbles = (pkt.size - headerLen) * 2
        val pcm24 = ShortArray(nibbles)
        var sPos = 0
        for (bIdx in headerLen until pkt.size) {
            val b = pkt[bIdx].toInt() and 0xFF
            for (shift in 0..4 step 4) {
                val nibble = (b shr shift) and 0x0F
                val step = STEP_TABLE[index]
                var delta = step shr 3
                if ((nibble and 4) != 0) delta += step
                if ((nibble and 2) != 0) delta += (step shr 1)
                if ((nibble and 1) != 0) delta += (step shr 2)
                predictor = if ((nibble and 8) != 0) predictor - delta else predictor + delta
                predictor = predictor.coerceIn(-32768, 32767)
                index = (index + INDEX_TABLE[nibble]).coerceIn(0, 88)
                pcm24[sPos++] = predictor.toShort()
            }
        }
        // 24kHz → 48kHz 线性插值上采样
        val pcm48 = ShortArray(nibbles * 2)
        for (i in 0 until nibbles) {
            val s0 = pcm24[i].toInt()
            val s1 = if (i + 1 < nibbles) pcm24[i + 1].toInt() else s0
            pcm48[i shl 1] = s0.toShort()
            pcm48[(i shl 1) + 1] = ((s0 + s1) shr 1).toShort()
        }
        return pcm48
    }

    private fun findOpenAudioDataChannels(): List<NativeDcHandle> {
        val result = ArrayList<NativeDcHandle>()
        try {
            val plugin = FlutterWebRTCPlugin.sharedSingleton ?: return result
            val handler = readField(plugin, "methodCallHandler") ?: return result
            val pcs = readField(handler, "mPeerConnectionObservers") as? Map<*, *> ?: return result
            for (observer in pcs.values) {
                if (observer == null) continue
                val dcs = readField(observer, "dataChannels") as? Map<*, *> ?: continue
                for (dc in dcs.values) {
                    if (dc == null) continue
                    val dcCls = dc.javaClass
                    val label = try {
                        dcCls.getMethod("label").invoke(dc)?.toString()
                    } catch (_: Throwable) {
                        null
                    }
                    if (label != AUDIO_DC_LABEL) continue
                    val stateMethod = dcCls.getMethod("state")
                    val stateStr = stateMethod.invoke(dc)?.toString()
                    if (stateStr != "OPEN") continue
                    val bufferedAmountMethod = dcCls.getMethod("bufferedAmount")
                    val bufCls = Class.forName("org.webrtc.DataChannel\$Buffer")
                    val sendMethod = dcCls.getMethod("send", bufCls)
                    val bufferCtor = bufCls.getConstructor(ByteBuffer::class.java, Boolean::class.javaPrimitiveType)
                    result.add(
                        NativeDcHandle(
                            dc = dc,
                            stateMethod = stateMethod,
                            bufferedAmountMethod = bufferedAmountMethod,
                            sendMethod = sendMethod,
                            bufferCtor = bufferCtor,
                        ),
                    )
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "findOpenAudioDataChannels err: $t")
        }
        return result
    }

    private fun emitState(state: String) {
        mainHandler.post {
            try { eventSink?.success("state:$state") } catch (_: Throwable) {}
        }
    }

    private fun findActiveMediaProjection(trackId: String): MediaProjection? {
        return try {
            val plugin = FlutterWebRTCPlugin.sharedSingleton ?: return null
            val handler = readField(plugin, "methodCallHandler") ?: return null
            val gum = readField(handler, "getUserMediaImpl") ?: return null
            val map = readField(gum, "mVideoCapturers") as? Map<*, *> ?: return null

            val candidates = ArrayList<Any>()
            if (trackId.isNotEmpty()) {
                map[trackId]?.let { candidates.add(it) }
            }
            for (v in map.values) {
                if (v != null && !candidates.contains(v)) {
                    candidates.add(v)
                }
            }

            for (info in candidates) {
                val capturer = readField(info, "capturer") ?: continue
                val mp = extractProjectionFromCapturer(capturer)
                if (mp != null) return mp
            }
            null
        } catch (t: Throwable) {
            Log.e(TAG, "findActiveMediaProjection failed", t)
            null
        }
    }

    private fun extractProjectionFromCapturer(capturer: Any): MediaProjection? {
        if (capturer is OrientationAwareScreenCapturer) {
            val inner = readField(capturer, "mediaProjection") as? MediaProjection
            if (inner != null) return inner
        }
        return readField(capturer, "mediaProjection") as? MediaProjection
    }

    private fun readField(target: Any, name: String): Any? {
        var cls: Class<*>? = target.javaClass
        while (cls != null) {
            try {
                val f = cls.getDeclaredField(name)
                f.isAccessible = true
                return f.get(target)
            } catch (_: NoSuchFieldException) {
                cls = cls.superclass
            } catch (_: Throwable) {
                return null
            }
        }
        return null
    }

    private fun writeIntField(target: Any, name: String, value: Int) {
        var cls: Class<*>? = target.javaClass
        while (cls != null) {
            try {
                val f = cls.getDeclaredField(name)
                f.isAccessible = true
                f.setInt(target, value)
                return
            } catch (_: NoSuchFieldException) {
                cls = cls.superclass
            } catch (_: Throwable) {
                return
            }
        }
    }
}
