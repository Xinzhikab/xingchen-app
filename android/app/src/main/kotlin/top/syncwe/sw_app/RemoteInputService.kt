package top.syncwe.sw_app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.accessibilityservice.GestureDescription
import android.content.Context
import android.content.Intent
import android.graphics.Path
import android.graphics.Rect
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.DisplayMetrics
import android.util.Log
import android.view.KeyEvent
import android.view.ViewConfiguration
import android.view.ViewGroup.LayoutParams
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.EditText
import java.util.LinkedList
import kotlin.math.abs

/**
 * RustDesk 级无障碍远程控制执行服务（纯非 Root 方案）：
 * 1. Android 8+ 连续实时续笔拖拽（`StrokeDescription.willContinue` + `continueStroke`），拖进度条/刷列表实时跟手；
 * 2. 熄屏自动点亮（收到点击且屏幕关闭时短暂申请 `ACQUIRE_CAUSES_WAKEUP`）；
 * 3. Android 13+ 原生无障碍输入法打字（`FLAG_INPUT_METHOD_EDITOR` + `commitText`/`sendKeyEvent`），
 *    Android 12 及以下自动降级隐藏 `EditText` + `ACTION_SET_TEXT`/`ACTION_SET_SELECTION` 精准插入与退格；
 * 4. 严格安全总闸：仅当共享端明确授权（`armed == true`）时才执行任何远端输入，断连/关闭立即撤防并收尾手势。
 */
class RemoteInputService : AccessibilityService() {

    companion object {
        private const val TAG = "RemoteInputService"
        private const val STALE_POINTER_TIMEOUT_MS = 2500L
        private const val MOVE_WAKE_SLOP_PX = 8f

        @Volatile
        private var instance: RemoteInputService? = null

        @Volatile
        private var armed: Boolean = false

        @Volatile
        var onServiceStateChanged: ((Boolean) -> Unit)? = null

        val isConnected: Boolean
            get() = instance != null

        fun setArmed(enabled: Boolean) {
            armed = enabled
            if (!enabled) {
                instance?.cancelActivePointer()
            }
        }

        fun dispatchPointer(action: String, nx: Float, ny: Float): Boolean {
            if (!armed) return false
            val svc = instance ?: return false
            svc.handlePointer(action, nx, ny)
            return true
        }

        fun dispatchKey(key: String): Boolean {
            if (!armed) return false
            val svc = instance ?: return false
            svc.handleKey(key)
            return true
        }

        fun dispatchText(text: String): Boolean {
            if (!armed || text.isEmpty()) return false
            val svc = instance ?: return false
            svc.handleText(text)
            return true
        }

        fun openAccessibilitySettings(context: Context): Boolean {
            return try {
                val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                true
            } catch (t: Throwable) {
                Log.w(TAG, "openAccessibilitySettings failed: $t")
                false
            }
        }

        fun openAppDetailsSettings(context: Context): Boolean {
            return try {
                val intent = Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${context.packageName}"),
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                true
            } catch (t: Throwable) {
                Log.w(TAG, "openAppDetailsSettings failed: $t")
                false
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val powerManager: PowerManager? by lazy {
        applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
    }
    private val audioManager: AudioManager? by lazy {
        applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    }
    private val windowManager: WindowManager? by lazy {
        applicationContext.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
    }
    private val longPressTimeoutMs: Long by lazy {
        (ViewConfiguration.getTapTimeout() + ViewConfiguration.getLongPressTimeout()).toLong()
    }

    private var pointerDown = false
    private var waitingLongPress = false
    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var lastY = 0f
    private var downTimeMs = 0L
    private var lastSegmentMs = 0L
    private var touchPath = Path()
    private var activeStroke: GestureDescription.StrokeDescription? = null
    private var longPressRunnable: Runnable? = null
    private var stalePointerRunnable: Runnable? = null

    private var fakeEditText: EditText? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        try {
            val info = serviceInfo ?: AccessibilityServiceInfo()
            info.eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
            info.feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            info.flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                AccessibilityServiceInfo.FLAG_INPUT_METHOD_EDITOR or
                    AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
            } else {
                AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
            }
            serviceInfo = info
        } catch (t: Throwable) {
            Log.w(TAG, "configure serviceInfo failed: $t")
        }
        try {
            fakeEditText = EditText(this).apply {
                layoutParams = LayoutParams(100, 100)
                onPreDraw()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "init fakeEditText failed: $t")
        }
        Log.i(TAG, "RemoteInputService connected (sdk=${Build.VERSION.SDK_INT})")
        mainHandler.post { onServiceStateChanged?.invoke(true) }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // 仅按需接收远端指令，不主动监控或上报任何界面事件
    }

    override fun onInterrupt() {
        cancelActivePointer()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        cancelActivePointer()
        instance = null
        mainHandler.post { onServiceStateChanged?.invoke(false) }
        Log.i(TAG, "RemoteInputService unbound")
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        cancelActivePointer()
        instance = null
        fakeEditText = null
        mainHandler.post { onServiceStateChanged?.invoke(false) }
        super.onDestroy()
    }

    // =========================================================================
    //  触摸指针状态机（支持 Android 8+ continueStroke 实时跟手拖拽）
    // =========================================================================

    private fun handlePointer(action: String, nx: Float, ny: Float) {
        mainHandler.post {
            if (!armed) return@post
            val (px, py) = mapNormalizedPoint(nx, ny)
            when (action) {
                "d" -> onPointerDown(px, py)
                "m" -> onPointerMove(px, py)
                "u" -> onPointerUp(px, py)
                "c" -> cancelActivePointer()
            }
        }
    }

    private fun onPointerDown(x: Float, y: Float) {
        if (wakeScreenIfSleeping()) {
            // 熄屏状态首击用于唤醒屏幕，避免误点锁屏界面控件
            return
        }
        if (pointerDown) {
            finishStroke(lastX, lastY)
        }
        cancelTimers()

        val now = SystemClock.uptimeMillis()
        pointerDown = true
        waitingLongPress = true
        downX = x
        downY = y
        lastX = x
        lastY = y
        downTimeMs = now
        lastSegmentMs = now
        activeStroke = null
        touchPath = Path().apply { moveTo(x, y) }

        // 长按定时：按住不动超过系统长按阈值时实时落笔，支持长按菜单及长按后直接拖拽图标
        val lp = Runnable {
            if (pointerDown && waitingLongPress && armed) {
                waitingLongPress = false
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    continueStrokeTo(lastX, lastY, forceMinDurationMs = 16L)
                }
            }
        }
        longPressRunnable = lp
        mainHandler.postDelayed(lp, longPressTimeoutMs)
        scheduleStaleWatchdog()
    }

