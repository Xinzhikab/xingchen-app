package top.syncwe.sw_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/** Only the smoke manifest registers the long-running service. */
class PersistentRoomConnectionService : RoomConnectionService()

/** Protect the existing Flutter engine. Never create a second socket or restart after task removal. */
open class RoomConnectionService : Service() {
    companion object {
        private const val CHANNEL = "room_connection"
        private const val NOTIFICATION = 4204
        private const val LIMIT_MS = 150_000L
        // Activity callbacks and service commands both run on the main thread.
        private var requested: Class<out RoomConnectionService>? = null
        private var running: RoomConnectionService? = null

        fun beginProtection(context: Context, persistent: Boolean) {
            val target = if (persistent && context.packageName == "top.syncwe.sw_app.smoke") {
                PersistentRoomConnectionService::class.java
            } else RoomConnectionService::class.java
            if (requested == target) return
            finishProtection()
            requested = target
            try {
                ContextCompat.startForegroundService(context, Intent(context, target))
            } catch (_: RuntimeException) {
                // A restricted device can refuse the start. Flutter probes the connection on return.
                requested = null
            }
        }

        fun finishProtection() {
            requested = null
            // A pending start still has to call startForeground before stopping.
            running?.finishNow()
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val expire = Runnable { finishNow() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val persistent = this is PersistentRoomConnectionService
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "后台连接保护", NotificationManager.IMPORTANCE_LOW)
                )
            }
            val open = PendingIntent.getActivity(
                this, 0, Intent(this, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notification = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_notify_sync_noanim)
                .setContentTitle(if (persistent) "持续保持房间连接" else "正在保护房间连接")
                .setContentText(if (persistent) "轻触返回星辰，可在设置中关闭" else "轻触返回星辰，最多保护 2 分 30 秒")
                .setContentIntent(open)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setOngoing(true)
                .build()
            val notificationId = if (persistent) 4205 else NOTIFICATION
            if (Build.VERSION.SDK_INT >= 34) {
                val type = if (persistent) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                    else ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE
                startForeground(notificationId, notification, type)
            } else {
                startForeground(notificationId, notification)
            }
            if (requested != javaClass) {
                finishNow()
            } else {
                running = this
                handler.removeCallbacks(expire)
                if (!persistent) handler.postDelayed(expire, LIMIT_MS)
            }
        } catch (_: RuntimeException) {
            finishNow()
        }
        return START_NOT_STICKY
    }

    private fun finishNow() {
        handler.removeCallbacks(expire)
        if (running === this) running = null
        if (requested == javaClass) requested = null
        stopSelf()
    }

    override fun onTimeout(startId: Int) = finishNow()
    override fun onTimeout(startId: Int, fgsType: Int) = finishNow()

    override fun onDestroy() {
        handler.removeCallbacks(expire)
        if (running === this) {
            running = null
            requested = null
        }
        super.onDestroy()
    }
}
