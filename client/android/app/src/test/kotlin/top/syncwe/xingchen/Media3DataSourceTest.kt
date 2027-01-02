package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException
import javax.net.ssl.SSLException

@UnstableApi
class Media3DataSourceTest {
    @Test fun disabledExtensionCannotOverwriteSelectedAudioReadiness() {
        val ready = RendererReadiness()
        assertEquals(false, ready.update(2, true)) // AAC event before track selection.
        ready.audio = 2
        ready.video = 0
        assertEquals(true, ready.audioReady)
        assertEquals(false, ready.update(1, false)) // FFmpeg is unselected.
        assertEquals(true, ready.audioReady)
        assertEquals(true, ready.update(0, true))
        assertEquals(true, ready.videoReady)
        assertEquals(true, ready.update(2, false))
        assertEquals(false, ready.audioReady)
        ready.audio = 1
        assertEquals(false, ready.audioReady)
        assertEquals(false, ready.update(2, true))
        assertEquals(false, ready.audioReady)
        assertEquals(true, ready.update(1, true))
        assertEquals(true, ready.audioReady)
    }

    @Test fun loadErrorCategoryDoesNotExposeExceptionDetails() {
        assertEquals("TIMEOUT", Media3DataSource.errorCategory(IOException(SocketTimeoutException("fixture"))))
        assertEquals("RESPONSE", Media3DataSource.errorCategory(MediaResponseFailure("fixture")))
        assertEquals("IO", Media3DataSource.errorCategory(IOException("fixture")))
    }

    @Test fun onlySupportedFlacPrefersExtension() {
        val route = FlacRoute()
        assertEquals(true, route.prefer("audio/flac") { true })
        assertEquals(false, route.prefer("audio/flac") { false })
        assertEquals(false, route.prefer("audio/flac") { throw UnsatisfiedLinkError() })
        var probes = 0
        for (mime in listOf("audio/mp4a-latm", "audio/mpeg", "audio/opus", null)) {
            assertEquals(false, route.prefer(mime) { probes++; true })
        }
        assertEquals(0, probes)
    }

    @Test fun flacRendererFailureFallsBackOncePerSession() {
        val route = FlacRoute()
        assertEquals(false, route.fallback("audio/opus"))
        assertEquals(true, route.fallback("audio/flac"))
        assertEquals(false, route.prefer("audio/flac") { true })
        assertEquals(false, route.fallback("audio/flac"))
        assertEquals(true, FlacRoute().prefer("audio/flac") { true })
    }

    private val origin = "https://room.invalid".toHttpUrl()
    private val request = Request.Builder().url(origin).build()

    @Test fun credentialsAreScopedPerHop() {
        val initial = request.newBuilder().header("Cookie", "fixture").build()
        val local = Media3DataSource.scopedRequest(initial, origin, "fixture")
        assertEquals("fixture", local.header("Authorization"))
        assertNull(local.header("Cookie"))
        for (url in listOf("https://cdn.invalid", "https://room.invalid:444")) {
            val redirect = local.newBuilder().url(url).build()
            assertNull(Media3DataSource.scopedRequest(redirect, origin, "fixture").header("Authorization"))
        }
        assertThrows(MediaResponseFailure::class.java) {
            Media3DataSource.scopedRequest(local.newBuilder().url("http://room.invalid").build(), origin, "fixture")
        }
    }

    @Test fun externalHeadersAreAllowlistedAndRecomputedOnEveryHop() {
        val video = "https://video.bilivideo.com/fixture.m4s".toHttpUrl()
        val policy = Media3RequestHeaders(video, origin.toString(), mapOf(
            "Authorization" to "Bearer fixture",
            "Cookie" to "fixture",
            "X-Session-Token" to "fixture",
            "rEfErEr" to "https://www.bilibili.com/",
            "user-agent" to "Fixture Player",
            "ORIGIN" to "https://www.bilibili.com"
        ), false)
        val direct = policy.apply(Request.Builder().url(video)
            .header("Cookie", "fixture").header("Authorization", "Bearer fixture")
            .header("Proxy-Authorization", "fixture").build())
        assertEquals("https://www.bilibili.com/", direct.header("Referer"))
        assertEquals("Fixture Player", direct.header("User-Agent"))
        assertEquals("https://www.bilibili.com", direct.header("Origin"))
        for (hop in listOf(video.toString(), "https://live.douyucdn.cn/",
            "https://bilivideo.com.foreign.invalid/", "https://notbilivideo.com/", origin.toString())) {
            val next = policy.apply(direct.newBuilder().url(hop).build())
            for (name in listOf("Authorization", "Cookie", "Proxy-Authorization", "X-Session-Token")) {
                assertNull(next.header(name))
            }
            val known = hop == video.toString() || hop == "https://live.douyucdn.cn/"
            assertEquals(if (known) "Fixture Player" else MEDIA3_USER_AGENT, next.header("User-Agent"))
            if (!known) {
                assertNull(next.header("Referer"))
                assertNull(next.header("Origin"))
            }
        }
    }

