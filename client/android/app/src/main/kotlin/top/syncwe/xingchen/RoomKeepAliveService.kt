package top.syncwe.xingchen

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import android.util.Log

/** All operations run on the main thread. A pending start still needs promotion after logout. */
internal class RoomKeepAliveState(initialEpoch: Long = 0L) {
    private var wanted = false
    private var starting = false
    var sessionEpoch = initialEpoch
        private set
    val idle: Boolean get() = !starting && !promoted
    var running = false
        private set
    var promoted = false
        private set
    var userPaused = false
        private set
    var lastFailure: String? = null
        private set

    fun snapshot() = mapOf(
        "running" to running,
        "promoted" to promoted,
        "userPaused" to userPaused,
        "lastFailure" to lastFailure,
    )

    fun onCreated() {
        running = true
    }

    fun pause(): Boolean {
        userPaused = true
        return requestStop()
    }

    fun pauseFromNotification(epoch: Long): Boolean {
        if (epoch != sessionEpoch || !running || !promoted) return false
        return pause()
    }

    fun resume() {
        userPaused = false
    }

    fun requestStart(): Boolean {
        if (userPaused) return false
        wanted = true
        if (starting || promoted) return false
        sessionEpoch++
        starting = true
        return true
    }

    fun requestStop(): Boolean {
        wanted = false
        if (!promoted) return false
        promoted = false
        return true
    }

    fun endSession(): Boolean {
        sessionEpoch++
        userPaused = false
        lastFailure = null
        return requestStop()
    }

    fun onPromoted(): Boolean {
        starting = false
        lastFailure = null
        promoted = wanted
        return promoted
    }

    fun onDestroyed() {
        if (promoted) sessionEpoch++ // A sticky restart must publish a fresh action.
        running = false
        promoted = false
    }

    fun reset(failure: String? = null) {
        lastFailure = failure
        wanted = false
        starting = false
        promoted = false
    }
}

internal fun serviceFailure(error: RuntimeException, sdk: Int): String = when {
    error is SecurityException -> "securityException"
    sdk >= Build.VERSION_CODES.S && error is ForegroundServiceStartNotAllowedException ->
        "backgroundStartRestricted"
    error is IllegalStateException -> "backgroundStartRestricted"
    else -> "serviceError"
}

class RoomKeepAliveService : Service() {
    companion object {
        private const val ACTION_PAUSE = "top.syncwe.xingchen.PAUSE_KEEP_ALIVE"
        private const val EXTRA_SESSION_EPOCH = "sessionEpoch"
        private const val CHANNEL_ID = "xingchen_room_connection"
        private const val NOTIFICATION_ID = 8211
        private const val TAG = "RoomKeepAlive"
        // Avoid reusing the first generation if an old action outlives this process.
        private val state = RoomKeepAliveState(SystemClock.elapsedRealtimeNanos())

        internal var onStateChanged: (() -> Unit)? = null
        internal fun snapshot() = state.snapshot()

        internal fun resume() {
            if (!state.userPaused) return
            state.resume()
            onStateChanged?.invoke()
        }

        internal fun pause(context: Context) {
            if (state.pause()) context.stopService(Intent(context, RoomKeepAliveService::class.java))
            onStateChanged?.invoke()
        }

        private fun declined(error: RuntimeException) {
            state.reset(serviceFailure(error, Build.VERSION.SDK_INT))
            Log.w(TAG, "Foreground service declined: ${state.lastFailure}")
            onStateChanged?.invoke()
        }

        fun start(context: Context): Boolean {
            if (state.userPaused) return false
            if (!state.requestStart()) return true
            val intent = Intent(context, RoomKeepAliveService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (error: RuntimeException) {
                // A login can finish just as the activity goes to the background.
                declined(error)
                false
            }
        }

        fun stop(context: Context) {
            if (state.endSession()) {
                context.stopService(Intent(context, RoomKeepAliveService::class.java))
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        state.onCreated()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_PAUSE) {
            if (!state.pauseFromNotification(intent.getLongExtra(EXTRA_SESSION_EPOCH, -1L))) {
                // getService can create an idle service just to deliver a stale action.
                // Never stop a newer session or interrupt a pending foreground promotion.
                if (state.idle) stopSelfResult(startId)
                return if (state.promoted) START_STICKY else START_NOT_STICKY
            }
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
            onStateChanged?.invoke()
            return START_NOT_STICKY
        }
        try {
            val notification = roomNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (error: RuntimeException) {
            declined(error)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        // A cold sticky restart has no authenticated Flutter engine to keep alive.
        if (state.onPromoted()) {
            onStateChanged?.invoke()
            return START_STICKY
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelfResult(startId)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int) = stopOnTimeout()

    override fun onTimeout(startId: Int, fgsType: Int) = stopOnTimeout()

    private fun stopOnTimeout() {
        state.reset("timeout")
        onStateChanged?.invoke()
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } finally {
            stopSelf()
        }
    }

    override fun onDestroy() {
        state.onDestroyed()
        onStateChanged?.invoke()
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
        val epoch = state.sessionEpoch
        val pauseIntent = Intent(this, RoomKeepAliveService::class.java).apply {
            action = ACTION_PAUSE
            // Extras do not participate in PendingIntent identity. Keep old handles isolated.
            data = Uri.fromParts("xingchen-keepalive", epoch.toString(), null)
            putExtra(EXTRA_SESSION_EPOCH, epoch)
        }
        val pause = PendingIntent.getService(
            this, 1, pauseIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return builder
            .setSmallIcon(android.R.drawable.stat_notify_sync_noanim)
            .setContentTitle("星辰房间连接")
            .setContentText("正在后台保持连接，点按返回房间")
            .addAction(android.R.drawable.ic_media_pause, "停止后台保活", pause)
            .setContentIntent(PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE))
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setOngoing(true)
            .build()
    }
}
