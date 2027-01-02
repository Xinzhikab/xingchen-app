package top.syncwe.xingchen

import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.WrappingMediaSource
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

private fun media3HttpsUrl(value: Any?): HttpUrl {
    val url = (value as? String)?.takeIf { raw ->
        val authority = raw.drop(8).takeWhile { it !in "/?#" }
        raw.startsWith("https://", ignoreCase = true) && authority.isNotEmpty() &&
            '@' !in authority && raw.none { it <= ' ' || it == '\u007f' || it == '\\' }
    }?.toHttpUrlOrNull()
    require(url != null && url.isHttps && url.username.isEmpty() && url.password.isEmpty()) {
        "Invalid HTTPS media URL"
    }
    return url
}

private fun HttpUrl.hasSuffix(suffix: String) = pathSegments.last().endsWith(suffix, ignoreCase = true)

private fun HttpUrl.isPlaylistOrLive() =
    hasSuffix(".m3u8") || hasSuffix(".m3u") || hasSuffix(".mpd") || hasSuffix(".flv") ||
        pathSegments.any { it.endsWith(".ism", true) || it.endsWith(".isml", true) }

internal class IncompatibleMedia3Tracks : IllegalArgumentException("Separate tracks require seekable VOD")

internal class Media3OpenSource(args: Map<*, *>) {
    val video = media3HttpsUrl(args["url"])
    val audio = args["audioUrl"]?.let(::media3HttpsUrl)
    val hls = args["hls"] == true || video.hasSuffix(".m3u8")
    val isLive = args["isLive"] == true || video.hasSuffix(".flv")

    init {
        if (audio != null && (isLive || hls || video.isPlaylistOrLive() || audio.isPlaylistOrLive())) {
            throw IncompatibleMedia3Tracks()
        }
    }

    val prefetchTarget = video.takeUnless {
        isLive || hls || audio != null || video.isPlaylistOrLive()
    }

    fun startPosition(value: Any?): Long? =
        if (isLive) null else (value as Number).toLong().coerceAtLeast(0)

    fun isLiveDuringPlayback(playerReportsLive: Boolean) = isLive || playerReportsLive

    @UnstableApi
    fun build(onIncompatibleTrack: () -> Unit, create: (HttpUrl, Boolean) -> MediaSource): MediaSource {
        val primary = create(video, hls)
        if (audio == null) return primary
        return MergingMediaSource(
            true,
            Media3VodTrackSource(primary, onIncompatibleTrack),
            Media3VodTrackSource(create(audio, false), onIncompatibleTrack)
        )
    }
}

@UnstableApi
internal fun compatibleMedia3TrackTimeline(timeline: Timeline): Boolean {
    if (timeline.windowCount != 1 || timeline.periodCount != 1) return false
    val window = timeline.getWindow(0, Timeline.Window())
    return window.isPlaceholder || (window.isSeekable && !window.isLive && !window.isDynamic)
}

// The merged timeline reflects its first child. Validate both child timelines,
// including an extensionless file whose seek map is discovered by the extractor.
@UnstableApi
private class Media3VodTrackSource(media: MediaSource, private val incompatible: () -> Unit) :
    WrappingMediaSource(media) {
    override fun onChildSourceInfoRefreshed(timeline: Timeline) {
        if (compatibleMedia3TrackTimeline(timeline)) super.onChildSourceInfoRefreshed(timeline)
        else incompatible()
    }
}