    @Test fun fifteenCdnGetsUserAgentWithoutCredentialsOrRefererOrigin() {
        val headers = mapOf(
            "User-Agent" to "  115 Fixture  ",
            "Referer" to "https://115.com/",
            "Origin" to "https://115.com",
            "Cookie" to "UID=fixture",
            "Authorization" to "Bearer fixture",
        )
        for (url in listOf(
            "https://cdnfhnfile.115cdn.net/fixture.m4s",
            "https://media.115cdn.com/fixture.m4s",
            "https://dl.115.com/fixture.m4s",
            "https://115.com/fixture.m4s",
        )) {
            val video = url.toHttpUrl()
            val policy = Media3RequestHeaders(video, origin.toString(), headers, false)
            val direct = policy.apply(Request.Builder().url(video)
                .header("Referer", "https://115.com/")
                .header("Origin", "https://115.com")
                .header("Cookie", "UID=fixture")
                .header("Authorization", "Bearer fixture").build())
            assertEquals("115 Fixture", direct.header("User-Agent"))
            assertNull(direct.header("Referer"))
            assertNull(direct.header("Origin"))
            assertNull(direct.header("Cookie"))
            assertNull(direct.header("Authorization"))
        }

        val video = "https://cdnfhnfile.115cdn.net/fixture.m4s".toHttpUrl()
        val policy = Media3RequestHeaders(video, origin.toString(), headers, false)
        for (foreign in listOf(
            "https://not-115.invalid/fixture.m4s",
            "https://115cdn.net.foreign.invalid/fixture.m4s",
            "https://not115.com/fixture.m4s",
        )) {
            val other = policy.apply(Request.Builder().url(foreign).build())
            assertEquals(MEDIA3_USER_AGENT, other.header("User-Agent"))
            assertNull(other.header("Referer"))
            assertNull(other.header("Origin"))
            assertNull(other.header("Cookie"))
            assertNull(other.header("Authorization"))
        }

        assertThrows(MediaResponseFailure::class.java) {
            policy.apply(Request.Builder().url("http://cdnfhnfile.115cdn.net/fixture.m4s").build())
        }

        val blankUaPolicy = Media3RequestHeaders(
            video,
            origin.toString(),
            mapOf("User-Agent" to "   ", "Referer" to "https://115.com/"),
            false,
        )
        val blankUa = blankUaPolicy.apply(Request.Builder().url(video).build())
        assertEquals(MEDIA3_USER_AGENT, blankUa.header("User-Agent"))
        assertNull(blankUa.header("Referer"))
    }

    @Test fun explicitExternalHeadersSurviveHttpsCdnRedirectWithoutCredentials() {
        val video = "https://video.invalid/fixture.m4s".toHttpUrl()
        val headers = mapOf(
            "Authorization" to "Bearer fixture",
            "Cookie" to "fixture",
            "Referer" to "https://www.bilibili.com/video/BV1xx411c7mD",
            "User-Agent" to "Fixture Chrome",
            "Origin" to "https://www.bilibili.com"
        )
        val policy = Media3RequestHeaders(video, video.toString(), headers, true)
        val requests = listOf("Authorization", "Cookie", "Proxy-Authorization")
        for (track in listOf(video.toString(), "https://audio.invalid:8443/fixture.m4s")) {
            val first = Request.Builder().url(track).header("Range", "bytes=0-").build()
            val redirect = response(302).request(first)
                .header("Location", "https://edge.akamaized.net/fixture.m4s").build()
            redirect.use {
                val followUp = first.newBuilder().url(it.header("Location")!!)
                requests.forEach { name -> followUp.header(name, "fixture") }
                val hop = policy.apply(followUp.build())
                requests.forEach { name -> assertNull(hop.header(name)) }
                for (name in listOf("Referer", "User-Agent", "Origin")) {
                    assertEquals(headers[name], hop.header(name))
                }
                assertEquals("bytes=0-", hop.header("Range"))
            }
        }
        assertThrows(MediaResponseFailure::class.java) {
            policy.apply(Request.Builder().url("http://edge.akamaized.net/fixture.m4s").build())
        }
    }

    @Test fun authenticatedSourceNeverPromotesCredentialsToCdn() {
        val policy = Media3RequestHeaders(origin, origin.toString(), mapOf(
            "Authorization" to "Bearer fixture", "Cookie" to "fixture",
            "Referer" to "https://www.bilibili.com/"
        ), false)
        val local = policy.apply(request)
        assertEquals("Bearer fixture", local.header("Authorization"))
        assertNull(local.header("Cookie"))
        val redirect = policy.apply(local.newBuilder().url("https://video.bilivideo.com/").build())
        assertNull(redirect.header("Authorization"))
        assertNull(redirect.header("Cookie"))
        assertEquals("https://www.bilibili.com/", redirect.header("Referer"))
    }

