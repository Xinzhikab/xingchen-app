package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@UnstableApi
class Media3TrackDiagnosticsTest {
    @Test fun dolbyVisionProfilesComeFromCodecAndConfigurationBoxes() {
        assertEquals(5, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dvhe.05.06").build()))
        assertEquals(7, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dvh1.07.06").build()))
        assertEquals(8, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dav1.08.06").build()))
        assertEquals(5, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dvc1.05.06").build()))
        assertEquals(7, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dvc1.07.06").build()))
        assertEquals(8, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dvc1.08.06").build()))
        assertNull(Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_VP9).setCodecs("vp09.00.10.08").build()))
        assertNull(Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_H265).setCodecs("hev1.02.10").build()))
        val box = byteArrayOf(0, 0, 0, 8, 'd'.code.toByte(), 'v'.code.toByte(), 'c'.code.toByte(),
            'C'.code.toByte(), 1, 7, 0, 0)
        assertEquals(7, Media3TrackDiagnostics.dolbyVisionProfile(
            Format.Builder().setInitializationData(listOf(box)).build()))
    }

    @Test fun formatAddsDvProfileOnlyWhenKnown() {
        val known = Media3TrackDiagnostics.format(
            Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION).setCodecs("dvhe.08.06").build(), true)
        assertEquals(8, known["dvProfile"])
        val unknown = Media3TrackDiagnostics.format(Format.Builder().setSampleMimeType(MimeTypes.VIDEO_H265).build(), true)
        assertEquals(false, unknown.containsKey("dvProfile"))
    }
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
