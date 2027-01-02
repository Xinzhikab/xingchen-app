package top.syncwe.xingchen

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer
import androidx.media3.decoder.ffmpeg.FfmpegLibrary
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ForwardingRenderer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import java.util.concurrent.ConcurrentHashMap

// The input order is Media3's: exact MIME before compatible base layers, with
// device-specific workarounds already applied. Keep that order within each tier.
internal fun <T> prioritizeVideoDecoders(
    candidates: List<T>,
    hardware: (T) -> Boolean,
    supportsFormat: (T) -> Boolean = { true }
): List<T> {
    if (candidates.size < 2) return candidates
    val tiers = List(4) { mutableListOf<T>() }
    for (candidate in candidates) {
        val tier = (if (supportsFormat(candidate)) 0 else 2) + (if (hardware(candidate)) 0 else 1)
        tiers[tier].add(candidate)
    }
    return tiers.flatten()
}

@UnstableApi
internal class Media3CodecSelector(
    private val platform: MediaCodecSelector = MediaCodecSelector.DEFAULT
) : MediaCodecSelector {
    private val decoderModes = ConcurrentHashMap<String, String>()

    override fun getDecoderInfos(mimeType: String, requiresSecureDecoder: Boolean, requiresTunnelingDecoder: Boolean):
        List<MediaCodecInfo> {
        val codecs = platform.getDecoderInfos(mimeType, requiresSecureDecoder, requiresTunnelingDecoder)
        for (codec in codecs) {
            decoderModes[codec.name] = when {
                codec.hardwareAccelerated -> "hardware"
                codec.softwareOnly -> "software"
                else -> "unknown"
            }
        }
        return if (MimeTypes.isVideo(mimeType)) prioritizeVideoDecoders(codecs, { it.hardwareAccelerated })
        else codecs
    }

    fun decoderMode(name: String): String = decoderModes[name] ?: "unknown"
}

@UnstableApi
internal class FlacRoute {
    @Volatile private var disabled = false

    fun prefer(mime: String?, supported: () -> Boolean): Boolean =
        !disabled && mime == MimeTypes.AUDIO_FLAC && runCatching(supported).getOrDefault(false)

    fun fallback(mime: String?): Boolean {
        if (disabled || mime != MimeTypes.AUDIO_FLAC) return false
        disabled = true
        return true
    }
}

internal fun codecOperatingRate(baseFps: Float, speed: Float, hardware: Boolean): Float {
    if (!hardware || !baseFps.isFinite() || baseFps <= 0f || !speed.isFinite() || speed <= 0f) {
        return -1f
    }
    return (baseFps * speed * 1.05f).coerceIn(1f, 240f)
}

internal fun shouldSkipHighFpsFrame(sourceFps: Float, speed: Float, displayHz: Float, earlyUs: Long): Boolean =
    sourceFps.isFinite() && speed.isFinite() && displayHz.isFinite() &&
        sourceFps > 0f && speed > 0f && displayHz > 0f &&
        sourceFps * speed > displayHz * 1.08f && earlyUs > 8_000L

internal fun isSameHdrColor(old: Format, new: Format): Boolean {
    val a = old.colorInfo
    val b = new.colorInfo
    return a != null && b != null &&
        a.colorSpace == b.colorSpace && a.colorTransfer == b.colorTransfer &&
        a.colorTransfer in setOf(C.COLOR_TRANSFER_ST2084, C.COLOR_TRANSFER_HLG)
}

