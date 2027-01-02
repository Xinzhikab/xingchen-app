package top.syncwe.xingchen

import android.content.Context
import android.graphics.Bitmap
import android.media.audiofx.LoudnessEnhancer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.PixelCopy
import android.view.SurfaceHolder
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.CodecSpecificDataUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.extractor.FlacStreamMetadata
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

// Readiness callbacks may precede track selection, or belong to a disabled extension.
internal class RendererReadiness {
    private val byIndex = mutableMapOf<Int, Boolean>()
    var audio: Int? = null
    var video: Int? = null
    val audioReady get() = audio?.let { byIndex[it] ?: false }
    val videoReady get() = video?.let { byIndex[it] ?: false }

    fun update(index: Int, ready: Boolean): Boolean {
        byIndex[index] = ready
        return index == audio || index == video
    }
}

// A seekable buffering item accepts an explicit room jump before its first READY.
internal inline fun dispatchMedia3Seek(
    state: Int, seekable: Boolean, commandAvailable: Boolean, dispatch: () -> Unit
): Boolean {
    if (!seekable || !commandAvailable || state == Player.STATE_IDLE) return false
    dispatch()
    return true
}

internal fun stopMedia3Loading(player: Player, cancelLoads: () -> Unit) {
    cancelLoads()
    player.pause()
    try {
        player.stop()
    } finally {
        player.clearMediaItems()
    }
}

internal enum class Media3WatchdogAction { NONE, MICRO_REFRESH, STALL_ERROR, VIDEO_STALL }

internal data class Media3WatchdogSample(
    val nowMs: Long,
    val ready: Boolean,
    val playWhenReady: Boolean,
    val positionMs: Long,
    val renderedFrames: Int,
    val hasVideo: Boolean,
    val buffering: Boolean = false,
    val ended: Boolean = false
)

internal class Media3PlaybackWatchdog {
    private var lastPosition = C.TIME_UNSET
    private var lastFrames = -1
    private var stagnantSince: Long? = null
    private var refreshedAt: Long? = null
    private var videoStallSince: Long? = null

    fun reset() {
        lastPosition = C.TIME_UNSET
        lastFrames = -1
        stagnantSince = null
        refreshedAt = null
        videoStallSince = null
    }

    fun evaluate(sample: Media3WatchdogSample): Media3WatchdogAction {
        if (!sample.ready || !sample.playWhenReady || sample.buffering || sample.ended) {
            reset()
            return Media3WatchdogAction.NONE
        }
        if (!sample.hasVideo) {
            reset()
            return Media3WatchdogAction.NONE
        }
        val same = sample.positionMs == lastPosition && sample.renderedFrames == lastFrames
        if (same) {
            if (stagnantSince == null) stagnantSince = sample.nowMs
            val elapsed = sample.nowMs - requireNotNull(stagnantSince)
            if (refreshedAt == null && elapsed >= 3_000L) {
                refreshedAt = sample.nowMs
                lastPosition = sample.positionMs
                lastFrames = sample.renderedFrames
                return Media3WatchdogAction.MICRO_REFRESH
            }
            if (refreshedAt != null && sample.nowMs - refreshedAt!! >= 5_000L) {
                return Media3WatchdogAction.STALL_ERROR
            }
        } else {
            if (lastPosition == C.TIME_UNSET) stagnantSince = sample.nowMs else stagnantSince = null
            if (refreshedAt != null && sample.positionMs != lastPosition) refreshedAt = null
        }
        if (sample.hasVideo && lastPosition != C.TIME_UNSET && sample.positionMs > lastPosition &&
            sample.renderedFrames == lastFrames) {
            if (videoStallSince == null) videoStallSince = sample.nowMs
            if (sample.nowMs - requireNotNull(videoStallSince) >= 7_000L) {
                lastPosition = sample.positionMs
                lastFrames = sample.renderedFrames
                return Media3WatchdogAction.VIDEO_STALL
            }
        } else if (sample.renderedFrames != lastFrames || sample.positionMs <= lastPosition) {
            videoStallSince = null
        }
        lastPosition = sample.positionMs
        lastFrames = sample.renderedFrames
        return Media3WatchdogAction.NONE
    }
}

internal fun clampLoudnessGainMb(value: Int): Int = value.coerceIn(0, 1500)

internal fun safeAudioTrackText(value: String?, maxLength: Int): String? = value
    ?.filter { it >= ' ' && it != '\u007f' }
    ?.take(maxLength)
    ?.takeIf { it.isNotEmpty() }

internal data class Media3BufferConfig(
    val minBufferMs: Int,
    val maxBufferMs: Int,
    val bufferForPlaybackMs: Int,
    val bufferForPlaybackAfterRebufferMs: Int,
    val targetBufferBytes: Int
) {
    @UnstableApi
    fun build() = DefaultLoadControl.Builder()
        .setBufferDurationsMs(minBufferMs, maxBufferMs, bufferForPlaybackMs, bufferForPlaybackAfterRebufferMs)
        .setTargetBufferBytes(targetBufferBytes)
        // Time priority can exceed the byte target until minBufferMs, even at 4K bitrates.
        .setPrioritizeTimeOverSizeThresholds(false)
        .build()
}

