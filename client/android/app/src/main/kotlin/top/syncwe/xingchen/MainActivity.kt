package top.syncwe.xingchen

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SessionVault.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xingchen/room")
            .setMethodCallHandler { call, result ->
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
}