internal fun dolbyVisionBaseLayerFormat(format: Format): Format? {
    val profile = Media3TrackDiagnostics.dolbyVisionProfile(format) ?: return null
    if (profile !in setOf(7, 8)) return null
    val init = format.initializationData.filterNot { data ->
        data.size >= 4 && (0..data.size - 4).any { i ->
            data[i].toInt().and(0xff) == 'd'.code &&
                data[i + 1].toInt().and(0xff) == 'v'.code &&
                data[i + 2].toInt().and(0xff) in setOf('c'.code, 'v'.code) &&
                data[i + 3].toInt().and(0xff) == 'C'.code
        }
    }
    val transfer = format.colorInfo?.colorTransfer ?: if (profile == 8) C.COLOR_TRANSFER_HLG else C.COLOR_TRANSFER_ST2084
    val color = (format.colorInfo ?: androidx.media3.common.ColorInfo.Builder().build())
        .buildUpon().setColorSpace(C.COLOR_SPACE_BT2020).setColorTransfer(transfer).build()
    val strippedCodecs = format.codecs
        ?.split(',')
        ?.map(String::trim)
        ?.filter { token ->
            token.isNotEmpty() &&
                !Regex("^(?:dvhe|dvh1|dvav|dva1|dav1|dvc1)\\.", RegexOption.IGNORE_CASE)
                    .containsMatchIn(token)
        }
        ?.joinToString(", ")
    return format.buildUpon()
        .setSampleMimeType(MimeTypes.VIDEO_H265)
        .setCodecs(strippedCodecs)
        .setInitializationData(init)
        .setColorInfo(color)
        .build()
}

@UnstableApi
internal class Media3RenderersFactory(context: Context) : DefaultRenderersFactory(context) {
    private val flac = FlacRoute()
    private var extensionIndex = -1
    private val codecSelector = Media3CodecSelector()

    fun decoderMode(name: String): String = codecSelector.decoderMode(name)

    fun fallbackToPlatform(index: Int, mime: String?) =
        index >= 0 && index == extensionIndex && flac.fallback(mime)

    init {
        // Global extension discovery also loads experimental video renderers.
        setExtensionRendererMode(EXTENSION_RENDERER_MODE_OFF)
        setEnableDecoderFallback(true)
        setMediaCodecSelector(codecSelector)
        if (Build.VERSION.SDK_INT >= 30) forceEnableMediaCodecAsynchronousQueueing()
    }

    override fun buildVideoRenderers(
        context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector,
        enableDecoderFallback: Boolean, eventHandler: Handler, eventListener: VideoRendererEventListener,
        allowedVideoJoiningTimeMs: Long, out: ArrayList<Renderer>
    ) {
        val builder = MediaCodecVideoRenderer.Builder(context)
            .setCodecAdapterFactory(getCodecAdapterFactory())
            .setMediaCodecSelector(mediaCodecSelector)
            .setEnableDecoderFallback(enableDecoderFallback)
            .setAllowedJoiningTimeMs(allowedVideoJoiningTimeMs)
            .setEventHandler(eventHandler)
            .setEventListener(eventListener)
            .setMaxDroppedFramesToNotify(MAX_DROPPED_VIDEO_FRAME_COUNT_TO_NOTIFY)
        out.add(object : MediaCodecVideoRenderer(builder) {
            private var lastKeyframeDropMs = Long.MIN_VALUE

            override fun getDecoderInfos(
                selector: MediaCodecSelector, format: Format, requiresSecureDecoder: Boolean
            ): List<MediaCodecInfo> {
                // Keep Media3's display checks and profile-aware base-layer selection.
                val candidates = super.getDecoderInfos(selector, format, requiresSecureDecoder).toMutableList()
                val base = dolbyVisionBaseLayerFormat(format)
                if (base != null && candidates.none {
                        it.mimeType == MimeTypes.VIDEO_DOLBY_VISION && it.hardwareAccelerated
                    }) {
                    candidates += runCatching {
                        selector.getDecoderInfos(MimeTypes.VIDEO_H265, requiresSecureDecoder, false)
                    }.getOrDefault(emptyList())
                }
                return prioritizeVideoDecoders(candidates, { it.hardwareAccelerated }) {
                    it.isFormatSupported(context, if (base != null && it.mimeType == MimeTypes.VIDEO_H265) base else format)
                }
            }

            override fun getMediaCodecConfiguration(
                codecInfo: MediaCodecInfo, format: Format, crypto: android.media.MediaCrypto?, operatingRate: Float
            ): androidx.media3.exoplayer.mediacodec.MediaCodecAdapter.Configuration {
                val normalized = if (codecInfo.mimeType == MimeTypes.VIDEO_H265) dolbyVisionBaseLayerFormat(format) ?: format else format
                return super.getMediaCodecConfiguration(codecInfo, normalized, crypto, operatingRate)
            }

            override fun getCodecOperatingRateV23(
                operatingRate: Float, format: Format, streamFormats: Array<Format>
            ): Float {
                val fps = sequenceOf(format, *streamFormats).mapNotNull { it.frameRate.takeIf { rate -> rate > 0f } }.maxOrNull()
                    ?: return -1f
                return codecOperatingRate(fps, getPlaybackSpeed(), getCodecInfo()?.hardwareAccelerated == true)
            }

            override fun shouldDropBuffersToKeyframe(earlyUs: Long, elapsedRealtimeUs: Long, isLastBuffer: Boolean): Boolean {
                if (super.shouldDropBuffersToKeyframe(earlyUs, elapsedRealtimeUs, isLastBuffer)) return true
                if (getPlaybackSpeed() <= 1.0f || earlyUs > -120_000L) return false
                val now = SystemClock.elapsedRealtime()
                if (now - lastKeyframeDropMs < 1_200L) return false
                lastKeyframeDropMs = now
                return true
            }

            override fun shouldDropOutputBuffer(presentationTimeUs: Long, earlyUs: Long, isLastBuffer: Boolean): Boolean {
                if (super.shouldDropOutputBuffer(presentationTimeUs, earlyUs, isLastBuffer)) return true
                val format = getCodecInputFormat() ?: return false
                val displayHz = context.display?.refreshRate ?: 60f
                return shouldSkipHighFpsFrame(format.frameRate, getPlaybackSpeed(), displayHz, earlyUs)
            }

            override fun canReuseCodec(
                codecInfo: MediaCodecInfo, oldFormat: Format, newFormat: Format
            ): DecoderReuseEvaluation {
                val result = super.canReuseCodec(codecInfo, oldFormat, newFormat)
                if (result.result == DecoderReuseEvaluation.REUSE_RESULT_NO &&
                    oldFormat.sampleMimeType == newFormat.sampleMimeType &&
                    oldFormat.width == newFormat.width && oldFormat.height == newFormat.height &&
                    isSameHdrColor(oldFormat, newFormat)
                ) {
                    return DecoderReuseEvaluation(codecInfo.name, oldFormat, newFormat,
                        DecoderReuseEvaluation.REUSE_RESULT_YES_WITH_RECONFIGURATION,
                        result.discardReasons and DecoderReuseEvaluation.DISCARD_REASON_VIDEO_COLOR_INFO_CHANGED.inv())
                }
                return result
            }
        })
    }

