package top.syncwe.xingchen

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.SurfaceHolder
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.CodecSpecificDataUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.extractor.FlacStreamMetadata
import java.io.IOException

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

@UnstableApi
internal class Media3Session(
    context: Context,
    val key: PlaybackKey,
    args: Map<*, *>,
    private val send: (Media3Session, Map<String, Any?>) -> Unit
) : Player.Listener, AnalyticsListener, SurfaceHolder.Callback {
    private val handler = Handler(Looper.getMainLooper())
    private val url = args["url"] as String
    private val metrics = Media3DataSource.Metrics { offset, ms ->
        handler.post { emit("firstByte", mapOf("offset" to offset, "ms" to ms)) }
    }
    private val readiness = RendererReadiness()
    private var audioTrackInit = false
    private var loadStarts = 0
    private var loadCancels = 0
    private var requests = 0
    private val source = Media3DataSource.create(
        url, args["trustedOrigin"] as? String, args["headers"] as? Map<*, *>,
        metrics, args["isLive"] == true
    ) { offset, status, ms ->
        handler.post {
            if (++requests <= 6 || status >= 400 || offset > 0L && requests <= 16) {
                emit("range", mapOf("offset" to offset, "http" to status, "ms" to ms))
            }
        }
    }
    private val renderers = Media3RenderersFactory(context)
    private val player = ExoPlayer.Builder(context, renderers)
        .setMediaSourceFactory(DefaultMediaSourceFactory(source)
            .setLoadErrorHandlingPolicy(Media3DataSource.RetryPolicy(metrics)))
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
    private var ready = false
    private var fit = "contain"
    private var surfaceEpoch = 0L
    private var boundAt = Long.MAX_VALUE
    private var seekAt: Long? = null
    private var seekSerial = 0L
    private var audioMime: String? = null
    private var sequence = 0L
    private val tick = object : Runnable {
        override fun run() {
            if (released || failed || suspended) return
            if (player.isPlaying || player.playbackState == Player.STATE_BUFFERING) {
                snapshot("position")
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
        val item = MediaItem.fromUri(url)
        if (args["isLive"] == true) player.setMediaItem(item)
        else player.setMediaItem(item, (args["startPositionMs"] as Number).toLong().coerceAtLeast(0))
        player.playWhenReady = args["autoPlay"] == true
        player.prepare()
    }

    fun command(method: String, args: Map<*, *>) {
        if (released || failed) return
        when (method) {
            "play" -> if (!suspended) {
                interrupted = false
                player.play()
            }
            "pause" -> player.pause()
            "clearInterruption" -> if (!suspended) {
                interrupted = false
                snapshot("state")
            }
            "seek" -> if (player.isCurrentMediaItemSeekable) {
                seekAt = SystemClock.elapsedRealtime()
                seekSerial++
                metrics.retrying = false
                emit("seekBaseline", mapOf("bytes" to metrics.bytes.get(),
                    "networkBytes" to metrics.networkBytes.get(), "seekSerial" to seekSerial))
                player.seekTo((args["positionMs"] as Number).toLong().coerceAtLeast(0))
            }
            "setSpeed" -> player.setPlaybackSpeed((args["speed"] as Number).toFloat())
            "setVolume" -> player.volume = (args["volume"] as Number).toFloat().coerceIn(0f, 1f)
            "fit" -> {
                fit = args["fit"] as String
                output?.resize(player.videoSize, fit)
            }
            "suspend" -> if (!suspended) {
                suspended = true
                firstFrame = false
                output?.surface?.keepScreenOn = false
                player.pause()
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

    fun attach(view: Media3PlatformView, initial: Boolean = false) {
        if (released || failed || output === view) return
        output?.let { detach(it) }
        output = view
        firstFrame = false
        val holder = view.surface.holder
        holder.addCallback(this)
        if (holder.surface.isValid) surfaceCreated(holder) else surfaceDestroyed(holder)
        player.setVideoSurfaceView(view.surface)
        view.subtitles.setCues(player.currentCues.cues)
        view.resize(player.videoSize, fit)
        view.surface.keepScreenOn = !suspended && player.playWhenReady
        // READY may have gone to the old view. Only the new surface can confirm its first frame.
        if (!initial) snapshot("snapshot")
    }

    fun detach(view: Media3PlatformView) {
        if (output !== view) return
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
            "seekable" to player.isCurrentMediaItemSeekable, "interrupted" to interrupted,
            "suppressed" to (player.playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE),
            "speed" to player.playbackParameters.speed.toDouble(),
            "width" to size.width, "height" to size.height,
            "hasVideo" to player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO)
        ))
    }

    override fun onEvents(player: Player, events: Player.Events) {
        if (released || failed || suspended) return
        val state = player.playbackState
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
    }

    override fun onRenderedFirstFrame(eventTime: AnalyticsListener.EventTime, output: Any, renderTimeMs: Long) {
        val surface = this.output?.surface?.holder?.surface ?: return
        if (surface !== output || !surface.isValid || renderTimeMs < boundAt ||
            firstFrame || suspended || released || failed) return
        firstFrame = true
        snapshot("firstFrame")
    }

    override fun onCues(cueGroup: CueGroup) {
        output?.subtitles?.setCues(cueGroup.cues)
    }

    @Suppress("DEPRECATION") // TrackSelectionArray retains the renderer index, unlike Tracks.
    override fun onTracksChanged(tracks: Tracks) {
        if (released || failed || suspended) return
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
        if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSelected(C.TRACK_TYPE_VIDEO)) {
            fail(PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, "VIDEO")
        } else if (tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSelected(C.TRACK_TYPE_AUDIO)) {
            fail(PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, "AUDIO")
        }
    }

    private fun decoder(kind: String, name: String) {
        val safeName = name.takeIf { it.matches(Regex("[a-zA-Z0-9._+-]{1,96}")) } ?: "unknown"
        emit("decoder", mapOf("kind" to kind, "decoder" to safeName))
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
        if (!suspended && error is ExoPlaybackException && error.type == ExoPlaybackException.TYPE_RENDERER &&
            renderers.fallbackToPlatform(error.rendererIndex, error.rendererFormat?.sampleMimeType ?: audioMime)) {
            // Wait for the transition to IDLE. prepare() preserves the item, position and play intent.
            handler.post {
                if (!released && !failed && !suspended && player.playerError === error) {
                    firstFrame = false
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
        fail(error.errorCode, category ?: "PLAYBACK", status)
    }

    private fun fail(code: Int, category: String, http: Int? = null) {
        if (released || failed) return
        emit("error", mapOf("code" to code, "category" to category, "http" to http,
            "codeName" to PlaybackException.getErrorCodeName(code)))
        failed = true
        handler.removeCallbacks(tick)
        output?.surface?.keepScreenOn = false
        player.pause()
    }

    fun release() {
        if (released) return
        released = true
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
