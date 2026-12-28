package top.syncwe.xingchen

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory

@UnstableApi
internal class Media3Session(
    context: Context,
    val key: PlaybackKey,
    args: Map<*, *>,
    private val send: (Media3Session, Map<String, Any?>) -> Unit
) : Player.Listener, AnalyticsListener {
    private val handler = Handler(Looper.getMainLooper())
    private val url = args["url"] as String
    private val source = Media3DataSource.create(url, args["trustedOrigin"] as? String, args["headers"] as? Map<*, *>)
    private val player = ExoPlayer.Builder(context, Media3RenderersFactory(context))
        .setMediaSourceFactory(DefaultMediaSourceFactory(source)
            .setLoadErrorHandlingPolicy(Media3DataSource.RetryPolicy()))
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
                output?.texture?.keepScreenOn = false
                player.pause()
                player.stop()
                ready = false
                handler.removeCallbacks(tick)
            }
            "resume" -> if (suspended) {
                suspended = false
                player.prepare()
            }
        }
    }

    fun attach(view: Media3PlatformView, initial: Boolean = false) {
        if (released || failed || output === view) return
        output?.let { detach(it) }
        output = view
        firstFrame = false
        player.setVideoTextureView(view.texture)
        view.subtitles.setCues(player.currentCues.cues)
        view.resize(player.videoSize, fit)
        view.texture.keepScreenOn = !suspended && player.playWhenReady
        // READY may have gone to the old view. Only the new texture can confirm its first frame.
        if (!initial) snapshot("snapshot")
    }

    fun detach(view: Media3PlatformView) {
        if (output !== view) return
        output = null
        view.texture.keepScreenOn = false
        player.clearVideoTextureView(view.texture)
        view.subtitles.setCues(emptyList())
    }

    private fun emit(type: String, fields: Map<String, Any?> = emptyMap()) {
        if (released || failed) return
        send(this, fields + mapOf("ownerId" to key.owner, "generation" to key.generation,
            "seq" to ++sequence, "type" to type, "viewId" to output?.id))
    }

    private fun snapshot(type: String) {
        val size = player.videoSize
        emit(type, mapOf(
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
        output?.texture?.keepScreenOn = player.playWhenReady &&
            (state == Player.STATE_READY || state == Player.STATE_BUFFERING)
        if (events.contains(Player.EVENT_VIDEO_SIZE_CHANGED)) output?.resize(player.videoSize, fit)
        val type = when {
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

    override fun onRenderedFirstFrame() {
        if (output == null || firstFrame || suspended || released || failed) return
        firstFrame = true
        snapshot("firstFrame")
    }

    override fun onCues(cueGroup: CueGroup) {
        output?.subtitles?.setCues(cueGroup.cues)
    }

    override fun onTracksChanged(tracks: Tracks) {
        if (released || failed || suspended) return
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

    override fun onPlayerError(error: PlaybackException) {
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
        output?.texture?.keepScreenOn = false
        player.pause()
    }

    fun release() {
        if (released) return
        released = true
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
