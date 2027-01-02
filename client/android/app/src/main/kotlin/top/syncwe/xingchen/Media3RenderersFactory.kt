package top.syncwe.xingchen

import android.content.Context
import android.os.Handler
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer
import androidx.media3.decoder.ffmpeg.FfmpegLibrary
import androidx.media3.exoplayer.DefaultRenderersFactory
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
            override fun getDecoderInfos(
                selector: MediaCodecSelector, format: Format, requiresSecureDecoder: Boolean
            ): List<MediaCodecInfo> {
                // Keep Media3's display checks and profile-aware base-layer selection.
                val candidates = super.getDecoderInfos(selector, format, requiresSecureDecoder)
                return prioritizeVideoDecoders(candidates, { it.hardwareAccelerated }) {
                    it.isFormatSupported(context, format)
                }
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