internal fun media3BufferConfig(isLive: Boolean, maxHeapBytes: Long): Media3BufferConfig {
    // Leave room for the prefetch window, decoders and UI. The allocator target
    // is a soft limit. 24 MiB covers 6 s at 20 Mbps (15 MB) with headroom.
    val mib = 1024 * 1024
    val budgetMiB = maxHeapBytes / 4 / mib
    return if (isLive) {
        Media3BufferConfig(10_000, 20_000, 1_000, 2_000, budgetMiB.coerceIn(12, 32).toInt() * mib)
    } else {
        Media3BufferConfig(30_000, 60_000, 1_500, 6_000, budgetMiB.coerceIn(24, 96).toInt() * mib)
    }
}

@UnstableApi
internal class Media3Session(
    context: Context,
    val key: PlaybackKey,
    private val media: Media3OpenSource,
    args: Map<*, *>,
    private val send: (Media3Session, Map<String, Any?>) -> Unit
) : Player.Listener, AnalyticsListener, SurfaceHolder.Callback {
    private val handler = Handler(Looper.getMainLooper())
    private val isLive get() = media.isLiveDuringPlayback(player.isCurrentMediaItemLive)
    private val metrics = Media3DataSource.Metrics { offset, ms ->
        handler.post { emit("firstByte", mapOf("offset" to offset, "ms" to ms)) }
    }
    private val readiness = RendererReadiness()
    private var audioTrackInit = false
    private var loadStarts = 0
    private var loadCancels = 0
    private var requests = 0
    private val source = Media3DataSource.create(
        media, Media3RequestHeaders(media.video, args["trustedOrigin"] as? String,
            args["headers"] as? Map<*, *>, args["external"] == true), metrics
    ) { offset, status, ms ->
        handler.post {
            if (++requests <= 6 || status >= 400 || offset > 0L && requests <= 16) {
                emit("range", mapOf("offset" to offset, "http" to status, "ms" to ms))
            }
        }
    }
    private val mediaSources = DefaultMediaSourceFactory(source)
        .setLoadErrorHandlingPolicy(Media3DataSource.RetryPolicy(metrics))
    private val renderers = Media3RenderersFactory(context)
    private val player = ExoPlayer.Builder(context, renderers)
        .setLoadControl(media3BufferConfig(media.isLive, Runtime.getRuntime().maxMemory()).build())
        .setAudioAttributes(AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setWakeMode(C.WAKE_MODE_NONE)
        .build()
    private var output: Media3PlatformView? = null
    private var released = false
    private var failed = false
    private var suspended = false
    private var interrupted = false
    private var firstFrame = false
        set(value) {
            field = value
            output?.setShutterVisible(!value)
        }
    private var ready = false
    private var fit = "contain"
    private var subtitleStyle = media3SubtitleStyle(
        args["subtitleFontScale"] as? Number, args["subtitleBottomPadding"] as? Number,
        args["subtitleBackgroundOpacity"] as? Number
    )
    private var surfaceEpoch = 0L
    private var captureAllowed: AtomicBoolean? = null
    private var capturePending = false
    private var boundAt = Long.MAX_VALUE
    private var seekAt: Long? = null
    private var seekSerial = 0L
    private var audioMime: String? = null
    private val activeDecoders = mutableMapOf<String, String>()
    private val decoderInputFormats = mutableMapOf<String, Format>()
    private var lastTracks = Tracks.EMPTY
    private var sequence = 0L
    private val watchdog = Media3PlaybackWatchdog()
    private var loudnessEnhancer: LoudnessEnhancer? = null
    private var loudnessGainMb = 0
    private val tick = object : Runnable {
        override fun run() {
            if (released || failed || suspended) return
            if (player.isPlaying || player.playbackState == Player.STATE_BUFFERING) {
                snapshot("position")
                checkPlaybackWatchdog()
                handler.postDelayed(this, 250)
            }
        }
    }

    fun open(view: Media3PlatformView, args: Map<*, *>) {
        player.addListener(this)
        player.addAnalyticsListener(this)
        fit = args["fit"] as? String ?: "contain"
        attach(view, initial = true)
        player.volume = (args["volume"] as Number).toFloat().coerceIn(0f, 1f)
        player.setPlaybackSpeed((args["speed"] as Number).toFloat())
        val playable = media.build(onIncompatibleTrack = {
            // Child timeline callbacks run on the playback thread.
            handler.post {
                fail(PlaybackException.ERROR_CODE_IO_UNSPECIFIED, "INCOMPATIBLE_TRACKS")
            }
        }) { url, hls ->
            val item = MediaItem.Builder().setUri(url.toString())
            if (hls) item.setMimeType(MimeTypes.APPLICATION_M3U8)
            mediaSources.createMediaSource(item.build())
        }
        val start = media.startPosition(args["startPositionMs"])
        if (start == null) player.setMediaSource(playable)
        else player.setMediaSource(playable, start)
        player.playWhenReady = args["autoPlay"] == true
        player.prepare()
    }

    fun seek(positionMs: Long): Boolean {
        if (released || failed || suspended || isLive) return false
        return dispatchMedia3Seek(
            player.playbackState, player.isCurrentMediaItemSeekable,
            player.isCommandAvailable(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
        ) {
            seekAt = SystemClock.elapsedRealtime()
            seekSerial++
            invalidateCapture()
            metrics.retrying = false
            watchdog.reset()
            emit("seekBaseline", mapOf("bytes" to metrics.bytes.get(),
                "networkBytes" to metrics.networkBytes.get(), "seekSerial" to seekSerial))
            player.seekTo(positionMs.coerceAtLeast(0))
        }
    }

    fun command(method: String, args: Map<*, *>) {
        if (released || failed) return
        when (method) {
            "play" -> if (!suspended) {
                interrupted = false
                player.play()
            }
            "pause" -> { player.pause(); watchdog.reset() }
            "abort" -> stopFailedPlayback()
            "clearInterruption" -> if (!suspended) {
                interrupted = false
                snapshot("state")
            }
            "setSpeed" -> player.setPlaybackSpeed((args["speed"] as Number).toFloat())
            "setVolume" -> player.volume = (args["volume"] as Number).toFloat().coerceIn(0f, 1f)
            "selectSubtitleTrack" -> selectSubtitleTrack(args)
            "selectAudioTrack" -> selectAudioTrack(args)
            "setLoudnessGain" -> setLoudnessGain((args["gainMb"] as? Number)?.toInt() ?: 0)
            "setSubtitleStyle" -> {
                subtitleStyle = media3SubtitleStyle(
                    args["fontScale"] as? Number, args["bottomPaddingFraction"] as? Number,
                    args["backgroundOpacity"] as? Number, subtitleStyle
                )
                output?.applySubtitleStyle(subtitleStyle.fontScale,
                    subtitleStyle.bottomPaddingFraction, subtitleStyle.backgroundOpacity)
            }
            "fit" -> {
                fit = args["fit"] as String
                output?.resize(player.videoSize, fit)
            }
            "suspend" -> if (!suspended) {
                suspended = true
                invalidateCapture()
                firstFrame = false
                output?.surface?.keepScreenOn = false
                player.pause()
                watchdog.reset()
                seekAt = null
                player.stop()
                ready = false
                handler.removeCallbacks(tick)
            }
            "resume" -> if (suspended) {
                suspended = false
                if (output?.surface?.holder?.surface?.isValid == true) boundAt = SystemClock.elapsedRealtime()
                player.prepare()
            }
        }
    }

    private fun selectSubtitleTrack(args: Map<*, *>) {
        val groups = player.currentTracks.groups
        val selection = media3SubtitleSelection(
            args["enabled"] as? Boolean, args["groupIndex"] as? Number, args["trackIndex"] as? Number,
            groups, { it.type == C.TRACK_TYPE_TEXT }, { it.length }
        )
        val parameters = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, selection == null)
        if (selection == null) {
            player.trackSelectionParameters = parameters.build()
            output?.subtitles?.setCues(emptyList())
        } else {
            player.trackSelectionParameters = parameters.addOverride(TrackSelectionOverride(
                groups[selection.groupIndex].mediaTrackGroup, selection.trackIndex
            )).build()
        }
        reportSubtitleTracks(player.currentTracks)
    }

    private fun selectAudioTrack(args: Map<*, *>) {
        val groupIndex = (args["groupIndex"] as? Number)?.toInt() ?: return
        val trackIndex = (args["trackIndex"] as? Number)?.toInt() ?: return
        val group = player.currentTracks.groups.getOrNull(groupIndex) ?: return
        if (group.type != C.TRACK_TYPE_AUDIO || trackIndex !in 0 until group.length ||
            !group.isTrackSupported(trackIndex)) return
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
            .addOverride(TrackSelectionOverride(group.mediaTrackGroup, trackIndex))
            .build()
        reportAudioTracks(player.currentTracks)
    }

    private fun setLoudnessGain(value: Int) {
        loudnessGainMb = clampLoudnessGainMb(value)
        if (loudnessGainMb == 0) {
            releaseLoudnessEnhancer()
            return
        }
        rebuildLoudnessEnhancer(player.audioSessionId)
    }

    private fun rebuildLoudnessEnhancer(sessionId: Int) {
        releaseLoudnessEnhancer()
        if (loudnessGainMb <= 0 || sessionId == C.AUDIO_SESSION_ID_UNSET) return
        try {
            loudnessEnhancer = LoudnessEnhancer(sessionId).apply {
                setTargetGain(loudnessGainMb)
                enabled = true
            }
        } catch (_: Throwable) {
            loudnessEnhancer = null
        }
    }

    private fun releaseLoudnessEnhancer() {
        try { loudnessEnhancer?.enabled = false } catch (_: Throwable) { }
        try { loudnessEnhancer?.release() } catch (_: Throwable) { }
        loudnessEnhancer = null
    }

    fun captureFrame(
        album: MediaAlbumBridge,
        finish: (String?, Map<String, Any>?) -> Unit
    ) {
        val view = output?.surface
        val valid = view?.holder?.surface?.isValid == true
        val size = if (released) null else player.videoSize
        val width = size?.width ?: 0
        val height = size?.height ?: 0
        val error = frameCaptureError(Build.VERSION.SDK_INT, !released && !failed && !suspended,
            firstFrame, valid, width, height, capturePending)
        if (error != null || view == null) {
            finish(error ?: "CAPTURE_NOT_READY", null)
            return
        }

        // Preserve the video's proportions and cap the temporary bitmap at 4K.
        val scale = minOf(1.0, 3840.0 / maxOf(width, height), 2160.0 / minOf(width, height))
        val w = (width * scale).roundToInt().coerceAtLeast(1)
        val h = (height * scale).roundToInt().coerceAtLeast(1)
        val position = player.currentPosition.coerceAtLeast(0)
        val allowed = AtomicBoolean(true)
        fun current() = allowed.get() && view.holder.surface.isValid
        fun complete(code: String?, file: File? = null) {
            capturePending = false
            captureAllowed = null
            var delivered = false
            try {
                val frame = file?.let {
                    mapOf("path" to it.path, "width" to w, "height" to h, "positionMs" to position)
                }
                finish(code, frame)
                delivered = true
            } catch (_: OutOfMemoryError) {
                finish("CAPTURE_MEMORY", null)
            } catch (_: Exception) {
                finish("CAPTURE_WRITE", null)
            } finally {
                if (!delivered && file != null) album.discardFrame(file)
            }
        }

        captureAllowed = allowed
        capturePending = true
        requestAlbumFrame(
            allocate = { Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888) },
            recycle = Bitmap::recycle,
            request = { bitmap, copied ->
                // This handler must outlive playback's handler cleanup.
                PixelCopy.request(view, bitmap, { copied(it == PixelCopy.SUCCESS) },
                    Handler(Looper.getMainLooper()))
            },
            current = ::current,
            encode = { bitmap ->
                album.writeFrame(bitmap, allowed::get) { error, file ->
                    val valid = try {
                        current()
                    } catch (_: OutOfMemoryError) {
                        false
                    } catch (_: Exception) {
                        false
                    }
                    val result = if (!valid) "CAPTURE_STALE" else when (error) {
                        "ALBUM_MEMORY" -> "CAPTURE_MEMORY"
                        null -> null
                        else -> "CAPTURE_WRITE"
                    }
                    if (result == null && file != null) {
                        complete(null, file)
                    } else {
                        val cleanup = file?.let(album::discardFrame)
                        complete(if (cleanup != null) "CAPTURE_CLEANUP" else result ?: "CAPTURE_WRITE")
                    }
                }
            },
            fail = { complete(it) }
        )
    }

    private fun invalidateCapture() {
        captureAllowed?.set(false)
    }

    fun attach(view: Media3PlatformView, initial: Boolean = false) {
        if (released || failed || output === view) return
        output?.let { detach(it) }
        output = view
        view.setShutterVisible(true)
        firstFrame = false
        val holder = view.surface.holder
        holder.addCallback(this)
        if (holder.surface.isValid) surfaceCreated(holder) else surfaceDestroyed(holder)
        player.setVideoSurfaceView(view.surface)
        view.applySubtitleStyle(subtitleStyle.fontScale,
            subtitleStyle.bottomPaddingFraction, subtitleStyle.backgroundOpacity)
        view.subtitles.setCues(if (subtitlesDisabled) emptyList() else player.currentCues.cues)
        view.resize(player.videoSize, fit)
        view.surface.keepScreenOn = !suspended && player.playWhenReady
        // READY may have gone to the old view. Only the new surface can confirm its first frame.
        if (!initial) {
            snapshot("snapshot")
            reportSubtitleTracks(player.currentTracks)
        }
    }

    fun detach(view: Media3PlatformView) {
        view.setShutterVisible(true)
        if (output !== view) return
        firstFrame = false
        invalidateCapture()
        output = null
        view.surface.keepScreenOn = false
        view.surface.holder.removeCallback(this)
        boundAt = Long.MAX_VALUE
        player.clearVideoSurfaceView(view.surface)
        view.subtitles.setCues(emptyList())
    }

    override fun surfaceCreated(holder: SurfaceHolder) = surfaceChangedState(holder, true)
    override fun surfaceDestroyed(holder: SurfaceHolder) = surfaceChangedState(holder, false)

    private fun surfaceChangedState(holder: SurfaceHolder, available: Boolean) {
        if (output?.surface?.holder !== holder) return
        invalidateCapture()
        firstFrame = false
        surfaceEpoch++
        boundAt = if (available) SystemClock.elapsedRealtime() else Long.MAX_VALUE
        emit("surfaceReset", mapOf("valid" to available))
        if (available) reportSurface(holder)
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        reportSurface(holder)
    }

    private fun reportSurface(holder: SurfaceHolder) {
        val view = output?.surface ?: return
        if (view.holder !== holder) return
        emit("surface", mapOf("surfaceType" to "surfaceView", "valid" to holder.surface.isValid,
            "viewW" to view.width, "viewH" to view.height,
            "surfaceW" to holder.surfaceFrame.width(), "surfaceH" to holder.surfaceFrame.height()))
    }

    private fun emit(type: String, fields: Map<String, Any?> = emptyMap()) {
        if (released || failed) return
        send(this, fields + mapOf("ownerId" to key.owner, "generation" to key.generation,
            "surfaceEpoch" to surfaceEpoch, "seq" to ++sequence, "type" to type, "viewId" to output?.id))
    }

    private fun snapshot(type: String) {
        val size = player.videoSize
        val live = isLive
        emit(type, mapOf(
            "state" to player.playbackState, "loading" to player.isLoading, "seekSerial" to seekSerial,
            "suppression" to player.playbackSuppressionReason,
            "bytes" to metrics.bytes.get(), "retrying" to metrics.retrying,
            "networkBytes" to metrics.networkBytes.get(), "prefetch" to metrics.prefetch.label,
            "videoReady" to readiness.videoReady, "audioReady" to readiness.audioReady,
            "audioTrackInit" to audioTrackInit,
            "totalBuffer" to player.totalBufferedDuration,
            "frames" to player.videoDecoderCounters?.renderedOutputBufferCount,
            "positionMs" to player.currentPosition, "bufferedMs" to player.bufferedPosition,
            "durationMs" to player.duration.takeUnless { it == C.TIME_UNSET },
            "playing" to player.isPlaying, "playWhenReady" to player.playWhenReady,
            "ready" to (player.playbackState == Player.STATE_READY),
            "buffering" to (player.playbackState == Player.STATE_BUFFERING),
            "completed" to (player.playbackState == Player.STATE_ENDED),
            "isLive" to live, "seekable" to (!live && player.isCurrentMediaItemSeekable),
            "interrupted" to interrupted,
            "suppressed" to (player.playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE),
            "speed" to player.playbackParameters.speed.toDouble(),
            "width" to size.width, "height" to size.height,
            "hasVideo" to player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO)
        ))
    }

    private fun checkPlaybackWatchdog() {
        val frameCount = player.videoDecoderCounters?.renderedOutputBufferCount ?: 0
        when (watchdog.evaluate(Media3WatchdogSample(
            nowMs = SystemClock.elapsedRealtime(), ready = player.playbackState == Player.STATE_READY,
            playWhenReady = player.playWhenReady, positionMs = player.currentPosition,
            renderedFrames = frameCount, hasVideo = player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO),
            buffering = player.playbackState == Player.STATE_BUFFERING,
            ended = player.playbackState == Player.STATE_ENDED
        ))) {
            Media3WatchdogAction.MICRO_REFRESH -> {
                runCatching { player.seekTo(player.currentPosition) }
                emit("watchdogRefresh")
            }
            Media3WatchdogAction.STALL_ERROR, Media3WatchdogAction.VIDEO_STALL -> {
                emit("videoStall", mapOf("reason" to "WATCHDOG"))
                fail(PlaybackException.ERROR_CODE_DECODING_FAILED, "VIDEO_STALL")
            }
            Media3WatchdogAction.NONE -> Unit
        }
    }

    override fun onEvents(player: Player, events: Player.Events) {
        if (released || failed || suspended) return
        val state = player.playbackState
        if (!player.playWhenReady || state != Player.STATE_READY) watchdog.reset()
        output?.surface?.keepScreenOn = player.playWhenReady &&
            (state == Player.STATE_READY || state == Player.STATE_BUFFERING)
        if (events.contains(Player.EVENT_VIDEO_SIZE_CHANGED)) output?.resize(player.videoSize, fit)
        val seekDone = seekAt != null && state == Player.STATE_READY &&
            (!ready || events.contains(Player.EVENT_POSITION_DISCONTINUITY))
        if (seekDone) {
            emit("seekTime", mapOf("ms" to SystemClock.elapsedRealtime() - requireNotNull(seekAt)))
            seekAt = null
        }
        val type = when {
            seekDone -> "ready"
            state == Player.STATE_READY && !ready -> "ready"
            state == Player.STATE_ENDED -> "completed"
            events.contains(Player.EVENT_VIDEO_SIZE_CHANGED) -> "videoSize"
            state == Player.STATE_BUFFERING -> "buffering"
            player.isPlaying -> "playing"
            else -> "state"
        }
        ready = state == Player.STATE_READY
        snapshot(type)
        handler.removeCallbacks(tick)
        if (player.isPlaying || state == Player.STATE_BUFFERING) handler.postDelayed(tick, 250)
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY ||
            reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS) interrupted = true
        if (playWhenReady) interrupted = false
        if (!playWhenReady) watchdog.reset()
    }

    override fun onAudioSessionIdChanged(audioSessionId: Int) {
        if (!released && loudnessGainMb > 0) rebuildLoudnessEnhancer(audioSessionId)
    }

    override fun onRenderedFirstFrame(eventTime: AnalyticsListener.EventTime, output: Any, renderTimeMs: Long) {
        val surface = this.output?.surface?.holder?.surface ?: return
        if (surface !== output || !surface.isValid || renderTimeMs < boundAt ||
            firstFrame || suspended || released || failed) return
        firstFrame = true
        snapshot("firstFrame")
    }

    override fun onCues(cueGroup: CueGroup) {
        output?.subtitles?.setCues(if (subtitlesDisabled) emptyList() else cueGroup.cues)
    }

    private val subtitlesDisabled get() =
        player.trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)

    private fun reportSubtitleTracks(tracks: Tracks) {
        emit("subtitleTracks", mapOf(
            "disabled" to subtitlesDisabled,
            "tracks" to media3SubtitleTracks(tracks.groups,
                { it.type == C.TRACK_TYPE_TEXT }, { it.length }) { group, index ->
                val format = group.getTrackFormat(index)
                Media3SubtitleTrack(format.label, format.language, format.sampleMimeType,
                    group.isTrackSelected(index), group.isTrackSupported(index))
            }
        ))
    }

    private fun reportAudioTracks(tracks: Tracks) {
        val rows = buildList {
            tracks.groups.forEachIndexed { groupIndex, group ->
                if (group.type != C.TRACK_TYPE_AUDIO) return@forEachIndexed
                for (trackIndex in 0 until group.length) {
                    val format = group.getTrackFormat(trackIndex)
                    add(mapOf(
                        "groupIndex" to groupIndex,
                        "trackIndex" to trackIndex,
                        "label" to safeAudioTrackText(format.label, 80),
                        "language" to safeAudioTrackText(format.language, 16),
                        "mimeType" to safeAudioTrackText(format.sampleMimeType, 48),
                        "channels" to format.channelCount.takeIf { it != Format.NO_VALUE },
                        "sampleRate" to format.sampleRate.takeIf { it != Format.NO_VALUE },
                        "selected" to group.isTrackSelected(trackIndex),
                        "supported" to group.isTrackSupported(trackIndex)
                    ))
                }
            }
        }
        emit("audioTracks", mapOf("tracks" to rows))
    }

    @Suppress("DEPRECATION") // TrackSelectionArray retains the renderer index, unlike Tracks.
    override fun onTracksChanged(tracks: Tracks) {
        if (released || failed || suspended) return
        watchdog.reset()
        val selected = player.currentTrackSelections
        readiness.audio = null
        readiness.video = null
        for (index in 0 until selected.length) {
            if (selected[index] == null) continue
            when (player.getRendererType(index)) {
                C.TRACK_TYPE_AUDIO -> readiness.audio = index
                C.TRACK_TYPE_VIDEO -> readiness.video = index
            }
        }
        if (tracks.groups.isNotEmpty()) lastTracks = tracks
        reportSubtitleTracks(tracks)
        reportAudioTracks(tracks)
        reportTracks(tracks, "selection")
        if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSelected(C.TRACK_TYPE_VIDEO)) {
            failUnselectedTrack(tracks, C.TRACK_TYPE_VIDEO, "VIDEO")
        } else if (tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSelected(C.TRACK_TYPE_AUDIO)) {
            failUnselectedTrack(tracks, C.TRACK_TYPE_AUDIO, "AUDIO")
        }
    }

    private fun failUnselectedTrack(tracks: Tracks, type: Int, kind: String) {
        val support = tracks.groups.filter { it.type == type }.maxOfOrNull { group ->
            (0 until group.length).maxOf { group.getTrackSupport(it) }
        }
        val code = if (support == C.FORMAT_EXCEEDS_CAPABILITIES)
            PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES
        else PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED
        fail(code, Media3TrackDiagnostics.category(kind, support))
    }

    private fun reportTracks(tracks: Tracks, stage: String) {
        for (kind in listOf(C.TRACK_TYPE_VIDEO, C.TRACK_TYPE_AUDIO)) {
            val groups = tracks.groups.filter { it.type == kind }
            var count = 0
            // Report selected tracks first, then a bounded sample of the alternatives.
            tracksBySelection@ for (selected in listOf(true, false)) {
                for (group in groups) {
                    for (index in 0 until group.length) {
                        if (count >= 4) break@tracksBySelection
                        if (group.isTrackSelected(index) != selected) continue
                        reportTrack(group.getTrackFormat(index), kind == C.TRACK_TYPE_VIDEO,
                            stage, group.getTrackSupport(index), selected)
                        count++
                    }
                }
            }
        }
    }

    private fun reportTrack(format: Format, video: Boolean, stage: String, support: Int?, selected: Boolean?) {
        val kind = if (video) "video" else "audio"
        val active = activeDecoders[kind]?.takeIf { decoderInputFormats[kind] == format }
        emit("trackFormat", Media3TrackDiagnostics.format(format, video) + mapOf(
            "kind" to kind, "stage" to stage, "support" to support, "selected" to selected,
            "decoderMode" to active?.let { decoderMode(kind, it) }
        ))
    }

    private fun decoderMode(kind: String, name: String): String =
        if (kind == "audio" && name.startsWith("ffmpeg")) "ffmpeg" else renderers.decoderMode(name)

    private fun decoder(kind: String, name: String) {
        if (released || failed || suspended) return
        activeDecoders[kind] = name
        val safeName = name.takeIf { it.matches(Regex("[a-zA-Z0-9._+-]{1,96}")) } ?: "unknown"
        emit("decoder", mapOf("kind" to kind, "decoder" to safeName, "decoderMode" to decoderMode(kind, name)))
    }

    override fun onAudioDecoderReleased(eventTime: AnalyticsListener.EventTime, decoderName: String) {
        if (activeDecoders.remove("audio", decoderName)) decoderInputFormats.remove("audio")
    }

    override fun onVideoDecoderReleased(eventTime: AnalyticsListener.EventTime, decoderName: String) {
        if (activeDecoders.remove("video", decoderName)) decoderInputFormats.remove("video")
    }

    override fun onAudioDecoderInitialized(
        eventTime: AnalyticsListener.EventTime, decoderName: String, initializedTimestampMs: Long,
        initializationDurationMs: Long
    ) = decoder("audio", decoderName)

    override fun onVideoDecoderInitialized(
        eventTime: AnalyticsListener.EventTime, decoderName: String, initializedTimestampMs: Long,
        initializationDurationMs: Long
    ) = decoder("video", decoderName)

    override fun onVideoInputFormatChanged(
        eventTime: AnalyticsListener.EventTime, format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?
    ) {
        decoderInputFormats["video"] = format
        val color = format.colorInfo
        val profile = runCatching { CodecSpecificDataUtil.getCodecProfileAndLevel(format) }.getOrNull()
        emit("videoFormat", mapOf(
            "codec" to when (format.sampleMimeType) {
                MimeTypes.VIDEO_H265 -> "HEVC"
                MimeTypes.VIDEO_H264 -> "AVC"
                MimeTypes.VIDEO_AV1 -> "AV1"
                MimeTypes.VIDEO_DOLBY_VISION -> "DV"
                else -> "other"
            },
            "profile" to profile?.first, "level" to profile?.second,
            "depth" to color?.lumaBitdepth, "chroma" to color?.chromaBitdepth,
            "space" to when (color?.colorSpace) {
                C.COLOR_SPACE_BT709 -> "BT709"
                C.COLOR_SPACE_BT601 -> "BT601"
                C.COLOR_SPACE_BT2020 -> "BT2020"
                else -> null
            },
            "transfer" to when (color?.colorTransfer) {
                C.COLOR_TRANSFER_ST2084 -> "PQ"
                C.COLOR_TRANSFER_HLG -> "HLG"
                C.COLOR_TRANSFER_SDR -> "SDR"
                else -> null
            }
        ))
    }

    override fun onAudioInputFormatChanged(
        eventTime: AnalyticsListener.EventTime, format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?
    ) {
        decoderInputFormats["audio"] = format
        audioMime = format.sampleMimeType
        // MKV CodecPrivate starts with fLaC and a 34-byte STREAMINFO block.
        val stream = format.initializationData.firstOrNull()
        val flac = format.sampleMimeType == MimeTypes.AUDIO_FLAC
        val sourceBits = if (flac && stream != null && stream.size >= 42 &&
            stream[0] == 0x66.toByte() && stream[1] == 0x4c.toByte() &&
            stream[2] == 0x61.toByte() && stream[3] == 0x43.toByte() &&
            (stream[4].toInt() and 127) == 0 && stream[5].toInt() == 0 &&
            stream[6].toInt() == 0 && stream[7].toInt() == 34) {
            runCatching { FlacStreamMetadata(stream, 8).bitsPerSample }.getOrNull()
        } else null
        emit("audioFormat", mapOf("channels" to format.channelCount, "sampleRate" to format.sampleRate,
            "flac" to flac, "sourceBits" to sourceBits, "pcm" to format.pcmEncoding))
    }

    override fun onAudioTrackInitialized(eventTime: AnalyticsListener.EventTime, audioTrackConfig: AudioSink.AudioTrackConfig) {
        audioTrackInit = true
        emit("audioTrack", mapOf("pcm" to audioTrackConfig.encoding, "sampleRate" to audioTrackConfig.sampleRate,
            "mask" to audioTrackConfig.channelConfig))
    }

    override fun onAudioTrackReleased(eventTime: AnalyticsListener.EventTime, audioTrackConfig: AudioSink.AudioTrackConfig) {
        audioTrackInit = false
        emit("audioTrackReleased")
    }

    override fun onAudioPositionAdvancing(eventTime: AnalyticsListener.EventTime, playoutStartSystemTimeMs: Long) =
        emit("audioAdvancing")

    override fun onRendererReadyChanged(eventTime: AnalyticsListener.EventTime, rendererIndex: Int,
                                        rendererTrackType: Int, isRendererReady: Boolean) {
        val kind = when (rendererTrackType) {
            C.TRACK_TYPE_AUDIO -> "audio"
            C.TRACK_TYPE_VIDEO -> "video"
            else -> return
        }
        if (readiness.update(rendererIndex, isRendererReady)) {
            emit("renderer", mapOf("kind" to kind, "rendererReady" to isRendererReady, "index" to rendererIndex))
        }
    }

    override fun onAudioSinkError(eventTime: AnalyticsListener.EventTime, audioSinkError: Exception) = emit("sinkError")
    override fun onAudioCodecError(eventTime: AnalyticsListener.EventTime, audioCodecError: Exception) = emit("audioError")
    override fun onVideoCodecError(eventTime: AnalyticsListener.EventTime, videoCodecError: Exception) = emit("videoError")
    override fun onAudioUnderrun(eventTime: AnalyticsListener.EventTime, bufferSize: Int,
                                 bufferSizeMs: Long, elapsedSinceLastFeedMs: Long) = emit("underrun")

    override fun onLoadStarted(eventTime: AnalyticsListener.EventTime, loadEventInfo: LoadEventInfo,
                               mediaLoadData: MediaLoadData, retryCount: Int) {
        if (++loadStarts <= 6) emit("loadStart", mapOf("offset" to loadEventInfo.dataSpec.position))
    }

    override fun onLoadCanceled(eventTime: AnalyticsListener.EventTime, loadEventInfo: LoadEventInfo,
                                mediaLoadData: MediaLoadData) {
        if (++loadCancels <= 6) emit("loadCancel", mapOf("offset" to loadEventInfo.dataSpec.position,
            "bytes" to loadEventInfo.bytesLoaded))
    }

    override fun onLoadError(eventTime: AnalyticsListener.EventTime, loadEventInfo: LoadEventInfo,
                             mediaLoadData: MediaLoadData, error: IOException, wasCanceled: Boolean) {
        emit("loadError", mapOf("offset" to loadEventInfo.dataSpec.position,
            "category" to Media3DataSource.errorCategory(error),
            "ms" to loadEventInfo.loadDurationMs, "retrying" to metrics.retrying))
    }

    override fun onPlayerError(error: PlaybackException) {
        if (released || failed) return
        val rendererError = (error as? ExoPlaybackException)
            ?.takeIf { it.type == ExoPlaybackException.TYPE_RENDERER }
        val rendererFormat = rendererError?.rendererFormat
        val kind = when {
            MimeTypes.isVideo(rendererFormat?.sampleMimeType) -> "VIDEO"
            MimeTypes.isAudio(rendererFormat?.sampleMimeType) -> "AUDIO"
            rendererError != null && rendererError.rendererIndex in 0 until player.rendererCount ->
                when (player.getRendererType(rendererError.rendererIndex)) {
                    C.TRACK_TYPE_VIDEO -> "VIDEO"
                    C.TRACK_TYPE_AUDIO -> "AUDIO"
                    else -> null
                }
            else -> null
        }
        val formatCategory = Media3TrackDiagnostics.errorCategory(
            error.errorCode, kind, rendererError?.rendererFormatSupport)
        if (formatCategory != null ||
            error.errorCode == PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES ||
            error.errorCode == PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED) {
            if (rendererFormat != null && kind != null) {
                reportTrack(rendererFormat, kind == "VIDEO", "error", rendererError.rendererFormatSupport, null)
            }
            reportTracks(player.currentTracks.takeIf { it.groups.isNotEmpty() } ?: lastTracks, "error")
        }
        if (!suspended && error is ExoPlaybackException && error.type == ExoPlaybackException.TYPE_RENDERER &&
            renderers.fallbackToPlatform(error.rendererIndex, error.rendererFormat?.sampleMimeType ?: audioMime)) {
            // Wait for the transition to IDLE. prepare() preserves the item, position and play intent.
            handler.post {
                if (!released && !failed && !suspended && player.playerError === error) {
                    firstFrame = false
                    invalidateCapture()
                    ready = false
                    seekAt = null
                    if (boundAt != Long.MAX_VALUE) boundAt = SystemClock.elapsedRealtime()
                    emit("flacFallback")
                    player.prepare()
                }
            }
            return
        }
        val causes = generateSequence<Throwable>(error) { it.cause }.take(12).toList()
        val status = causes.filterIsInstance<HttpDataSource.InvalidResponseCodeException>().firstOrNull()?.responseCode
        val category = causes.filterIsInstance<MediaResponseFailure>().firstOrNull()?.category
        fail(error.errorCode, category ?: formatCategory ?: "PLAYBACK", status)
    }

    private fun fail(code: Int, category: String, http: Int? = null) {
        if (released || failed) return
        try {
            emit("error", mapOf("code" to code, "category" to category, "http" to http,
                "codeName" to PlaybackException.getErrorCodeName(code)))
        } finally {
            stopFailedPlayback()
        }
    }

    private fun stopFailedPlayback() {
        failed = true
        invalidateCapture()
        handler.removeCallbacksAndMessages(null)
        output?.surface?.keepScreenOn = false
        stopMedia3Loading(player, source::release)
    }

    fun release() {
        if (released) return
        released = true
        watchdog.reset()
        releaseLoudnessEnhancer()
        invalidateCapture()
        source.release()
        handler.removeCallbacksAndMessages(null)
        try {
            player.removeListener(this)
            player.removeAnalyticsListener(this)
            output?.let { detach(it) }
        } finally {
            player.release()
        }
    }
}