    @Test fun rejectsInjectedAmbiguousAndCredentialBearingHeaderValues() {
        val policy = Media3RequestHeaders(origin, null, mapOf(
            "Referer" to "https://player.invalid/\r\nCookie: fixture",
            "User-Agent" to "Fixture\nInjected",
            "Origin" to "https://player.invalid/\r",
        ), true)
        val cleaned = policy.apply(request)
        assertEquals(MEDIA3_USER_AGENT, cleaned.header("User-Agent"))
        assertNull(cleaned.header("Referer"))
        assertNull(cleaned.header("Origin"))

        for (bad in listOf("https://name:fixture@player.invalid/",
            "https://player.invalid/?session=fixture", "https://player.invalid/#fixture")) {
            val rejected = Media3RequestHeaders(origin, null, mapOf(
                "Referer" to bad, "User-Agent" to "One", "user-agent" to "Two",
                "Origin" to "https://player.invalid/path"
            ), true).apply(request)
            assertNull(rejected.header("Referer"))
            assertNull(rejected.header("Origin"))
            assertEquals(MEDIA3_USER_AGENT, rejected.header("User-Agent"))
        }
    }

    private fun response(code: Int, type: String = "application/octet-stream", body: String = "media") =
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).message("fixture")
            .code(code).header("Content-Type", type).header("Content-Disposition", "attachment")
            .body(body.toResponseBody())

    @Test fun requireMatchingPartialResponseBeyondFourGiB() {
        val seek = request.newBuilder().header("Range", "bytes=5000000000-").build()
        for (bad in listOf(response(200), response(206),
            response(206).header("Content-Range", "bytes 100-200/6000000000"))) {
            val failure = assertThrows(MediaResponseFailure::class.java) {
                Media3DataSource.validateResponse(seek, bad.build())
            }
            assertEquals("RANGE", failure.category)
        }
        val valid = response(206).header("Content-Range", "bytes 5000000000-5999999999/6000000000")
        Media3DataSource.validateResponse(seek, valid.build())
        Media3DataSource.validateResponse(seek, response(403).build())
    }

    @Test fun rejectPortalDocumentsButKeepAttachmentBytes() {
        for (bad in listOf(response(200, "application/json"), response(200, "text/html"),
            response(200, body = "  <!doctype html>"), response(200, body = "{\"error\":1}"))) {
            assertThrows(MediaResponseFailure::class.java) {
                Media3DataSource.validateResponse(request, bad.build())
            }
        }
        val media = response(200).build()
        Media3DataSource.validateResponse(request, media)
        assertEquals("media", media.body!!.string())
    }

    @Test fun acceptsDashXmlAndHlsPlaylistsWithoutConsumingTheirBodies() {
        val mpd = "<?xml version=\"1.0\"?><MPD xmlns=\"urn:mpeg:dash:schema:mpd:2011\"/>"
        val hls = "#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4,\nsegment.ts\n#EXT-X-ENDLIST"
        for ((type, body) in listOf(
            "application/dash+xml" to mpd, "application/xml" to mpd, "text/xml" to mpd,
            "Application/Vnd.Apple.Mpegurl; charset=utf-8" to hls, "application/x-mpegurl" to hls
        )) {
            val manifest = response(200, type, body).build()
            Media3DataSource.validateResponse(request, manifest)
            assertEquals(body, manifest.body!!.string())
        }
    }

    @Test fun rejectsHtmlEvenWhenDisguisedAsAManifest() {
        for ((type, body) in listOf(
            "application/xhtml+xml" to "<h1>Login</h1>",
            "application/dash+xml" to "\uFEFF <!-- login --> <!DOCTYPE\nhtml><html/>",
            "text/xml" to "<?xml version=\"1.0\"?> <x:html xmlns:x=\"http://www.w3.org/1999/xhtml\"/>",
            "application/x-mpegurl" to "<HTML><body>Login</body></HTML>"
        )) {
            val error = assertThrows(MediaResponseFailure::class.java) {
                Media3DataSource.validateResponse(request, response(200, type, body).build())
            }
            assertEquals("NOT_MEDIA", error.category)
        }
    }

    @Test fun retryOnlyTransientFailuresWithBoundedBackoff() {
        assertEquals(listOf(500L, 1500L, 3500L, C.TIME_UNSET),
            (1..4).map { Media3DataSource.retryDelay(IOException(SocketTimeoutException()), it) })
        for (error in listOf(SSLException("fixture"), MediaResponseFailure("RANGE"), IOException())) {
            assertEquals(C.TIME_UNSET, Media3DataSource.retryDelay(error, 1))
        }
    }
}
