package top.syncwe.xingchen

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.pm.PackageManager
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationCompat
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

private const val ALERT_PERMISSION_REQUEST = 0x5843

internal fun copySensitiveText(text: String?, sdk: Int, write: (String, String?) -> Unit): Boolean {
    if (text.isNullOrBlank()) return false
    return runCatching {
        val flag = if (sdk >= Build.VERSION_CODES.TIRAMISU) ClipDescription.EXTRA_IS_SENSITIVE else null
        write(text, flag)
        true
    }.getOrDefault(false)
}

internal data class RoomAlertNotification(val id: Int, val title: String, val body: String) {
    companion object {
        const val CHANNEL = "xingchen_room_alerts"
        const val NAME = "房间动态提醒"
        const val IMPORTANCE = NotificationManager.IMPORTANCE_HIGH
        const val INTENT_FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

        fun from(id: Int?, title: String?, body: String?): RoomAlertNotification? {
            if (id == null || id !in 0..49 || title.isNullOrBlank() || body.isNullOrBlank()) return null
            return RoomAlertNotification(id, title, body)
        }

        fun permitted(sdk: Int, permission: Boolean, enabled: Boolean, importance: Int?): Boolean =
            enabled && (sdk < 33 || permission) &&
                (sdk < 26 || importance != NotificationManager.IMPORTANCE_NONE)
    }
}

internal class RoomKeepAliveBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val context = activity.applicationContext
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "xingchen/background_keepalive")
    private var callback: ConnectivityManager.NetworkCallback? = null

    private val notifications = context.getSystemService(NotificationManager::class.java)
    private var permissionResult: MethodChannel.Result? = null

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
                "copySensitiveText" -> result.success(
                    copySensitiveText(call.argument("text"), Build.VERSION.SDK_INT) { text, flag ->
                        val clip = ClipData.newPlainText("", text)
                        if (flag != null) {
                            clip.description.extras = PersistableBundle().apply { putBoolean(flag, true) }
                        }
                        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
                    },
                )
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
                "roomAlertsEnabled" -> result.success(alertsEnabled())
                "requestNotificationPermission" -> requestPermission(result)
                "postRoomAlert" -> {
                    val alert = RoomAlertNotification.from(
                        call.argument("id"), call.argument("title"), call.argument("body"),
                    )
                    result.success(alert != null && postAlert(alert))
                }
                "clearRoomAlerts" -> result.success(clearAlerts())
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

    private fun hasPermission() = Build.VERSION.SDK_INT < 33 ||
        activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun alertsEnabled(): Boolean = runCatching {
        RoomAlertNotification.permitted(
            Build.VERSION.SDK_INT, hasPermission(),
            NotificationManagerCompat.from(context).areNotificationsEnabled(),
            if (Build.VERSION.SDK_INT >= 26) {
                notifications.getNotificationChannel(RoomAlertNotification.CHANNEL)?.importance
            } else null,
        )
    }.getOrDefault(false)

    private fun requestPermission(result: MethodChannel.Result) {
        if (permissionResult != null || activity.isFinishing || activity.isDestroyed) {
            result.success(false)
            return
        }
        if (alertsEnabled()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= 33 && !hasPermission()) {
            val permission = Manifest.permission.POST_NOTIFICATIONS
            val prefs = context.getSharedPreferences("room_alerts", Activity.MODE_PRIVATE)
            if (!prefs.getBoolean("requested", false) ||
                activity.shouldShowRequestPermissionRationale(permission)
            ) {
                permissionResult = result
                try {
                    activity.requestPermissions(arrayOf(permission), ALERT_PERMISSION_REQUEST)
                    prefs.edit().putBoolean("requested", true).apply()
                    return
                } catch (_: RuntimeException) {
                    permissionResult = null
                }
            }
        }
        // A blocked channel and a permanently denied app permission have different settings.
        val intent = if (Build.VERSION.SDK_INT >= 26 && hasPermission() &&
            notifications.areNotificationsEnabled()
        ) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, RoomAlertNotification.CHANNEL)
        } else if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        } else appSettings()
        openSettings(intent)
        result.success(false)
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != ALERT_PERMISSION_REQUEST) return
        val pending = permissionResult ?: return
        permissionResult = null
        pending.success(alertsEnabled())
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun postAlert(alert: RoomAlertNotification): Boolean = runCatching {
        if (!alertsEnabled() || activity.isDestroyed || activity.isFinishing ||
            (activity as? MainActivity)?.lifecycle?.currentState == androidx.lifecycle.Lifecycle.State.RESUMED
        ) return false
        if (Build.VERSION.SDK_INT >= 26) {
            notifications.createNotificationChannel(NotificationChannel(
                RoomAlertNotification.CHANNEL, RoomAlertNotification.NAME, RoomAlertNotification.IMPORTANCE,
            ))
        }
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            RoomAlertNotification.INTENT_FLAGS,
        )
        val notification = NotificationCompat.Builder(context, RoomAlertNotification.CHANNEL)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle(alert.title)
            .setContentText(alert.body)
            .setContentIntent(open)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(Notification.DEFAULT_ALL)
            .build()
        notifications.notify(RoomAlertNotification.CHANNEL, alert.id, notification)
        true
    }.getOrDefault(false)

    // Tagged alerts survive engine replacement. Never cancel the untagged foreground service.
    private fun clearAlerts(): Boolean = runCatching {
        notifications.activeNotifications.filter { it.tag == RoomAlertNotification.CHANNEL }
            .forEach { notifications.cancel(it.tag, it.id) }
        true
    }.getOrDefault(false)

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
        permissionResult?.success(false)
        permissionResult = null
        stop()
        if (RoomKeepAliveService.onStateChanged === publishState) RoomKeepAliveService.onStateChanged = null
        channel.setMethodCallHandler(null)
    }
}
