package top.syncwe.sw_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log

/**
 * 音乐播放器同款后台媒体保活服务（支持点播与直播「听视频」）。
 *
 * 特性：
 * 1. 标准 Android MediaSession + Notification.MediaStyle：
 *    - 下拉通知栏、锁屏媒体卡片、快捷控制面板自动呈现音乐播放器卡片；
 *    - 支持播放/暂停、快退15s（上一首键）、快进15s/刷新直播（下一首键）、拖动进度条、关闭；
 *    - 蓝牙耳机 / 线控按键通过 MediaSession.Callback 自动联动播放控制。
 * 2. 持有一个轻量的 PARTIAL_WAKE_LOCK（仅播放时持有，暂停/销毁即释放），
 *    防止锁屏后 CPU 休眠导致直播 FLV/HLS 音频断流。
 * 3. 前台播放期间提前拉起并在状态变化时平滑更新，规避 Android 12+/14+ 后台拉起 FGS 限制。
 */
class MediaPlaybackService : Service() {
    companion object {
        private const val TAG = "MediaPlaybackService"
        const val ACTION_START = "top.syncwe.sw_app.action.START_BG_AUDIO"
        const val ACTION_UPDATE = "top.syncwe.sw_app.action.UPDATE_BG_AUDIO"
        const val ACTION_STOP = "top.syncwe.sw_app.action.STOP_BG_AUDIO"

        private const val ACTION_MEDIA_TOGGLE = "top.syncwe.sw_app.action.MEDIA_TOGGLE"
        private const val ACTION_MEDIA_PREV = "top.syncwe.sw_app.action.MEDIA_PREV"
        private const val ACTION_MEDIA_NEXT = "top.syncwe.sw_app.action.MEDIA_NEXT"
        private const val ACTION_MEDIA_CLOSE = "top.syncwe.sw_app.action.MEDIA_CLOSE"

        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"
        const val EXTRA_PLAYING = "isPlaying"
        const val EXTRA_LIVE = "isLive"
        const val EXTRA_POS_MS = "positionMs"
        const val EXTRA_DUR_MS = "durationMs"

        private const val CHANNEL_ID = "sw_bg_media_playback_v2"
        private const val NOTIF_ID = 4201

        /** MainActivity 挂载回调，把通知栏/锁屏/耳机控制事件转发回 Flutter */
        @Volatile
        var onControlAction: ((action: String, positionMs: Long?) -> Unit)? = null

        @Volatile
        var isRunning: Boolean = false
            private set
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var mediaSession: MediaSession? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var largeIconBitmap: Bitmap? = null

    private var curTitle: String = "星辰正在播放"
    private var curSubtitle: String = "听视频 · 后台音频"
    private var curPlaying: Boolean = true
    private var curLive: Boolean = false
    private var curPosMs: Long = 0L
    private var curDurMs: Long = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        initMediaSession()
        largeIconBitmap = try {
            BitmapFactory.decodeResource(resources, R.mipmap.ic_launcher)
        } catch (_: Throwable) {
            null
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                releaseWakeLock()
                stopForegroundCompat()
                isRunning = false
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_MEDIA_TOGGLE -> {
                dispatchAction("toggle", null)
                return START_NOT_STICKY
            }
            ACTION_MEDIA_PREV -> {
                dispatchAction("prev", null)
                return START_NOT_STICKY
            }
            ACTION_MEDIA_NEXT -> {
                dispatchAction("next", null)
                return START_NOT_STICKY
            }
            ACTION_MEDIA_CLOSE -> {
                dispatchAction("close", null)
                releaseWakeLock()
                stopForegroundCompat()
                isRunning = false
                stopSelf()
                return START_NOT_STICKY
            }
        }

        if (intent != null) {
            val t = intent.getStringExtra(EXTRA_TITLE)?.trim().orEmpty()
            if (t.isNotEmpty()) curTitle = t
            val sub = intent.getStringExtra(EXTRA_SUBTITLE)?.trim().orEmpty()
            curLive = intent.getBooleanExtra(EXTRA_LIVE, curLive)
            curPlaying = intent.getBooleanExtra(EXTRA_PLAYING, true)
            curPosMs = intent.getLongExtra(EXTRA_POS_MS, 0L).coerceAtLeast(0L)
            curDurMs = intent.getLongExtra(EXTRA_DUR_MS, 0L).coerceAtLeast(0L)
            curSubtitle = when {
                sub.isNotEmpty() -> sub
                curLive -> if (curPlaying) "直播中 · 后台听声音" else "直播已暂停"
                else -> if (curPlaying) "正在听视频 · 后台音频" else "已暂停"
            }
        }

        updateWakeLock(curPlaying)
        updateMediaSessionState()
        val notif = buildMediaNotification()

        if (!isRunning || intent?.action == ACTION_START) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIF_ID,
                        notif,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                    )
                } else {
                    startForeground(NOTIF_ID, notif)
                }
                isRunning = true
            } catch (t: Throwable) {
                Log.w(TAG, "startForeground failed: $t")
                isRunning = false
                releaseWakeLock()
                stopSelf()
            }
        } else {
            try {
                val nm = getSystemService(NotificationManager::class.java)
                nm?.notify(NOTIF_ID, notif)
            } catch (_: Throwable) {}
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        releaseWakeLock()
        try {
            mediaSession?.isActive = false
            mediaSession?.release()
        } catch (_: Throwable) {}
        mediaSession = null
        stopForegroundCompat()
        super.onDestroy()
    }

    private fun initMediaSession() {
        if (mediaSession != null) return
        val session = MediaSession(this, "SyncWatchBgAudio")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() {
                dispatchAction("play", null)
            }

            override fun onPause() {
                dispatchAction("pause", null)
            }

            override fun onSkipToPrevious() {
                dispatchAction("prev", null)
            }

            override fun onSkipToNext() {
                dispatchAction("next", null)
            }

            override fun onSeekTo(pos: Long) {
                if (!curLive && pos >= 0L) {
                    dispatchAction("seek", pos)
                }
            }

            override fun onStop() {
                dispatchAction("close", null)
            }
        })
        session.isActive = true
        mediaSession = session
    }

    private fun updateMediaSessionState() {
        val session = mediaSession ?: return
        val metaBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, curTitle)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, curSubtitle)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, if (curLive) "星辰直播" else "星辰一起看")
        if (!curLive && curDurMs > 0L) {
            metaBuilder.putLong(MediaMetadata.METADATA_KEY_DURATION, curDurMs)
        }
        largeIconBitmap?.let { bmp ->
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bmp)
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON, bmp)
        }
        session.setMetadata(metaBuilder.build())

        var actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_STOP or
            PlaybackState.ACTION_SKIP_TO_NEXT
        if (!curLive) {
            actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS or PlaybackState.ACTION_SEEK_TO
        }
        val stateCode = if (curPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        val speed = if (curPlaying) 1.0f else 0.0f
        val pos = if (curLive) PlaybackState.PLAYBACK_POSITION_UNKNOWN else curPosMs
        val pbState = PlaybackState.Builder()
            .setActions(actions)
            .setState(stateCode, pos, speed)
            .build()
        session.setPlaybackState(pbState)
    }

    private fun buildMediaNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentPi = PendingIntent.getActivity(this, 0, openIntent, piFlags)

        fun servicePi(action: String, reqCode: Int): PendingIntent {
            val i = Intent(this, MediaPlaybackService::class.java).apply { this.action = action }
            return PendingIntent.getService(this, reqCode, i, piFlags)
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val toggleIcon = if (curPlaying) {
            android.R.drawable.ic_media_pause
        } else {
            android.R.drawable.ic_media_play
        }
        val toggleLabel = if (curPlaying) "暂停" else "播放"

        builder
            .setContentTitle(curTitle)
            .setContentText(curSubtitle)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(curPlaying)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(contentPi)

        largeIconBitmap?.let { builder.setLargeIcon(it) }

        val compactIndices: IntArray
        if (curLive) {
            // 直播模式：播放/暂停 · 刷新直播流 · 关闭
            @Suppress("DEPRECATION")
            builder
                .addAction(toggleIcon, toggleLabel, servicePi(ACTION_MEDIA_TOGGLE, 101))
                .addAction(android.R.drawable.ic_popup_sync, "刷新", servicePi(ACTION_MEDIA_NEXT, 102))
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "关闭", servicePi(ACTION_MEDIA_CLOSE, 103))
            compactIndices = intArrayOf(0, 1, 2)
        } else {
            // 点播模式：快退15s · 播放/暂停 · 下一集/快进15s · 关闭
            @Suppress("DEPRECATION")
            builder
                .addAction(android.R.drawable.ic_media_previous, "快退", servicePi(ACTION_MEDIA_PREV, 100))
                .addAction(toggleIcon, toggleLabel, servicePi(ACTION_MEDIA_TOGGLE, 101))
                .addAction(android.R.drawable.ic_media_next, "快进", servicePi(ACTION_MEDIA_NEXT, 102))
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "关闭", servicePi(ACTION_MEDIA_CLOSE, 103))
            compactIndices = intArrayOf(0, 1, 2)
        }

        val style = Notification.MediaStyle()
            .setShowActionsInCompactView(*compactIndices)
        mediaSession?.sessionToken?.let { token ->
            style.setMediaSession(token)
        }
        builder.setStyle(style)
        return builder.build()
    }

    private fun dispatchAction(action: String, positionMs: Long?) {
        mainHandler.post {
            try {
                onControlAction?.invoke(action, positionMs)
            } catch (_: Throwable) {}
        }
    }

    private fun updateWakeLock(hold: Boolean) {
        if (hold) {
            try {
                if (wakeLock == null) {
                    val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                    wakeLock = pm?.newWakeLock(
                        PowerManager.PARTIAL_WAKE_LOCK,
                        "sw_app:BgMediaWakeLock",
                    )?.apply { setReferenceCounted(false) }
                }
                if (wakeLock?.isHeld == false) {
                    wakeLock?.acquire(6 * 60 * 60 * 1000L) // 最长 6 小时安全上限
                }
            } catch (_: Throwable) {}
        } else {
            releaseWakeLock()
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Throwable) {}
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {}
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            CHANNEL_ID,
            "媒体播放控制",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "听视频与后台播放时的通知栏及锁屏媒体控制器"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(ch)
    }
}
