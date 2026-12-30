package top.syncwe.xingchen

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.WindowInsets
import android.view.WindowInsetsController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var appUpdate: AppUpdateBridge? = null
    private var roomKeepAlive: RoomKeepAliveBridge? = null

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(Media3Plugin::class.java)) {
            flutterEngine.plugins.add(Media3Plugin())
        }
        SessionVault.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        appUpdate = AppUpdateBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        roomKeepAlive = RoomKeepAliveBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xingchen/room")
            .setMethodCallHandler { call, result ->
                if (call.method == "getAndroidSdkVersion") {
                    result.success(Build.VERSION.SDK_INT)
                    return@setMethodCallHandler
                }
                if (call.method == "playerBrightness") {
                    val params = window.attributes
                    val delta = call.arguments as? Number
                    if (delta == null) {
                        params.screenBrightness = -1f
                    } else {
                        val current = if (params.screenBrightness >= 0) params.screenBrightness else
                            android.provider.Settings.System.getInt(contentResolver,
                                android.provider.Settings.System.SCREEN_BRIGHTNESS, 128) / 255f
                        params.screenBrightness = (current + delta.toFloat()).coerceIn(0.03f, 1f)
                    }
                    window.attributes = params
                    result.success(params.screenBrightness.toDouble())
                    return@setMethodCallHandler
                }
                if (call.method == "setPlayerFullscreen") {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                        result.success(false)
                    } else {
                        val controller = window.insetsController
                        if (controller != null) {
                            if (call.arguments == true) {
                                controller.systemBarsBehavior =
                                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                                controller.hide(WindowInsets.Type.systemBars())
                            } else {
                                controller.show(WindowInsets.Type.systemBars())
                                controller.systemBarsBehavior = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    WindowInsetsController.BEHAVIOR_DEFAULT
                                } else {
                                    WindowInsetsController.BEHAVIOR_SHOW_BARS_BY_SWIPE
                                }
                            }
                        }
                        result.success(controller != null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "share") {
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, call.arguments as? String ?: "")
                    }
                    try {
                        startActivity(Intent.createChooser(send, "分享片名"))
                        result.success(null)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.error("NO_SHARE", "Share unavailable", null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "openAdmin") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val uri = Uri.parse(call.arguments as? String ?: "")
                if (uri.scheme != "https" || uri.host.isNullOrEmpty() || uri.userInfo != null ||
                    uri.path != "/admin" || uri.query != null || uri.fragment != null) {
                    result.error("INVALID_URL", "Invalid admin page", null)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                    result.success(null)
                } catch (_: android.content.ActivityNotFoundException) {
                    result.error("NO_BROWSER", "Browser unavailable", null)
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        roomKeepAlive?.onPermissionResult(requestCode)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        appUpdate?.close()
        appUpdate = null
        roomKeepAlive?.close()
        roomKeepAlive = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
