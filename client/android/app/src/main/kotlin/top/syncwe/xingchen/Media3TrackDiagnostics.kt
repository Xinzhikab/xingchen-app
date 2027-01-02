package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi

@UnstableApi
internal object Media3TrackDiagnostics {
    private val videoMimeTypes = setOf(
        MimeTypes.VIDEO_H264, MimeTypes.VIDEO_H265, MimeTypes.VIDEO_DOLBY_VISION,
        MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_VP8, MimeTypes.VIDEO_VC1,
        MimeTypes.VIDEO_MPEG2, MimeTypes.VIDEO_MPEG, MimeTypes.VIDEO_MP4V, MimeTypes.VIDEO_H263,
        MimeTypes.VIDEO_MJPEG, MimeTypes.VIDEO_APV, MimeTypes.VIDEO_MV_HEVC, MimeTypes.VIDEO_UNKNOWN
    )
    private val audioMimeTypes = setOf(
        MimeTypes.AUDIO_AAC, MimeTypes.AUDIO_FLAC, MimeTypes.AUDIO_OPUS, MimeTypes.AUDIO_VORBIS,
        MimeTypes.AUDIO_MPEG, MimeTypes.AUDIO_AC3, MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_E_AC3_JOC,
        MimeTypes.AUDIO_AC4, MimeTypes.AUDIO_TRUEHD, MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_DTS_HD,
        MimeTypes.AUDIO_RAW, MimeTypes.AUDIO_ALAC, MimeTypes.AUDIO_UNKNOWN
    )
    // Only known codec identifiers and their bounded RFC 6381 profile syntax.
    private val codecPattern = Regex(
        """(?:avc[1-4]\.[0-9a-f]{6}|(?:hev1|hvc1|hev2|hvc2)\.[abc]?[0-9]{1,2}\.[0-9a-f]{1,8}\.[lh][0-9]{1,3}(?:\.[0-9a-f]{2}){0,6}|(?:dvav|dva1|dvhe|dvh1|dav1|dvc1)\.[0-9]{2}\.[0-9]{2}|(?:av01|vp08|vp09)(?:\.[0-9]{1,3}[mh]?){0,9}|mp4a\.[0-9a-f]{2}(?:\.[0-9]{1,3})?|vc-1|wvc1|mp2v|mp2a|flac|opus|vorbis|ac-3|ec-3|ac-4|alac|mlpa|dtsc|dtsh|dtsl|dtse)""",
        RegexOption.IGNORE_CASE
    )

    fun safeCodec(value: String?): String? =
        value?.takeIf { it.length <= 64 && codecPattern.matches(it) }

    /** Returns the Dolby Vision profile from RFC 6381 or a bounded dvcC/dvvC box. */
    fun dolbyVisionProfile(format: Format): Int? {
        val codec = format.codecs?.split(',')?.asSequence()?.map(String::trim)
            ?.mapNotNull { codecDolbyVisionProfile(it) }?.firstOrNull()
        return codec ?: format.initializationData.asSequence()
            .mapNotNull(::configDolbyVisionProfile).firstOrNull()
    }

    private fun codecDolbyVisionProfile(codec: String): Int? {
        val match = Regex("""^(?:dv(?:he|h1|av|a1|c1)|dav1)\.(\d{2})(?:\.|$)""",
            RegexOption.IGNORE_CASE).find(codec) ?: return null
        return match.groupValues[1].toIntOrNull()?.takeIf { it in setOf(5, 7, 8) }
    }

    private fun configDolbyVisionProfile(data: ByteArray): Int? {
        if (data.size < 3 || data.size > 16 * 1024) return null
        var type = -1
        for (i in 0..data.size - 4) {
            val a = data[i].toInt() and 0xff
            val b = data[i + 1].toInt() and 0xff
            val c = data[i + 2].toInt() and 0xff
            val d = data[i + 3].toInt() and 0xff
            if (a == 'd'.code && b == 'v'.code && (c == 'c'.code || c == 'v'.code) && d == 'C'.code) {
                type = i + 4
                break
            }
        }
        if (type < 0) return null
        val candidates = data.copyOfRange(type, data.size).take(8).map { it.toInt() and 0xff }
        // Dolby Vision configuration records have dv_profile in the first two
        // bytes after the box type. Accept both common packed and byte-aligned
        // encodings, but only report the profiles supported by the bridge.
        return candidates.asSequence()
            .flatMap { value -> sequenceOf(value and 0x7f, (value ushr 1) and 0x7f) }
            .firstOrNull { it in setOf(5, 7, 8) }
    }

    fun category(kind: String, support: Int?): String = when (support) {
        C.FORMAT_EXCEEDS_CAPABILITIES -> "${kind}_CAPABILITIES"
        C.FORMAT_UNSUPPORTED_DRM -> "DRM"
        C.FORMAT_UNSUPPORTED_TYPE, C.FORMAT_UNSUPPORTED_SUBTYPE -> "${kind}_UNSUPPORTED"
        else -> kind
    }

    fun errorCategory(code: Int, kind: String?, support: Int?): String? = when (code) {
        PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES ->
            kind?.let { category(it, C.FORMAT_EXCEEDS_CAPABILITIES) }
        PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED ->
            kind?.let { category(it, support) }
        PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
        PlaybackException.ERROR_CODE_DECODING_FAILED -> when (support) {
            C.FORMAT_EXCEEDS_CAPABILITIES,
            C.FORMAT_UNSUPPORTED_SUBTYPE,
            C.FORMAT_UNSUPPORTED_TYPE -> kind?.let { category(it, support) }
            C.FORMAT_UNSUPPORTED_DRM -> "DRM"
            else -> null
        }
        else -> null
    }

    fun format(format: Format, video: Boolean): Map<String, Any?> {
        val mime = format.sampleMimeType
        val fields = mapOf(
            "mimeType" to mime?.takeIf { it in if (video) videoMimeTypes else audioMimeTypes },
            "codecs" to safeCodec(format.codecs)
        )
        if (!video) return fields + mapOf(
            "channels" to format.channelCount,
            "sampleRate" to format.sampleRate
        )
        val color = format.colorInfo
        val dvProfile = dolbyVisionProfile(format)
        val videoFields = fields + mapOf(
            "trackWidth" to format.width,
            "trackHeight" to format.height,
            "frameRate" to format.frameRate.toDouble().takeIf { it.isFinite() && it > 0 && it <= 1000 },
            "colorInfo" to when {
                mime == MimeTypes.VIDEO_DOLBY_VISION -> "DolbyVision"
                color?.colorTransfer == C.COLOR_TRANSFER_ST2084 ->
                    if (color.hdrStaticInfo != null) "HDR10" else "PQ"
                color?.colorTransfer == C.COLOR_TRANSFER_HLG -> "HLG"
                color?.colorTransfer == C.COLOR_TRANSFER_SDR -> "SDR"
                else -> null
            }
        )
        return if (dvProfile == null) videoFields else videoFields + ("dvProfile" to dvProfile)
    }
}
