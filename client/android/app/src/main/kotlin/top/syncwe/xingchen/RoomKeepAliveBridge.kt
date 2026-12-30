package top.syncwe.xingchen

import android.app.Activity
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

internal fun exitReasonName(reason: Int): String = when (reason) {
    ApplicationExitInfo.REASON_LOW_MEMORY -> "REASON_LOW_MEMORY"
    ApplicationExitInfo.REASON_USER_REQUESTED -> "REASON_USER_REQUESTED"
    ApplicationExitInfo.REASON_USER_STOPPED -> "REASON_USER_STOPPED"
    ApplicationExitInfo.REASON_CRASH -> "REASON_CRASH"
    ApplicationExitInfo.REASON_CRASH_NATIVE -> "REASON_CRASH_NATIVE"
    ApplicationExitInfo.REASON_ANR -> "REASON_ANR"
    ApplicationExitInfo.REASON_SIGNALED -> "REASON_SIGNALED"
    ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "REASON_EXCESSIVE_RESOURCE_USAGE"
    ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "REASON_PERMISSION_CHANGE"
    ApplicationExitInfo.REASON_EXIT_SELF -> "REASON_EXIT_SELF"
    ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "REASON_INITIALIZATION_FAILURE"
    ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "REASON_DEPENDENCY_DIED"
    ApplicationExitInfo.REASON_PACKAGE_UPDATED -> "REASON_PACKAGE_UPDATED"
    ApplicationExitInfo.REASON_PACKAGE_STATE_CHANGE -> "REASON_PACKAGE_STATE_CHANGE"
    ApplicationExitInfo.REASON_OTHER -> "REASON_OTHER"
    else -> "REASON_UNKNOWN"
}

internal class RoomKeepAliveBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val context = activity.applicationContext
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "xingchen/background_keepalive")
    private var callback: ConnectivityManager.NetworkCallback? = null

    private val publishState: () -> Unit = {
        channel.invokeMethod("stateChanged", status())
    }

    init {
        RoomKeepAliveService.onStateChanged = publishState
        channel.setMethodCallHandler { call, result ->
            if (RoomKeepAliveService.onStateChanged !== publishState) {
                result.success(null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "watchNetwork" -> result.success(watchNetwork())
                "start" -> result.success(RoomKeepAliveService.start(context))
                "pause" -> {
                    RoomKeepAliveService.pause(context)
                    result.success(true)
                }
                "resume" -> {
                    RoomKeepAliveService.resume()
                    result.success(RoomKeepAliveService.start(context))
                }
                "getStatus" -> result.success(status())
                "lastExitReason" -> lastExitReason(result)
                "stop" -> {
                    stop()
                    result.success(true)
                }
                "isIgnoringBatteryOptimizations" -> result.success(ignoringBatteryOptimizations())
                "openNotificationSettings" -> result.success(openSettings(
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    } else {
                        Intent("android.settings.APP_NOTIFICATION_SETTINGS")
                            .putExtra("app_package", context.packageName)
                            .putExtra("app_uid", context.applicationInfo.uid)
                    },
                ))
                "openBatteryOptimizationSettings" -> result.success(openSettings(
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                ))
                "openAppSettings" -> result.success(launch(appSettings()))
                else -> result.notImplemented()
            }
        }
    }

    private fun ignoringBatteryOptimizations() = runCatching {
        context.getSystemService(PowerManager::class.java)
            .isIgnoringBatteryOptimizations(context.packageName)
    }.getOrNull()

    private fun status() = RoomKeepAliveService.snapshot() + mapOf(
        "notificationsEnabled" to runCatching {
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        }.getOrNull(),
        "ignoringBatteryOptimizations" to ignoringBatteryOptimizations(),
    )

    private fun lastExitReason(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success(null)
            return
        }
        // Reading the process history can block. Never forward descriptions, traces or identifiers.
        thread(name = "RoomExitReason") {
            val reason = try {
                context.getSystemService(ActivityManager::class.java)
                    .getHistoricalProcessExitReasons(context.packageName, 0, 10)
                    .firstOrNull { it.processName == context.packageName }
                    ?.let { exitReasonName(it.reason) }
            } catch (_: RuntimeException) {
                null
            }
            main.post {
                if (RoomKeepAliveService.onStateChanged === publishState) result.success(reason)
            }
        }
    }

    private fun appSettings() = Intent(
        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
        Uri.fromParts("package", context.packageName, null),
    )

    private fun openSettings(intent: Intent): Boolean =
        launch(intent) || launch(appSettings())

    private fun launch(intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        false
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
        // A replacement engine can attach before the previous one is torn down.
        if (RoomKeepAliveService.onStateChanged === publishState) RoomKeepAliveService.stop(context)
    }

    fun close() {
        stop()
        if (RoomKeepAliveService.onStateChanged === publishState) RoomKeepAliveService.onStateChanged = null
        channel.setMethodCallHandler(null)
    }
}