    private fun onPointerMove(x: Float, y: Float) {
        if (!pointerDown) return
        scheduleStaleWatchdog()
        if (waitingLongPress) {
            val delta = abs(x - downX) + abs(y - downY)
            if (delta < MOVE_WAKE_SLOP_PX) {
                return
            }
            waitingLongPress = false
            longPressRunnable?.let { mainHandler.removeCallbacks(it) }
            longPressRunnable = null
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            continueStrokeTo(x, y)
        } else {
            touchPath.lineTo(x, y)
            lastX = x
            lastY = y
        }
    }

    private fun onPointerUp(x: Float, y: Float) {
        if (!pointerDown) return
        finishStroke(x, y)
    }

    private fun cancelActivePointer() {
        mainHandler.post {
            if (!pointerDown && activeStroke == null) return@post
            finishStroke(lastX, lastY)
        }
    }

    private fun continueStrokeTo(x: Float, y: Float, forceMinDurationMs: Long = 1L) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val now = SystemClock.uptimeMillis()
        // 限制每段续笔时长上限 36ms，防止手指悬停数秒后再拖动出现慢动作回放或堆积队列
        val duration = (now - lastSegmentMs).coerceIn(forceMinDurationMs, 36L)
        val segPath = Path().apply {
            moveTo(lastX, lastY)
            lineTo(x, y)
        }
        try {
            val nextStroke = if (activeStroke == null) {
                GestureDescription.StrokeDescription(segPath, 0L, duration, true)
            } else {
                activeStroke!!.continueStroke(segPath, 0L, duration, true)
            }
            activeStroke = nextStroke
            val gesture = GestureDescription.Builder().addStroke(nextStroke).build()
            dispatchGesture(gesture, null, null)
            lastX = x
            lastY = y
            lastSegmentMs = now
        } catch (t: Throwable) {
            Log.w(TAG, "continueStrokeTo failed: $t")
            activeStroke = null
        }
    }

    private fun finishStroke(x: Float, y: Float) {
        cancelTimers()
        val now = SystemClock.uptimeMillis()
        pointerDown = false
        waitingLongPress = false

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val cur = activeStroke
                activeStroke = null
                val finalStroke = if (cur != null) {
                    val dur = (now - lastSegmentMs).coerceIn(1L, 80L)
                    val segPath = Path().apply {
                        moveTo(lastX, lastY)
                        lineTo(x, y)
                    }
                    cur.continueStroke(segPath, 0L, dur, false)
                } else {
                    // 短按 / 轻滑：直接单段派发，点击干脆利落
                    val dur = (now - downTimeMs).coerceIn(24L, 1200L)
                    val tapPath = Path().apply {
                        moveTo(downX, downY)
                        if (abs(x - downX) > 1f || abs(y - downY) > 1f) {
                            lineTo(x, y)
                        }
                    }
                    GestureDescription.StrokeDescription(tapPath, 0L, dur, false)
                }
                val gesture = GestureDescription.Builder().addStroke(finalStroke).build()
                dispatchGesture(gesture, null, null)
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val dur = (now - downTimeMs).coerceIn(24L, 1200L)
                touchPath.lineTo(x, y)
                val stroke = GestureDescription.StrokeDescription(touchPath, 0L, dur)
                val gesture = GestureDescription.Builder().addStroke(stroke).build()
                dispatchGesture(gesture, null, null)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "finishStroke failed: $t")
            activeStroke = null
        }
        touchPath = Path()
        lastX = x
        lastY = y
    }

    private fun scheduleStaleWatchdog() {
        stalePointerRunnable?.let { mainHandler.removeCallbacks(it) }
        val r = Runnable {
            if (pointerDown) {
                Log.w(TAG, "pointer watchdog auto-releasing stale stroke")
                finishStroke(lastX, lastY)
            }
        }
        stalePointerRunnable = r
        mainHandler.postDelayed(r, STALE_POINTER_TIMEOUT_MS)
    }

    private fun cancelTimers() {
        longPressRunnable?.let { mainHandler.removeCallbacks(it) }
        longPressRunnable = null
        stalePointerRunnable?.let { mainHandler.removeCallbacks(it) }
        stalePointerRunnable = null
    }

    private fun wakeScreenIfSleeping(): Boolean {
        val pm = powerManager ?: return false
        if (pm.isInteractive) return false
        return try {
            @Suppress("DEPRECATION")
            val wl = pm.newWakeLock(
                PowerManager.ACQUIRE_CAUSES_WAKEUP or PowerManager.SCREEN_BRIGHT_WAKE_LOCK,
                "syncwatch:remote_wake",
            )
            wl.acquire(5000L)
            Log.i(TAG, "Woke screen via WakeLock")
            true
        } catch (t: Throwable) {
            Log.w(TAG, "wakeScreenIfSleeping failed: $t")
            false
        }
    }

    private fun mapNormalizedPoint(nx: Float, ny: Float): Pair<Float, Float> {
        val (w, h) = getRealScreenSize()
        val cx = nx.coerceIn(0f, 1f)
        val cy = ny.coerceIn(0f, 1f)
        // 避开 0 与 w/h 极端边界像素，防止系统边缘拒绝手势
        val px = (cx * (w - 1).coerceAtLeast(1)).coerceIn(1f, (w - 2).coerceAtLeast(1).toFloat())
        val py = (cy * (h - 1).coerceAtLeast(1)).coerceIn(1f, (h - 2).coerceAtLeast(1).toFloat())
        return Pair(px, py)
    }

    private fun getRealScreenSize(): Pair<Int, Int> {
        val wm = windowManager
        if (wm != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val b = wm.maximumWindowMetrics.bounds
                if (b.width() > 0 && b.height() > 0) {
                    return Pair(b.width(), b.height())
                }
            } else {
                @Suppress("DEPRECATION")
                val dm = DisplayMetrics()
                @Suppress("DEPRECATION")
                wm.defaultDisplay?.getRealMetrics(dm)
                if (dm.widthPixels > 0 && dm.heightPixels > 0) {
                    return Pair(dm.widthPixels, dm.heightPixels)
                }
            }
        }
        val dm = resources.displayMetrics
        return Pair(dm.widthPixels.coerceAtLeast(1080), dm.heightPixels.coerceAtLeast(1920))
    }

    // =========================================================================
    //  系统按键 / 媒体音量 / 远程打字（API 33+ 输入法通道 + 低版本 Node 兜底）
    // =========================================================================

    private fun handleKey(key: String) {
        mainHandler.post {
            if (!armed) return@post
            try {
                when (key) {
                    "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
                    "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
                    "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
                    "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
                    "power" -> performGlobalAction(GLOBAL_ACTION_POWER_DIALOG)
                    "lock_screen" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
                        }
                    }
                    "vol_up" -> {
                        audioManager?.adjustStreamVolume(
                            AudioManager.STREAM_MUSIC,
                            AudioManager.ADJUST_RAISE,
                            AudioManager.FLAG_SHOW_UI,
                        )
                    }
                    "vol_down" -> {
                        audioManager?.adjustStreamVolume(
                            AudioManager.STREAM_MUSIC,
                            AudioManager.ADJUST_LOWER,
                            AudioManager.FLAG_SHOW_UI,
                        )
                    }
                    "backspace" -> performBackspace()
                    "enter" -> performEnter()
                }
            } catch (t: Throwable) {
                Log.w(TAG, "handleKey($key) failed: $t")
            }
        }
    }

    private fun handleText(text: String) {
        mainHandler.post {
            if (!armed || text.isEmpty()) return@post
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    val ic = inputMethod?.currentInputConnection
                    if (ic != null) {
                        ic.commitText(text, 1, null)
                        return@post
                    }
                }
                // 降级路径（Android 12 及以下，或当前无活跃 IME 连接时）：走 AccessibilityNodeInfo
                for (node in findEditableNodes()) {
                    if (insertTextIntoNode(node, text)) {
                        return@post
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "handleText failed: $t")
            }
        }
    }

    private fun performBackspace() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val ic = inputMethod?.currentInputConnection
            if (ic != null) {
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DEL))
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DEL))
                return
            }
        }
        val down = KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DEL)
        val up = KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DEL)
        for (node in findEditableNodes()) {
            if (dispatchLegacyKeyToNode(node, down, up)) return
        }
    }

    private fun performEnter() {
        // 优先触发 Android 11+ 控件自带的搜索/发送/完成 IME 动作（适配 B站/抖音/淘宝搜索框）
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            for (node in findEditableNodes()) {
                try {
                    if (node.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)) {
                        return
                    }
                } catch (_: Throwable) {}
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val ic = inputMethod?.currentInputConnection
            if (ic != null) {
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
                return
            }
        }
        val down = KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER)
        val up = KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER)
        for (node in findEditableNodes()) {
            if (dispatchLegacyKeyToNode(node, down, up)) return
        }
    }

    private fun findEditableNodes(): List<AccessibilityNodeInfo> {
        val result = LinkedList<AccessibilityNodeInfo>()
        fun addUnique(n: AccessibilityNodeInfo?) {
            if (n != null && !result.contains(n)) result.add(n)
        }

        val focusInput = findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        val focusA11y = findFocus(AccessibilityNodeInfo.FOCUS_ACCESSIBILITY)
        if (focusInput != null && focusInput.isEditable) addUnique(focusInput)
        if (focusA11y != null && focusA11y.isEditable) addUnique(focusA11y)
        addUnique(findEditableChild(focusInput))
        addUnique(findEditableChild(focusA11y))
        val root = rootInActiveWindow
        addUnique(findEditableChild(root))
        if (focusInput != null) addUnique(focusInput)
        if (root != null) addUnique(root)
        return result
    }

    private fun findEditableChild(node: AccessibilityNodeInfo?, depth: Int = 0): AccessibilityNodeInfo? {
        if (node == null || depth > 12) return null
        if (node.isEditable && node.isFocusable) return node
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            if (child.isEditable && child.isFocusable) return child
        }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findEditableChild(child, depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun insertTextIntoNode(node: AccessibilityNodeInfo, textToInsert: String): Boolean {
        node.refresh()
        val editor = fakeEditText ?: return false
        val rawText = node.text
        val isHint = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && node.isShowingHintText
        val existing = if (isHint || rawText == null) "" else rawText.toString()

        var selStart = node.textSelectionStart
        var selEnd = node.textSelectionEnd
        if (selStart < 0 || selEnd < 0) {
            selStart = existing.length
            selEnd = existing.length
        } else {
            selStart = selStart.coerceIn(0, existing.length)
            selEnd = selEnd.coerceIn(selStart, existing.length)
        }

        editor.setText(existing)
        editor.setSelection(selStart, selEnd)
        editor.text.replace(selStart, selEnd, textToInsert)
        return writeEditorBackToNode(node, editor)
    }

    private fun dispatchLegacyKeyToNode(
        node: AccessibilityNodeInfo,
        down: KeyEvent,
        up: KeyEvent,
    ): Boolean {
        node.refresh()
        val editor = fakeEditText ?: return false
        val rawText = node.text
        val isHint = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && node.isShowingHintText
        val existing = if (isHint || rawText == null) "" else rawText.toString()
        val selStart = node.textSelectionStart.let { if (it < 0) existing.length else it.coerceIn(0, existing.length) }
        val selEnd = node.textSelectionEnd.let { if (it < 0) existing.length else it.coerceIn(selStart, existing.length) }

        editor.setText(existing)
        editor.setSelection(selStart, selEnd)
        val rect = Rect()
        node.getBoundsInScreen(rect)
        editor.layout(rect.left, rect.top, rect.right, rect.bottom)
        editor.onPreDraw()
        editor.onKeyDown(down.keyCode, down)
        editor.onKeyUp(up.keyCode, up)
        return writeEditorBackToNode(node, editor)
    }

    private fun writeEditorBackToNode(node: AccessibilityNodeInfo, editor: EditText): Boolean {
        val textBundle = Bundle().apply {
            putCharSequence(
                AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                editor.text.toString(),
            )
        }
        val ok = node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, textBundle)
        if (ok) {
            val selBundle = Bundle().apply {
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, editor.selectionStart)
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, editor.selectionEnd)
            }
            node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, selBundle)
        }
        return ok
    }
}
