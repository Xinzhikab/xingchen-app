package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

@UnstableApi
class Media3RenderersFactoryTest {
    @Test fun operatingRateUsesSpeedHeadroomAndHardwareCap() {
        assertEquals(126f, codecOperatingRate(120f, 1f, true), 0.01f)
        assertEquals(240f, codecOperatingRate(240f, 2f, true), 0.01f)
        assertEquals(-1f, codecOperatingRate(120f, 2f, false), 0.01f)
    }

    @Test fun highFpsFrameSkippingNeedsDisplayPressure() {
        assertEquals(true, shouldSkipHighFpsFrame(120f, 2f, 60f, 9_000L))
        assertEquals(false, shouldSkipHighFpsFrame(60f, 1f, 60f, 9_000L))
        assertEquals(false, shouldSkipHighFpsFrame(120f, 2f, 60f, 1_000L))
    }

    @Test fun profileFiveIsNeverConvertedToHevcButSevenAndEightAre() {
        val p5 = Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION)
            .setCodecs("dvhe.05.06").build()
        assertEquals(null, dolbyVisionBaseLayerFormat(p5))
        val p7 = Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION)
            .setCodecs("dvhe.07.06").build()
        assertEquals(MimeTypes.VIDEO_H265, dolbyVisionBaseLayerFormat(p7)?.sampleMimeType)
    }

    @Test fun dvc1ProfilesSevenAndEightStripDolbyCodecButFiveStaysUntouched() {
        for (profile in listOf("07", "08")) {
            val converted = dolbyVisionBaseLayerFormat(
                Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION)
                    .setCodecs("dvc1.$profile.06").build()
            )
            assertEquals(MimeTypes.VIDEO_H265, converted?.sampleMimeType)
            assertEquals("", converted?.codecs)
        }
        val p5 = Format.Builder().setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION)
            .setCodecs("dvc1.05.06").build()
        assertEquals(null, dolbyVisionBaseLayerFormat(p5))
    }
    private data class Decoder(val name: String, val hardware: Boolean, val supports: Boolean = true)

    private fun ordered(vararg codecs: Decoder) =
        prioritizeVideoDecoders(codecs.toList(), Decoder::hardware, Decoder::supports).map(Decoder::name)

    @Test fun hardwareFirstAndMedia3OrderWithinEachTier() {
        assertEquals(listOf("qti-first", "qti-second", "c2.android"), ordered(
            Decoder("c2.android", false), Decoder("qti-first", true), Decoder("qti-second", true)
        ))
    }

    @Test fun softwareOnlyFormatsKeepEveryCandidate() {
        assertEquals(listOf("c2.android", "omx.google"), ordered(
            Decoder("c2.android", false), Decoder("omx.google", false)
        ))
    }

    @Test fun supportedSoftwarePrecedesHardwareThatCannotDecodeTheProfile() {
        assertEquals(listOf("c2.android", "qti"), ordered(
            Decoder("qti", true, supports = false), Decoder("c2.android", false)
        ))
    }

    @Test fun dolbyVisionKeepsExactHardwareThenCompatibleHardwareThenSoftware() {
        val exact = Decoder("dv-hardware", true)
        val software = Decoder("dv-software", false)
        val base = Decoder("hevc-hardware", true)
        val baseSoftware = Decoder("hevc-software", false)
        // Media3 supplies exact candidates before the profile-compatible base layer.
        assertEquals(listOf(exact.name, base.name, software.name, baseSoftware.name),
            ordered(software, exact, baseSoftware, base))
        assertEquals(listOf(base.name, software.name), ordered(software, base))
        // On a non-DV display Media3 may supply only base-layer candidates.
        assertEquals(listOf(base.name, baseSoftware.name), ordered(baseSoftware, base))
    }

    @Test fun unknownMimeWithNoSystemCandidatesStaysEmpty() {
        assertEquals(emptyList<String>(), ordered())
    }

    private fun codec(name: String, mime: String, hardware: Boolean) =
        MediaCodecInfo.newInstance(name, mime, mime, null, hardware, !hardware, hardware, false, false)

    @Test fun selectorKeepsAudioOrderAndForwardsPlatformQueryFlags() {
        val audio = listOf(
            codec("audio-software", MimeTypes.AUDIO_FLAC, false),
            codec("audio-hardware", MimeTypes.AUDIO_FLAC, true)
        )
        val selector = Media3CodecSelector(MediaCodecSelector { mime, secure, tunneling ->
            assertEquals(MimeTypes.AUDIO_FLAC, mime)
            assertEquals(true, secure)
            assertEquals(true, tunneling)
            audio
        })
        assertSame(audio, selector.getDecoderInfos(MimeTypes.AUDIO_FLAC, true, true))
        assertEquals("software", selector.decoderMode("audio-software"))
        assertEquals("hardware", selector.decoderMode("audio-hardware"))
        assertEquals("unknown", selector.decoderMode("not-in-platform-list"))
    }

    @Test fun selectorLetsMedia3QueryExactMimeAndCompatibleBaseLayer() {
        // MV-HEVC exercises Media3's full alternative query on the JVM without
        // the Android Pair needed by the Dolby Vision profile parser.
        val exact = MimeTypes.VIDEO_MV_HEVC
        val hevc = MimeTypes.VIDEO_H265
        val queries = mutableListOf<String>()
        val selector = Media3CodecSelector(MediaCodecSelector { mime, _, _ ->
            queries.add(mime)
            when (mime) {
                exact -> listOf(codec("mv-hevc-software", exact, false))
                hevc -> listOf(codec("hevc-software", hevc, false), codec("hevc-hardware", hevc, true))
                else -> emptyList()
            }
        })
        val format = Format.Builder().setSampleMimeType(exact).build()
        val candidates = MediaCodecUtil.getDecoderInfosSoftMatch(selector, format, false, false)
        assertEquals(listOf(exact, hevc), queries)
        assertEquals(listOf("mv-hevc-software", "hevc-hardware", "hevc-software"), candidates.map { it.name })
        assertEquals(listOf("hevc-hardware", "mv-hevc-software", "hevc-software"),
            prioritizeVideoDecoders(candidates, { it.hardwareAccelerated }).map { it.name })
        assertEquals(emptyList<MediaCodecInfo>(), selector.getDecoderInfos(MimeTypes.VIDEO_UNKNOWN, false, false))
    }

    @Test fun flacStillPrefersFfmpegAndFallsBackToPlatformOnce() {
        val route = FlacRoute()
        assertEquals(false, route.prefer(MimeTypes.AUDIO_AAC) { true })
        assertEquals(false, route.prefer(MimeTypes.AUDIO_FLAC) { false })
        assertEquals(true, route.prefer(MimeTypes.AUDIO_FLAC) { true })
        assertEquals(true, route.fallback(MimeTypes.AUDIO_FLAC))
        assertEquals(false, route.prefer(MimeTypes.AUDIO_FLAC) { true })
        assertEquals(false, route.fallback(MimeTypes.AUDIO_FLAC))
    }

    @Test fun trackDiagnosticsWhitelistCodecIdentifiersAndDistinguishSupport() {
        assertEquals("dvhe.08.06", Media3TrackDiagnostics.safeCodec("dvhe.08.06"))
        assertEquals("hvc1.2.4.L153.B0", Media3TrackDiagnostics.safeCodec("hvc1.2.4.L153.B0"))
        assertEquals("mp4a.40.2", Media3TrackDiagnostics.safeCodec("mp4a.40.2"))
        assertNull(Media3TrackDiagnostics.safeCodec("avc1.640028\nprivate"))
        assertNull(Media3TrackDiagnostics.safeCodec("dvh1.08.06?private"))
        assertNull(Media3TrackDiagnostics.safeCodec("private.fixture"))
        assertEquals("VIDEO_CAPABILITIES", Media3TrackDiagnostics.category("VIDEO", C.FORMAT_EXCEEDS_CAPABILITIES))
        assertEquals("VIDEO_UNSUPPORTED", Media3TrackDiagnostics.category("VIDEO", C.FORMAT_UNSUPPORTED_SUBTYPE))
        assertEquals("DRM", Media3TrackDiagnostics.category("AUDIO", C.FORMAT_UNSUPPORTED_DRM))
    }
}