    override fun buildAudioRenderers(
        context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector,
        enableDecoderFallback: Boolean, audioSink: AudioSink, eventHandler: Handler,
        eventListener: AudioRendererEventListener, out: ArrayList<Renderer>
    ) {
        val systemIndex = out.size
        super.buildAudioRenderers(
            context, EXTENSION_RENDERER_MODE_OFF, mediaCodecSelector, enableDecoderFallback,
            audioSink, eventHandler, eventListener, out
        )
        val ffmpeg = try {
            if (!FfmpegLibrary.isAvailable()) return
            FfmpegAudioRenderer(eventHandler, eventListener, audioSink)
        } catch (_: Throwable) {
            return // Optional extension. The platform renderer is already installed.
        }
        val platform = out[systemIndex].capabilities
        // Only claim FLAC ahead of MediaCodec. Keep the extension as a fallback
        // for other codecs the platform cannot handle, as in the original order.
        val routing = object : RendererCapabilities by ffmpeg.capabilities {
            override fun supportsFormat(format: Format): Int {
                val unsupported = RendererCapabilities.create(C.FORMAT_UNSUPPORTED_TYPE)
                if (format.sampleMimeType == MimeTypes.AUDIO_FLAC) {
                    if (!flac.prefer(format.sampleMimeType) {
                        FfmpegLibrary.supportsFormat(MimeTypes.AUDIO_FLAC)
                    }) return unsupported
                } else if (RendererCapabilities.getFormatSupport(platform.supportsFormat(format)) == C.FORMAT_HANDLED) {
                    return unsupported
                }
                return runCatching { ffmpeg.supportsFormat(format) }.getOrDefault(unsupported)
            }
        }
        extensionIndex = systemIndex
        out.add(extensionIndex, object : ForwardingRenderer(ffmpeg) {
            override fun getCapabilities() = routing
        })
    }
}
