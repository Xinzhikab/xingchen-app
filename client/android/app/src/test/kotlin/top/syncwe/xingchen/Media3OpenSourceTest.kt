package top.syncwe.xingchen

import androidx.media3.common.MediaItem
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.ForwardingTimeline
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.SinglePeriodTimeline
import java.lang.reflect.Proxy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

@UnstableApi
class Media3OpenSourceTest {
    private val file = "https://video.invalid/movie.mp4"

    @Test fun liveSourcesHaveNoPrefetchTargetOrInitialSeek() {
        for ((args, expectedHls) in listOf(
            mapOf("url" to "https://live.invalid/stream.M3U8?ttl=1", "isLive" to true) to true,
            mapOf("url" to "https://live.invalid/stream.%66lv?ttl=1") to false,
            mapOf("url" to "https://live.invalid/play", "isLive" to true, "hls" to true) to true,
            mapOf("url" to file, "isLive" to true) to false
        )) {
            val source = Media3OpenSource(args)
            assertTrue(source.isLive)
            assertTrue(source.isLiveDuringPlayback(false))
            assertEquals(expectedHls, source.hls)
            assertNull(source.startPosition(42_000))
            val factory = Media3DataSource.create(source,
                Media3RequestHeaders(source.video, source.audio, null, null, false),
                Media3DataSource.Metrics { _, _ -> }) { _, _, _ -> }
            try {
                assertNull(factory.initial)
                assertSame(factory.client, factory.session.client)
            } finally {
                factory.release()
            }
        }
    }

    @Test fun hlsVodKeepsResumeAndOnlyBecomesLiveWhenPlayerReportsIt() {
        for (args in listOf(
            mapOf("url" to "https://video.invalid/movie.%6D3U8?ttl=1"),
            mapOf("url" to "https://video.invalid/movie", "hls" to true)
        )) {
            val source = Media3OpenSource(args)
            assertFalse(source.isLive)
            assertTrue(source.hls)
            assertNull(source.prefetchTarget)
            assertEquals(42_000L, source.startPosition(42_000))
            assertFalse(source.isLiveDuringPlayback(false))
            assertTrue(source.isLiveDuringPlayback(true))
            val media = stub()
            assertSame(media, source.build({ error("Unexpected merge failure") }) { _, hls ->
                assertTrue(hls)
                media
            })
        }
    }

    @Test fun ordinaryVodKeepsItsPrefetchTargetAndResumePosition() {
        val source = Media3OpenSource(mapOf("url" to "$file?suffix=.m3u8"))
        assertEquals(source.video, source.prefetchTarget)
        assertEquals(42_000L, source.startPosition(42_000))
        assertEquals(0L, source.startPosition(-1))
        assertNull(Media3OpenSource(mapOf("url" to "https://video.invalid/manifest.mpd")).prefetchTarget)
    }

    @Test fun refusesLiveAndManifestInputsOnEitherSideOfASeparateTrackMerge() {
        val audio = "https://audio.invalid/track.m4s"
        for (args in listOf(
            mapOf("url" to file, "audioUrl" to audio, "isLive" to true),
            mapOf("url" to file, "audioUrl" to audio, "hls" to true)
        )) {
            assertThrows(IncompatibleMedia3Tracks::class.java) { Media3OpenSource(args) }
        }
        for (name in listOf("stream.M3U8", "stream.m3u", "movie.mpd", "stream.%66lv", "movie.ism/Manifest")) {
            val incompatible = "https://media.invalid/$name?ttl=1"
            assertThrows(IncompatibleMedia3Tracks::class.java) {
                Media3OpenSource(mapOf("url" to incompatible, "audioUrl" to audio))
            }
            assertThrows(IncompatibleMedia3Tracks::class.java) {
                Media3OpenSource(mapOf("url" to file, "audioUrl" to incompatible))
            }
        }
    }

    @Test fun realTrackTimelinesMustBeSeekableStaticVod() {
        fun timeline(seekable: Boolean, dynamic: Boolean = false, live: Boolean = false) =
            SinglePeriodTimeline(60_000_000, seekable, dynamic, live, null, MediaItem.EMPTY)
        assertTrue(compatibleMedia3TrackTimeline(timeline(true)))
        assertFalse(compatibleMedia3TrackTimeline(timeline(false)))
        assertFalse(compatibleMedia3TrackTimeline(timeline(true, dynamic = true)))
        assertFalse(compatibleMedia3TrackTimeline(timeline(true, live = true)))
        assertFalse(compatibleMedia3TrackTimeline(Timeline.EMPTY))
        val placeholder = object : ForwardingTimeline(timeline(false)) {
            override fun getWindow(index: Int, window: Timeline.Window, projectionUs: Long) =
                super.getWindow(index, window, projectionUs).apply { isPlaceholder = true }
        }
        assertTrue(compatibleMedia3TrackTimeline(placeholder))
    }

    @Test fun audioUrlMustBeAnAbsoluteHttpsMediaUrlWithoutCredentials() {
        for (invalid in listOf("", "http://audio.invalid/x", "/x", "file:///x",
            "https:audio.invalid/x", "https:///audio.invalid/x", "https://@audio.invalid/x",
            "https://user:fixture@audio.invalid/x", "https://audio.invalid/x\n", 7)) {
            val error = assertThrows(IllegalArgumentException::class.java) {
                Media3OpenSource(mapOf("url" to file, "audioUrl" to invalid))
            }
            assertEquals("Invalid HTTPS media URL", error.message)
        }
    }

    private fun stub(): MediaSource = Proxy.newProxyInstance(
        MediaSource::class.java.classLoader, arrayOf(MediaSource::class.java)
    ) { _, _, _ -> error("Unexpected source call") } as MediaSource

    @Test fun buildsTwoChildrenInVideoThenAudioOrderWithMedia3Merge() {
        val video = stub()
        val audio = stub()
        val audioUrl = "https://audio.invalid/track.m4s?ttl=1"
        val source = Media3OpenSource(mapOf("url" to file, "audioUrl" to audioUrl))
        val created = mutableListOf<Pair<String, Boolean>>()
        val unexpected = { error("Unexpected merge failure") }
        val merged = source.build(unexpected) { url, hls ->
            created += url.toString() to hls
            if (url == source.video) video else audio
        }
        assertEquals(listOf(file to false, audioUrl to false), created)
        assertTrue(merged is MergingMediaSource)
        assertNull(source.prefetchTarget)
        assertSame(video, Media3OpenSource(mapOf("url" to file)).build(unexpected) { _, _ -> video })
    }
}
