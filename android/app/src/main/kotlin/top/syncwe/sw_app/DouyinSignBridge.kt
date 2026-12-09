package top.syncwe.sw_app

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/**
 * 抖音直播弹幕 WebSocket 签名桥（复用系统 WebView V8 引擎执行 SimpleLive 同款 webmssdk 签名）。
 *
 * 相比引入 QuickJS 原生 `.so`：零额外依赖与包体增量，离线禁用网络加载，
 * 首次调用惰性初始化，后续签名 < 20ms 返回。
 */
class DouyinSignBridge(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "top.syncwe.sw_app/douyin_sign"
        private const val TAG = "DouyinSignBridge"
        private const val SIGN_TIMEOUT_MS = 8_000L
    }

    private data class PendingSign(
        val msStub: String,
        val userAgent: String,
        val result: MethodChannel.Result,
        var replied: Boolean = false,
    )

    private val main = Handler(Looper.getMainLooper())
    private var webView: WebView? = null
    private var scriptLoaded = false
    private var initializing = false
    private val queue = ArrayDeque<PendingSign>()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sign" -> {
                val msStub = call.argument<String>("msStub")?.trim().orEmpty()
                val userAgent = call.argument<String>("userAgent")?.trim().orEmpty()
                if (msStub.isEmpty() || userAgent.isEmpty()) {
                    result.error("BAD_ARGS", "msStub 和 userAgent 不能为空", null)
                    return
                }
                val req = PendingSign(msStub, userAgent, result)
                main.post {
                    enqueueOrRun(req)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun enqueueOrRun(req: PendingSign) {
        // 超时兜底，避免 WebView 异常时 Dart 侧永久挂起
        main.postDelayed({
            if (!req.replied) {
                req.replied = true
                queue.remove(req)
                req.result.error("SIGN_TIMEOUT", "抖音弹幕签名超时", null)
            }
        }, SIGN_TIMEOUT_MS)

        if (scriptLoaded && webView != null) {
            executeSign(req)
            return
        }
        queue.addLast(req)
        if (!initializing) {
            initWebView()
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun initWebView() {
        initializing = true
        try {
            val script = context.applicationContext.assets
                .open("douyin_sign.js")
                .bufferedReader()
                .use { it.readText() }

            val wv = WebView(context.applicationContext)
            wv.settings.javaScriptEnabled = true
            wv.settings.blockNetworkLoads = true
            wv.settings.allowFileAccess = false
            wv.settings.domStorageEnabled = false
            wv.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView?, url: String?) {
                    if (scriptLoaded) return
                    wv.evaluateJavascript(script) {
                        scriptLoaded = true
                        initializing = false
                        drainQueue()
                    }
                }
            }
            webView = wv
            wv.loadDataWithBaseURL(
                "https://live.douyin.com/",
                "<!doctype html><html><head><meta charset=\"utf-8\"></head><body></body></html>",
                "text/html",
                "utf-8",
                null,
            )
        } catch (e: Throwable) {
            Log.w(TAG, "initWebView failed", e)
            initializing = false
            scriptLoaded = false
            failQueue("INIT_FAILED", e.message ?: e.javaClass.simpleName)
        }
    }

    private fun drainQueue() {
        while (queue.isNotEmpty()) {
            val req = queue.removeFirst()
            if (!req.replied) {
                executeSign(req)
            }
        }
    }

    private fun failQueue(code: String, message: String) {
        while (queue.isNotEmpty()) {
            val req = queue.removeFirst()
            if (!req.replied) {
                req.replied = true
                req.result.error(code, message, null)
            }
        }
    }

    private fun executeSign(req: PendingSign) {
        val wv = webView
        if (wv == null) {
            if (!req.replied) {
                req.replied = true
                req.result.error("NO_WEBVIEW", "签名引擎未就绪", null)
            }
            return
        }
        val stubLiteral = JSONObject.quote(req.msStub)
        val uaLiteral = JSONObject.quote(req.userAgent)
        val js = """
            (function(s, ua) {
              try {
                var sig = "";
                for (var i = 0; i < 10; i++) {
                  sig = String(getMSSDKSignature(s, ua) || "");
                  if (sig && sig.indexOf("-") < 0 && sig.indexOf("=") < 0) return sig;
                }
                return sig;
              } catch (e) {
                return "ERR:" + e;
              }
            })($stubLiteral, $uaLiteral)
        """.trimIndent()

        wv.evaluateJavascript(js) { raw ->
            if (req.replied) return@evaluateJavascript
            req.replied = true
            val decoded = decodeJsString(raw)
            if (decoded.isEmpty() || decoded.startsWith("ERR:")) {
                Log.w(TAG, "sign failed: $decoded")
                req.result.error("SIGN_FAILED", decoded.ifEmpty { "空签名" }, null)
            } else {
                req.result.success(decoded)
            }
        }
    }

    private fun decodeJsString(raw: String?): String {
        if (raw == null || raw == "null" || raw == "undefined") return ""
        return try {
            JSONArray("[$raw]").optString(0, "")
        } catch (_: Throwable) {
            raw.trim().removeSurrounding("\"")
        }
    }

    fun dispose() {
        main.post {
            failQueue("DISPOSED", "Activity 已销毁")
            try {
                webView?.stopLoading()
                webView?.destroy()
            } catch (_: Throwable) {}
            webView = null
            scriptLoaded = false
            initializing = false
        }
    }
}
