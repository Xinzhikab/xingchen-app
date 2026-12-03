package top.syncwe.sw_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.SpannableString
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 共享端原生弹幕提示器（双保险：优先系统悬浮窗，未授悬浮窗权限或系统受限时自动降级为顶部横幅通知）。
 *
 * - 悬浮窗模式（`SYSTEM_ALERT_WINDOW` 已授权）：不抢焦点、不拦截触控，最多堆叠 3 条毛玻璃气泡，4.5 秒淡出；
 * - 横幅兜底模式（未授权或 ROM 拦截时）：静音高优 Heads-Up 顶部横幅，4.5 秒自动销毁；
 * - 全程纯内存瞬时提示，绝不落盘、绝不归档。
 */
class DanmakuOverlayManager(private val context: Context) {

    companion object {
        private const val TAG = "DanmakuOverlayManager"
        private const val MAX_VISIBLE = 3
        private const val AUTO_DISMISS_MS = 4500L
        private const val HEADSUP_CHANNEL_ID = "sw_screen_danmaku_headsup"
        private const val HEADSUP_NOTIF_ID = 4399
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val windowManager: WindowManager? =
        context.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
    private var headsupCancelRunnable: Runnable? = null

    private var container: LinearLayout? = null
    private var attached = false

    fun canDrawOverlays(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context)
        } else {
            true
        }
    }

    fun openOverlaySettings(): Boolean {
        return try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${context.packageName}"),
                )
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:${context.packageName}")
                }
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (t: Throwable) {
            Log.w(TAG, "openOverlaySettings failed: $t")
            false
        }
    }

    fun showDanmaku(sender: String, text: String): Boolean {
        val cleanText = text.trim()
        if (cleanText.isEmpty()) return false
        val cleanSender = sender.trim()
        val hasOverlay = canDrawOverlays()
        Log.i(TAG, "showDanmaku sender=$cleanSender len=${cleanText.length} overlayPerm=$hasOverlay")

        mainHandler.post {
            if (hasOverlay) {
                val ok = showOverlayBubble(cleanSender, cleanText)
                if (ok) return@post
            }
            showHeadsUpFallback(cleanSender, cleanText)
        }
        return true
    }

    private fun showOverlayBubble(sender: String, text: String): Boolean {
        return try {
            ensureContainerAttached()
            val root = container ?: return false
            while (root.childCount >= MAX_VISIBLE) {
                root.removeViewAt(0)
            }
            val bubble = buildBubble(sender, text)
            bubble.alpha = 0f
            bubble.translationY = -dp(12f).toFloat()
            root.addView(bubble)
            bubble.animate()
                .alpha(1f)
                .translationY(0f)
                .setDuration(220L)
                .start()

            mainHandler.postDelayed({
                if (bubble.parent === root) {
                    bubble.animate()
                        .alpha(0f)
                        .translationY(-dp(8f).toFloat())
                        .setDuration(240L)
                        .withEndAction {
                            try {
                                root.removeView(bubble)
                                if (root.childCount == 0) {
                                    detachContainer()
                                }
                            } catch (_: Throwable) {}
                        }
                        .start()
                }
            }, AUTO_DISMISS_MS)
            true
        } catch (t: Throwable) {
            Log.w(TAG, "showOverlayBubble failed, falling back to heads-up: $t")
            detachContainer()
            false
        }
    }

    private fun showHeadsUpFallback(sender: String, text: String) {
        try {
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (nm.getNotificationChannel(HEADSUP_CHANNEL_ID) == null) {
                    val ch = NotificationChannel(
                        HEADSUP_CHANNEL_ID,
                        "屏幕共享实时弹幕",
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply {
                        description = "共享屏幕时在顶部短暂横幅提示伴侣弹幕"
                        setSound(null, null)
                        enableVibration(false)
                        setShowBadge(false)
                    }
                    nm.createNotificationChannel(ch)
                }
            }
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, HEADSUP_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
            }
            val title = if (sender.isNotEmpty()) "$sender 发来弹幕" else "实时弹幕"
            val notif = builder
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(text)
                .setAutoCancel(true)
                .setTimeoutAfter(AUTO_DISMISS_MS)
                .build()
            nm.notify(HEADSUP_NOTIF_ID, notif)

            headsupCancelRunnable?.let { mainHandler.removeCallbacks(it) }
            val cancelTask = Runnable {
                try { nm.cancel(HEADSUP_NOTIF_ID) } catch (_: Throwable) {}
            }
            headsupCancelRunnable = cancelTask
            mainHandler.postDelayed(cancelTask, AUTO_DISMISS_MS)
        } catch (t: Throwable) {
            Log.w(TAG, "showHeadsUpFallback failed: $t")
        }
    }

    fun clear() {
        mainHandler.post {
            detachContainer()
            headsupCancelRunnable?.let { mainHandler.removeCallbacks(it) }
            headsupCancelRunnable = null
            try {
                context.getSystemService(NotificationManager::class.java)?.cancel(HEADSUP_NOTIF_ID)
            } catch (_: Throwable) {}
        }
    }

    private fun ensureContainerAttached() {
        if (attached && container != null) return
        val wm = windowManager ?: return
        val layout = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(16f), 0, dp(16f), 0)
        }
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = statusBarHeight() + dp(10f)
        }
        wm.addView(layout, params)
        container = layout
        attached = true
    }

    private fun detachContainer() {
        val root = container
        container = null
        if (attached && root != null) {
            try {
                windowManager?.removeViewImmediate(root)
            } catch (_: Throwable) {}
        }
        attached = false
    }

    private fun buildBubble(sender: String, text: String): View {
        val tv = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTextColor(Color.WHITE)
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(14f), dp(8f), dp(14f), dp(8f))
            elevation = dp(4f).toFloat()
            background = GradientDrawable().apply {
                setColor(Color.argb(208, 18, 20, 26))
                cornerRadius = dp(999f).toFloat()
                setStroke(dp(1f), Color.argb(56, 255, 255, 255))
            }
            if (sender.isNotEmpty()) {
                val prefix = "$sender："
                val full = "$prefix$text"
                val span = SpannableString(full)
                span.setSpan(
                    ForegroundColorSpan(Color.rgb(125, 211, 252)),
                    0,
                    prefix.length,
                    Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                )
                this.text = span
            } else {
                this.text = text
            }
        }
        val lp = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = dp(6f)
        }
        tv.layoutParams = lp
        return tv
    }

    private fun statusBarHeight(): Int {
        val resId = context.resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (resId > 0) context.resources.getDimensionPixelSize(resId) else dp(28f)
    }

    private fun dp(v: Float): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            v,
            context.resources.displayMetrics,
        ).toInt()
    }
}
