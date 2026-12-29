package top.syncwe.xingchen

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/** All operations run on the main thread. A pending start still needs promotion after logout. */
internal class RoomKeepAliveState {
    private var wanted = false
    private var starting = false
    private var foreground = false

    fun requestStart(): Boolean {
        wanted = true
        if (starting || foreground) return false
        starting = true
        return true
    }

    fun requestStop(): Boolean {
        wanted = false
        if (!foreground) return false
        foreground = false
        return true
    }

    fun onPromoted(): Boolean {
        starting = false
        foreground = wanted
        return foreground
    }

    fun onDestroyed() {
        foreground = false
    }

    fun reset() {
        wanted = false
        starting = false
        foreground = false
    }
}

class RoomKeepAliveService : Service() {
    companion object {
        private const val CHANNEL_ID = "xingchen_room_connection"
        private const val NOTIFICATION_ID = 8211
        private const val TAG = "RoomKeepAlive"
        private val state = RoomKeepAliveState()

        fun start(context: Context): Boolean {
            if (!state.requestStart()) return true
            val intent = Intent(context, RoomKeepAliveService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: RuntimeException) {
                // A login can finish just as the activity goes to the background.
                state.reset()
                Log.w(TAG, "Foreground service start declined")
                false
            }
        }

        fun stop(context: Context) {
            if (state.requestStop()) {
                context.stopService(Intent(context, RoomKeepAliveService::class.java))
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val notification = roomNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            // A cold sticky restart has no authenticated Flutter engine to keep alive.
            if (state.onPromoted()) return START_STICKY
        } catch (_: RuntimeException) {
            state.reset()
            Log.w(TAG, "Foreground service promotion declined")
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelfResult(startId)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int) = stopOnTimeout()

    override fun onTimeout(startId: Int, fgsType: Int) = stopOnTimeout()

    private fun stopOnTimeout() {
        state.reset()
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } finally {
            stopSelf()
        }
    }

    override fun onDestroy() {
        state.onDestroyed()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun roomNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "房间连接", NotificationManager.IMPORTANCE_LOW).apply {
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                },
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        val launch = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        return builder
            .setSmallIcon(android.R.drawable.stat_notify_sync_noanim)
            .setContentTitle("星辰房间连接")
            .setContentText("后台保持房间连接")
            .setContentIntent(PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE))
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setOngoing(true)
            .build()
    }
}
