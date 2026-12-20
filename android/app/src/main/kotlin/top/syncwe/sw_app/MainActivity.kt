package top.syncwe.sw_app

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Rational
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import top.syncwe.sw_app.hongguo.HongguoBridge
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val PIP_CHANNEL = "top.syncwe.sw_app/pip"
        private const val VOICE_CHANNEL = "top.syncwe.sw_app/voice_note"
        private const val DEVICE_CHANNEL = "top.syncwe.sw_app/device"
        private const val UPDATE_CHANNEL = "top.syncwe.sw_app/update"
        private const val SCREEN_SHARE_CHANNEL = "top.syncwe.sw_app/screen_share"
        private const val REQ_AUDIO = 4102
        private const val REQ_ROOM_NOTIFICATION = 4103
    }

    private var pipChannel: MethodChannel? = null
    private var voiceChannel: MethodChannel? = null
    private var screenShareChannel: MethodChannel? = null
    private var systemAudioBridge: SystemAudioBridge? = null
    private var danmakuOverlay: DanmakuOverlayManager? = null
    private var douyinSignBridge: DouyinSignBridge? = null

    private var autoPipEnabled: Boolean = false
    private var protectRoomConnection = false
    private var persistentRoomConnection = false
    private var autoPipW: Int = 16000
    private var autoPipH: Int = 9000

    private var recorder: MediaRecorder? = null
    private var recordPath: String? = null
    private var recordStartMs: Long = 0L

    private var audioPlayer: MediaPlayer? = null
    private var playingPath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val accountMessenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(accountMessenger, "top.syncwe.sw_app/accounts",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, accountMessenger.makeBackgroundTaskQueue())
            .setMethodCallHandler(LocalAccountVault(applicationContext))
        MethodChannel(accountMessenger, "top.syncwe.sw_app/share_title").setMethodCallHandler { call, result ->
            val title = call.arguments as? String
            if (call.method != "share" || title.isNullOrBlank()) {
                result.notImplemented()
            } else {
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, title)
                }
                try {
                    startActivity(Intent.createChooser(send, "分享片名"))
                    result.success(null)
                } catch (_: android.content.ActivityNotFoundException) {
                    result.error("NO_CHOOSER", "No share target", null)
                }
            }
        }
        // 红果短剧桥：搜索/详情/取流都走这个 channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HongguoBridge.CHANNEL,
        ).setMethodCallHandler(HongguoBridge(applicationContext))

        // 抖音直播弹幕签名桥（复用系统 WebView 执行 webmssdk）
        val dySign = DouyinSignBridge(applicationContext)
        douyinSignBridge = dySign
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DouyinSignBridge.CHANNEL,
        ).setMethodCallHandler(dySign)

        // Android 画中画桥
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PIP_CHANNEL,
        )
        pipChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> {
                    val ok = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    result.success(ok)
                }
                "enter" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val w = call.argument<Int>("w") ?: 16
                        val h = call.argument<Int>("h") ?: 9
                        val params = buildPipParams(w, h, autoPipEnabled)
                        val entered = enterPictureInPictureMode(params)
                        result.success(entered)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                "setAutoPip" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val w = call.argument<Int>("w") ?: 16000
                    val h = call.argument<Int>("h") ?: 9000
                    autoPipEnabled = enabled
                    if (w > 0 && h > 0) {
                        autoPipW = w
                        autoPipH = h
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        try {
                            setPictureInPictureParams(
                                buildPipParams(autoPipW, autoPipH, autoPipEnabled),
                            )
                        } catch (_: Throwable) {}
                    }
                    result.success(true)
                }
                "startBgAudio", "updateBgAudio" -> {
                    val isUpdate = call.method == "updateBgAudio"
                    val title = call.argument<String>("title") ?: ""
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                    val isLive = call.argument<Boolean>("isLive") ?: false
                    val positionMs = (call.argument<Number>("positionMs")?.toLong()) ?: 0L
                    val durationMs = (call.argument<Number>("durationMs")?.toLong()) ?: 0L
                    try {
                        val intent = Intent(this, MediaPlaybackService::class.java).apply {
                            action = if (isUpdate && MediaPlaybackService.isRunning) {
                                MediaPlaybackService.ACTION_UPDATE
                            } else {
                                MediaPlaybackService.ACTION_START
                            }
                            putExtra(MediaPlaybackService.EXTRA_TITLE, title)
                            putExtra(MediaPlaybackService.EXTRA_SUBTITLE, subtitle)
                            putExtra(MediaPlaybackService.EXTRA_PLAYING, isPlaying)
                            putExtra(MediaPlaybackService.EXTRA_LIVE, isLive)
                            putExtra(MediaPlaybackService.EXTRA_POS_MS, positionMs)
                            putExtra(MediaPlaybackService.EXTRA_DUR_MS, durationMs)
                        }
                        if (isUpdate && MediaPlaybackService.isRunning) {
                            startService(intent)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                "stopBgAudio" -> {
                    stopBgAudioService()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        MediaPlaybackService.onControlAction = { action, posMs ->
            val payload = hashMapOf<String, Any>("action" to action)
            if (posMs != null) payload["positionMs"] = posMs
            pipChannel?.invokeMethod("mediaAction", payload)
        }

        // 聊天语音条录音与播放桥
        val vCh = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VOICE_CHANNEL,
        )
        voiceChannel = vCh
        vCh.setMethodCallHandler { call, result ->
            when (call.method) {
                "startRecord" -> {
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.RECORD_AUDIO,
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!granted) {
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            REQ_AUDIO,
                        )
                        result.success(mapOf("ok" to false, "needPermission" to true))
                        return@setMethodCallHandler
                    }
                    releaseRecorder(deleteFile = true)
                    try {
                        val out = File(cacheDir, "voice_rec_${System.currentTimeMillis()}.m4a")
                        val mr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            MediaRecorder(this)
                        } else {
                            @Suppress("DEPRECATION")
                            MediaRecorder()
                        }
                        mr.setAudioSource(MediaRecorder.AudioSource.MIC)
                        mr.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                        mr.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                        mr.setAudioSamplingRate(44100)
                        mr.setAudioEncodingBitRate(64000)
                        mr.setMaxDuration(60_000)
                        mr.setOutputFile(out.absolutePath)
                        mr.prepare()
                        mr.start()
                        recorder = mr
                        recordPath = out.absolutePath
                        recordStartMs = System.currentTimeMillis()
                        result.success(mapOf("ok" to true, "path" to out.absolutePath))
                    } catch (e: Throwable) {
                        releaseRecorder(deleteFile = true)
                        result.success(mapOf("ok" to false, "error" to (e.message ?: "录音启动失败")))
                    }
                }
                "stopRecord" -> {
                    val path = recordPath
                    val dur = (System.currentTimeMillis() - recordStartMs).coerceAtLeast(0L)
                    try {
                        recorder?.stop()
                    } catch (_: Throwable) {
                        releaseRecorder(deleteFile = true)
                        result.success(mapOf("ok" to false))
                        return@setMethodCallHandler
                    }
                    releaseRecorder(deleteFile = false)
                    val f = if (path != null) File(path) else null
                    if (f != null && f.exists() && f.length() > 0L) {
                        result.success(mapOf("ok" to true, "path" to f.absolutePath, "durationMs" to dur))
                    } else {
                        result.success(mapOf("ok" to false))
                    }
                }
                "cancelRecord" -> {
                    releaseRecorder(deleteFile = true)
                    result.success(true)
                }
                "play" -> {
                    val path = call.argument<String>("path") ?: ""
                    if (path.isEmpty() || !File(path).exists()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    releasePlayer()
                    try {
                        val mp = MediaPlayer()
                        mp.setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build(),
                        )
                        mp.setDataSource(path)
                        mp.setOnCompletionListener {
                            val finished = playingPath
                            releasePlayer()
                            voiceChannel?.invokeMethod("playDone", finished)
                        }
                        mp.prepare()
                        mp.start()
                        audioPlayer = mp
                        playingPath = path
                        result.success(true)
                    } catch (_: Throwable) {
                        releasePlayer()
                        result.success(false)
                    }
                }
                "stopPlay" -> {
                    releasePlayer()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 设备信息桥：向服务端提供稳定可辨识的型号与系统版本
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setRoomProtection" -> {
                    val persistent = call.arguments == "persistent" && packageName == "top.syncwe.sw_app.smoke"
                    protectRoomConnection = call.arguments == true || persistent
                    if (!protectRoomConnection || persistent != persistentRoomConnection) {
                        RoomConnectionService.finishProtection()
                    }
                    persistentRoomConnection = persistent
                    result.success(null)
                }
                "requestRoomNotifications" -> {
                    if (packageName == "top.syncwe.sw_app.smoke" &&
                        Build.VERSION.SDK_INT >= 33 &&
                        ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED) {
                        ActivityCompat.requestPermissions(this,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_ROOM_NOTIFICATION)
                    }
                    result.success(null)
                }
                "getChatNoBackupDir" -> {
                    if (call.arguments != null) {
                        result.error("INVALID_ARGUMENT", "This method takes no arguments", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val root = applicationContext.noBackupFilesDir.canonicalFile
                        val directory = File(root, "chat_history").canonicalFile
                        check(directory.parentFile == root && directory.name == "chat_history")
                        check(directory.isDirectory || directory.mkdirs())
                        check(directory.isDirectory && directory.canWrite())
                        // Recheck after creation and never return a symlink outside no-backup.
                        check(directory.canonicalFile == directory)
                        result.success(directory.absolutePath)
                    } catch (_: Exception) {
                        result.error("CHAT_STORAGE_UNAVAILABLE", "Chat storage unavailable", null)
                    }
                }
                "getInfo" -> {
                    result.success(
                        mapOf(
                            "brand" to (Build.BRAND ?: ""),
                            "model" to (Build.MODEL ?: ""),
                            "release" to (Build.VERSION.RELEASE ?: ""),
                        ),
                    )
                }
                else -> result.notImplemented()
            }
        }

        // 应用内更新桥：读取真实版本号、调起系统安装器安装 APK、浏览器打开链接
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppVersion" -> {
                    try {
                        val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(
                                packageName,
                                PackageManager.PackageInfoFlags.of(0),
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pi.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pi.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "versionName" to (pi.versionName ?: "0.0.0"),
                                "versionCode" to code,
                            ),
                        )
                    } catch (_: Throwable) {
                        result.success(mapOf("versionName" to "0.0.0", "versionCode" to 0L))
                    }
                }
                "installApk" -> {
                    val path = call.argument<String>("path") ?: ""
                    val file = File(path)
                    if (path.isEmpty() || !file.exists()) {
                        result.success(mapOf("ok" to false, "error" to "安装包文件不存在"))
                        return@setMethodCallHandler
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                            result.success(mapOf("ok" to false, "needPermission" to true))
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            file,
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(mapOf("ok" to true))
                    } catch (e: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (e.message ?: "无法调起安装器")))
                    }
                }
                "openUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    if (url.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 屏幕共享前台服务 & 手机内部音频采集/播放桥 & 共享端悬浮弹幕提示 & 无障碍远程控制桥
        val sysAudio = SystemAudioBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        systemAudioBridge = sysAudio
        val overlay = DanmakuOverlayManager(applicationContext)
        danmakuOverlay = overlay
        val ssCh = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SCREEN_SHARE_CHANNEL,
        )
        screenShareChannel = ssCh
        RemoteInputService.onServiceStateChanged = { connected ->
            screenShareChannel?.invokeMethod("remoteServiceState", connected)
        }
        ssCh.setMethodCallHandler { call, result ->
            when (call.method) {
                "startService" -> {
                    val title = call.argument<String>("title") ?: ""
                    try {
                        val intent = Intent(this, ScreenShareService::class.java).apply {
                            action = ScreenShareService.ACTION_START
                            putExtra(ScreenShareService.EXTRA_TITLE, title)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                "stopService" -> {
                    RemoteInputService.setArmed(false)
                    sysAudio.stopCapture()
                    overlay.clear()
                    stopScreenShareService()
                    result.success(true)
                }
                "startSystemAudio" -> {
                    val trackId = call.argument<String>("trackId") ?: ""
                    result.success(sysAudio.startCapture(trackId))
                }
                "stopSystemAudio" -> {
                    sysAudio.stopCapture()
                    result.success(true)
                }
                "stopAudioPlayback" -> {
                    sysAudio.stopPlayback()
                    result.success(true)
                }
                "setAudioPlaybackMuted" -> {
                    val muted = call.argument<Boolean>("muted") ?: false
                    sysAudio.setPlaybackMuted(muted)
                    result.success(true)
                }
                "setAudioPlaybackVolume" -> {
                    val vol = (call.argument<Number>("volume")?.toFloat()) ?: 1.0f
                    sysAudio.setPlaybackVolume(vol)
                    result.success(true)
                }
                "setAudioTargetDelay" -> {
                    val delayMs = (call.argument<Number>("delayMs")?.toInt()) ?: 120
                    sysAudio.setTargetAudioDelayMs(delayMs)
                    result.success(true)
                }
                "setMicMuted" -> {
                    val muted = call.argument<Boolean>("muted") ?: false
                    sysAudio.setMicMuted(muted)
                    result.success(true)
                }
                "setMixGains" -> {
                    val mic = (call.argument<Number>("micGain")?.toFloat()) ?: 1.0f
                    val sys = (call.argument<Number>("sysGain")?.toFloat()) ?: 1.0f
                    sysAudio.setMixGains(mic, sys)
                    result.success(true)
                }
                "resetAudioMode" -> {
                    try {
                        val am = getSystemService(android.content.Context.AUDIO_SERVICE) as? android.media.AudioManager
                        am?.mode = android.media.AudioManager.MODE_NORMAL
                        @Suppress("DEPRECATION")
                        am?.isSpeakerphoneOn = false
                        volumeControlStream = android.media.AudioManager.USE_DEFAULT_STREAM_TYPE
                    } catch (_: Throwable) {}
                    result.success(true)
                }
                "setCaptureQuality" -> {
                    val trackId = call.argument<String>("trackId") ?: ""
                    val maxShortEdge = (call.argument<Number>("maxShortEdge")?.toInt()) ?: 720
                    val fps = (call.argument<Number>("fps")?.toInt()) ?: 60
                    result.success(sysAudio.setCaptureQuality(trackId, maxShortEdge, fps))
                }
                "canDrawOverlays" -> {
                    result.success(overlay.canDrawOverlays())
                }
                "openOverlaySettings" -> {
                    result.success(overlay.openOverlaySettings())
                }
                "showDanmakuOverlay" -> {
                    val sender = call.argument<String>("sender") ?: ""
                    val text = call.argument<String>("text") ?: ""
                    result.success(overlay.showDanmaku(sender, text))
                }
                "clearDanmakuOverlay" -> {
                    overlay.clear()
                    result.success(true)
                }
                "isRemoteServiceConnected" -> {
                    result.success(RemoteInputService.isConnected)
                }
                "setRemoteControlArmed" -> {
                    val armed = call.argument<Boolean>("armed") ?: false
                    RemoteInputService.setArmed(armed)
                    result.success(RemoteInputService.isConnected)
                }
                "openAccessibilitySettings" -> {
                    result.success(RemoteInputService.openAccessibilitySettings(this))
                }
                "openAppDetailsSettings" -> {
                    result.success(RemoteInputService.openAppDetailsSettings(this))
                }
                "remotePointer" -> {
                    val action = call.argument<String>("a") ?: ""
                    val nx = (call.argument<Number>("x")?.toFloat()) ?: 0f
                    val ny = (call.argument<Number>("y")?.toFloat()) ?: 0f
                    result.success(RemoteInputService.dispatchPointer(action, nx, ny))
                }
                "remoteKey" -> {
                    val key = call.argument<String>("k") ?: ""
                    result.success(RemoteInputService.dispatchKey(key))
                }
                "remoteText" -> {
                    val text = call.argument<String>("t") ?: ""
                    result.success(RemoteInputService.dispatchText(text))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun releaseRecorder(deleteFile: Boolean) {
        try {
            recorder?.reset()
        } catch (_: Throwable) {}
        try {
            recorder?.release()
        } catch (_: Throwable) {}
        recorder = null
        if (deleteFile) {
            recordPath?.let { p ->
                try {
                    File(p).delete()
                } catch (_: Throwable) {}
            }
        }
        recordPath = null
    }

    private fun releasePlayer() {
        try {
            audioPlayer?.stop()
        } catch (_: Throwable) {}
        try {
            audioPlayer?.release()
        } catch (_: Throwable) {}
        audioPlayer = null
        playingPath = null
    }

    private fun buildPipParams(w: Int, h: Int, autoEnter: Boolean): PictureInPictureParams {
        val raw = if (w > 0 && h > 0) w.toDouble() / h.toDouble() else 16.0 / 9.0
        val clamped = raw.coerceIn(0.45, 2.35)
        val ratio = Rational((clamped * 1000).toInt(), 1000)
        val b = PictureInPictureParams.Builder().setAspectRatio(ratio)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setAutoEnterEnabled(autoEnter)
            b.setSeamlessResizeEnabled(true)
        }
        return b.build()
    }

    private fun stopBgAudioService() {
        try {
            val intent = Intent(this, MediaPlaybackService::class.java).apply {
                action = MediaPlaybackService.ACTION_STOP
            }
            stopService(intent)
        } catch (_: Throwable) {}
    }

    private fun stopScreenShareService() {
        try {
            val intent = Intent(this, ScreenShareService::class.java).apply {
                action = ScreenShareService.ACTION_STOP
            }
            stopService(intent)
        } catch (_: Throwable) {}
    }

    override fun onPause() {
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (protectRoomConnection && !isFinishing && !isChangingConfigurations &&
            !inPip && (persistentRoomConnection || !MediaPlaybackService.isRunning)) {
            RoomConnectionService.beginProtection(this, persistentRoomConnection)
        }
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        RoomConnectionService.finishProtection()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipEnabled &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !isInPictureInPictureMode
        ) {
            try {
                enterPictureInPictureMode(buildPipParams(autoPipW, autoPipH, true))
            } catch (_: Throwable) {}
        }
    }

    override fun onDestroy() {
        RoomConnectionService.finishProtection()
        MediaPlaybackService.onControlAction = null
        RemoteInputService.onServiceStateChanged = null
        RemoteInputService.setArmed(false)
        screenShareChannel = null
        danmakuOverlay?.clear()
        danmakuOverlay = null
        systemAudioBridge?.release()
        systemAudioBridge = null
        douyinSignBridge?.dispose()
        douyinSignBridge = null
        stopBgAudioService()
        stopScreenShareService()
        releaseRecorder(deleteFile = true)
        releasePlayer()
        super.onDestroy()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (isInPictureInPictureMode) RoomConnectionService.finishProtection()
        pipChannel?.invokeMethod("pipChanged", isInPictureInPictureMode)
    }
}
