package top.syncwe.xingchen

import android.content.Context
import android.graphics.Matrix
import android.view.TextureView
import android.view.View
import android.widget.FrameLayout
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.platform.PlatformView

@UnstableApi
internal class Media3PlatformView(
    context: Context,
    val id: Int,
    val key: PlaybackKey,
    private val onDispose: (Media3PlatformView) -> Unit
) : PlatformView {
    val texture = TextureView(context)
    val subtitles = SubtitleView(context)
    private val root = FrameLayout(context).apply {
        isClickable = false
        descendantFocusability = FrameLayout.FOCUS_BLOCK_DESCENDANTS
        addView(texture)
        addView(subtitles)
    }
    private var disposed = false
    private var size = VideoSize.UNKNOWN
    private var fit = "contain"

    init {
        texture.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> transform() }
    }

    fun resize(video: VideoSize, mode: String) {
        size = video
        fit = mode
        transform()
    }

    private fun transform() {
        val w = texture.width.toFloat()
        val h = texture.height.toFloat()
        if (disposed || w <= 0 || h <= 0 || size.width <= 0 || size.height <= 0) return
        val scale = size.width * size.pixelWidthHeightRatio / size.height * h / w
        val matrix = Matrix()
        if (fit != "fill" && scale > 0) {
            if ((scale > 1) == (fit == "cover")) matrix.setScale(scale, 1f, w / 2, h / 2)
            else matrix.setScale(1f, 1 / scale, w / 2, h / 2)
        }
        texture.setTransform(matrix)
    }

    override fun getView(): View = root

    override fun dispose() {
        if (disposed) return
        disposed = true
        onDispose(this)
    }
}
