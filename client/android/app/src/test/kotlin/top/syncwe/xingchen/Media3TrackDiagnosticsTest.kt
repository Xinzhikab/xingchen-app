package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@UnstableApi
class Media3TrackDiagnosticsTest {
    @Test fun decoderFailuresUseRendererFormatSupportForVideoAndAudio() {
        for (code in listOf(PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FAILED)) {
            for (kind in listOf("VIDEO", "AUDIO")) {
                for ((support, suffix) in listOf(
                    C.FORMAT_EXCEEDS_CAPABILITIES to "CAPABILITIES",
                    C.FORMAT_UNSUPPORTED_SUBTYPE to "UNSUPPORTED",
                    C.FORMAT_UNSUPPORTED_TYPE to "UNSUPPORTED"
                )) {
                    assertEquals("${kind}_$suffix",
                        Media3TrackDiagnostics.errorCategory(code, kind, support))
                }
                assertEquals("DRM", Media3TrackDiagnostics.errorCategory(code, kind, C.FORMAT_UNSUPPORTED_DRM))
                assertNull(Media3TrackDiagnostics.errorCategory(code, kind, C.FORMAT_HANDLED))
                assertNull(Media3TrackDiagnostics.errorCategory(code, kind, null))
            }
            assertNull(Media3TrackDiagnostics.errorCategory(code, null, C.FORMAT_EXCEEDS_CAPABILITIES))
            assertEquals("DRM", Media3TrackDiagnostics.errorCategory(code, null, C.FORMAT_UNSUPPORTED_DRM))
        }
    }

    @Test fun explicitFormatErrorsKeepExistingCategoriesAndOtherErrorsStayGeneric() {
        assertEquals("VIDEO_CAPABILITIES", Media3TrackDiagnostics.errorCategory(
            PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES, "VIDEO", null))
        assertEquals("AUDIO_UNSUPPORTED", Media3TrackDiagnostics.errorCategory(
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, "AUDIO", C.FORMAT_UNSUPPORTED_SUBTYPE))
        assertEquals("VIDEO", Media3TrackDiagnostics.errorCategory(
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, "VIDEO", null))
        for (code in listOf(PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED)) {
            assertNull(Media3TrackDiagnostics.errorCategory(code, "VIDEO", C.FORMAT_EXCEEDS_CAPABILITIES))
        }
    }
}
