package top.syncwe.xingchen

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class RoomKeepAliveBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val context = activity.applicationContext
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "xingchen/background_keepalive")
    private var callback: ConnectivityManager.NetworkCallback? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "watchNetwork" -> result.success(watchNetwork())
                "start" -> result.success(RoomKeepAliveService.start(context))
                "stop" -> {
                    stop()
                    result.success(true)
                }
                "isIgnoringBatteryOptimizations" -> result.success(
                    context.getSystemService(PowerManager::class.java)
                        .isIgnoringBatteryOptimizations(context.packageName),
                )
                "openBatteryOptimizationSettings" -> result.success(openSettings(
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                ))
                "openAppSettings" -> result.success(openSettings(appSettings()))
                else -> result.notImplemented()
            }
        }
    }

    private fun appSettings() = Intent(
        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
        Uri.fromParts("package", context.packageName, null),
    )

    private fun openSettings(intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        if (intent.action == Settings.ACTION_APPLICATION_DETAILS_SETTINGS) false else openSettings(appSettings())
    } catch (_: SecurityException) {
        false
    }

    private fun watchNetwork(): Boolean {
        if (callback != null) return true
        val watcher = object : ConnectivityManager.NetworkCallback() {
            private var network: Network? = null
            private var internet = false
            private var validated = false
            private var blocked = false
            private var announced: Triple<Network?, Boolean, Boolean>? = null

            private fun dispatch(action: () -> Unit) {
                main.post { if (callback === this) action() }
            }

            private fun publish() {
                val usable = internet && !blocked && network != null
                val next = Triple(if (usable) network else null, usable, usable && validated)
                if (next == announced) return
                announced = next
                // Do not expose network identifiers, interface names or addresses to Dart.
                channel.invokeMethod("networkChanged", usable)
            }

            override fun onAvailable(current: Network) = dispatch {
                network = current
                internet = false
                validated = false
                blocked = false
                // Capabilities follow on API 26+. On API 24–25, initialize from a snapshot.
                if (android.os.Build.VERSION.SDK_INT < 26) {
                    connectivity.getNetworkCapabilities(current)?.let { update(it) }
                }
            }

            private fun update(caps: NetworkCapabilities) {
                internet = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                publish()
            }

            override fun onCapabilitiesChanged(current: Network, caps: NetworkCapabilities) = dispatch {
                if (network == current) update(caps)
            }

            override fun onBlockedStatusChanged(current: Network, isBlocked: Boolean) = dispatch {
                if (network == current) {
                    blocked = isBlocked
                    publish()
                }
            }

            override fun onLost(current: Network) = dispatch {
                if (network == current) {
                    network = null
                    publish()
                }
            }
        }
        callback = watcher
        return try {
            connectivity.registerDefaultNetworkCallback(watcher)
            if (connectivity.activeNetwork == null) channel.invokeMethod("networkChanged", false)
            true
        } catch (_: RuntimeException) {
            callback = null
            false
        }
    }

    private fun stop() {
        val watcher = callback
        callback = null
        if (watcher != null) connectivity.unregisterNetworkCallback(watcher)
        RoomKeepAliveService.stop(context)
    }

    fun close() {
        stop()
        channel.setMethodCallHandler(null)
    }
}
