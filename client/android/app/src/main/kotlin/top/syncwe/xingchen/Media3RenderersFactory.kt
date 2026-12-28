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
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector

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

    fun fallbackToPlatform(index: Int, mime: String?) =
        index >= 0 && index == extensionIndex && flac.fallback(mime)

    init {
        // Global extension discovery also loads experimental video renderers.
        setExtensionRendererMode(EXTENSION_RENDERER_MODE_OFF)
        setEnableDecoderFallback(true)
        setMediaCodecSelector { mime, secure, tunneling ->
            val codecs = MediaCodecSelector.DEFAULT.getDecoderInfos(mime, secure, tunneling)
            if (MimeTypes.isVideo(mime)) codecs.filter { it.hardwareAccelerated } else codecs
        }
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
