package top.syncwe.xingchen

import android.content.Context
import android.graphics.Color
import android.os.Build
import android.view.Gravity
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.widget.FrameLayout
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.platform.PlatformView
import kotlin.math.roundToInt

@UnstableApi
internal class Media3PlatformView(
    context: Context,
    val id: Int,
    val key: PlaybackKey,
    private val onDispose: (Media3PlatformView) -> Unit
) : PlatformView {
    // Keep the video behind the window so HC can composite Flutter's HUD above it.
    val surface = SurfaceView(context).apply {
        setZOrderOnTop(false)
        setZOrderMediaOverlay(false)
        isClickable = false
        isFocusable = false
        if (Build.VERSION.SDK_INT >= 34) {
            setSurfaceLifecycle(SurfaceView.SURFACE_LIFECYCLE_FOLLOWS_ATTACHMENT)
        }
    }
    val subtitles = SubtitleView(context).apply {
        isClickable = false
        isFocusable = false
    }
    private val shutter = View(context).apply {
        setBackgroundColor(Color.BLACK)
        isClickable = false
        isFocusable = false
        visibility = View.VISIBLE
    }
    private val content = AspectRatioFrameLayout(context).apply {
        setBackgroundColor(Color.BLACK)
        addView(surface, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
    }
    private val root = FrameLayout(context).apply {
        setBackgroundColor(Color.BLACK)
        isClickable = false
        clipChildren = true
        descendantFocusability = FrameLayout.FOCUS_BLOCK_DESCENDANTS
        addView(content, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT, Gravity.CENTER))
        addView(shutter, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        addView(subtitles, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
    }
    private var disposed = false

    init {
        applySubtitleStyle(1.0f, 0.08f, 0.45f)
    }

    fun applySubtitleStyle(fontScale: Float, bottomPaddingFraction: Float, backgroundOpacity: Float) {
        val style = media3SubtitleStyle(fontScale, bottomPaddingFraction, backgroundOpacity)
        subtitles.setFractionalTextSize(SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * style.fontScale)
        subtitles.setBottomPaddingFraction(style.bottomPaddingFraction)
        subtitles.setApplyEmbeddedFontSizes(false)
        subtitles.setApplyEmbeddedStyles(style.backgroundOpacity <= 0.01f)
        subtitles.setStyle(CaptionStyleCompat(
            Color.WHITE, Color.argb((style.backgroundOpacity * 255).roundToInt(), 0, 0, 0),
            Color.TRANSPARENT, CaptionStyleCompat.EDGE_TYPE_OUTLINE, Color.BLACK, null
        ))
    }

    fun setShutterVisible(visible: Boolean) {
        shutter.visibility = if (visible) View.VISIBLE else View.INVISIBLE
    }

    fun resize(video: VideoSize, mode: String) {
        if (disposed) return
        content.resizeMode = when (mode) {
            "fill" -> AspectRatioFrameLayout.RESIZE_MODE_FILL
            "cover" -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
        content.setAspectRatio(if (video.width > 0 && video.height > 0) {
            video.width * video.pixelWidthHeightRatio / video.height
        } else 0f)
    }

    override fun getView(): View = root

    override fun dispose() {
        if (disposed) return
        disposed = true
        onDispose(this)
    }
}
