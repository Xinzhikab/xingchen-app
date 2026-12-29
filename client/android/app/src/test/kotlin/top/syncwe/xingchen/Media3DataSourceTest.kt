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

    @Test fun retryOnlyTransientFailuresWithBoundedBackoff() {
        assertEquals(listOf(500L, 1500L, 3500L, C.TIME_UNSET),
            (1..4).map { Media3DataSource.retryDelay(IOException(SocketTimeoutException()), it) })
        for (error in listOf(SSLException("fixture"), MediaResponseFailure("RANGE"), IOException())) {
            assertEquals(C.TIME_UNSET, Media3DataSource.retryDelay(error, 1))
        }
    }
}