internal fun frameCaptureError(
    sdk: Int, active: Boolean, firstFrame: Boolean, validSurface: Boolean,
    width: Int, height: Int, pending: Boolean
): String? = when {
    sdk < 24 -> "CAPTURE_UNSUPPORTED"
    !active -> "CAPTURE_STALE"
    !firstFrame || !validSurface || width <= 0 || height <= 0 -> "CAPTURE_NOT_READY"
    pending -> "CAPTURE_BUSY"
    else -> null
}


// PixelCopy owns the bitmap until its callback. A successful callback hands
// ownership to the encoder; all other paths release it here.
internal fun <T : Any> requestAlbumFrame(
    allocate: () -> T,
    recycle: (T) -> Unit,
    request: (T, (Boolean) -> Unit) -> Unit,
    current: () -> Boolean,
    encode: (T) -> Unit,
    fail: (String) -> Unit
) {
    val bitmap = try {
        allocate()
    } catch (_: OutOfMemoryError) {
        fail("CAPTURE_MEMORY")
        return
    } catch (_: Exception) {
        fail("CAPTURE_NOT_READY")
        return
    }
    var callbackReceived = false
    var queued = false
    try {
        request(bitmap) { copied ->
            callbackReceived = true
            var transferred = false
            val error = try {
                when {
                    !current() -> "CAPTURE_STALE"
                    !copied -> "CAPTURE_PIXEL_COPY"
                    else -> {
                        encode(bitmap)
                        transferred = true
                        null
                    }
                }
            } catch (_: OutOfMemoryError) {
                "CAPTURE_MEMORY"
            } catch (_: Exception) {
                "CAPTURE_WRITE"
            } finally {
                if (!transferred) recycle(bitmap)
            }
            if (error != null) fail(error)
        }
        queued = true
    } catch (_: OutOfMemoryError) {
        if (!callbackReceived) fail("CAPTURE_MEMORY")
    } catch (_: Exception) {
        if (!callbackReceived) fail("CAPTURE_NOT_READY")
    } finally {
        if (!queued && !callbackReceived) recycle(bitmap)
    }
}
