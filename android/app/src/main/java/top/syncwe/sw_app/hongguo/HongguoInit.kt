package top.syncwe.sw_app.hongguo

import android.content.Context
import android.os.Build
import com.hongguo.api.playback.AndroidPlaybackProfile
import com.hongguo.api.service.AppSource
import com.hongguo.api.service.PlaybackDevice
import com.hongguo.api.util.Config
import java.security.SecureRandom

/**
 * 红果短剧取流核心的初始化器。
 *
 * 为什么需要：`com.hongguo.api` 这个包（Client/Signer/Stream 等）要求在使用前
 * 调一次 `Config.initialize(json, dataDir, deviceId, hardware)`，并初始化
 * 播放/推荐设备画像与持久化身份目录，否则上游按设备可信度过滤会返回空响应。
 *
 * 原项目在 HongguoApplication.onCreate() 里做这件事；sw_app 是 Flutter 应用，
 * 没有自定义 Application，所以改成惰性初始化——第一次用到红果时才读 assets、
 * 生成设备 ID，避免拖慢冷启动。
 *
 * 设备 ID：10-20 位纯数字，持久化在 SharedPreferences。红果用它做设备身份，
 * 换 ID 会被当成新设备，所以要存住不能每次随机。
 */
object HongguoInit {

    @Volatile
    private var ready = false

    /** 幂等初始化。多次调用只有第一次真正执行。 */
    @Synchronized
    fun ensure(context: Context) {
        if (ready) return
        val app = context.applicationContext

        // 设备 ID：持久化，只生成一次
        val prefs = app.getSharedPreferences("hongguo_install", Context.MODE_PRIVATE)
        val deviceId = prefs.getString("device_id", null) ?: run {
            val random = SecureRandom()
            // 16 位数字，落在 Config 要求的 [0-9]{10,20} 区间内
            val number = (random.nextLong().ushr(1) % 9_000_000_000_000_000L) +
                1_000_000_000_000_000L
            number.toString().also {
                prefs.edit().putString("device_id", it).apply()
            }
        }

        // 本机硬件标签（对齐上游 HongguoApplication，用于播放与目录请求设备画像）
        val hardware = AndroidPlaybackProfile.Hardware(
            Build.MODEL,
            Build.BRAND,
            Build.MANUFACTURER,
        )
        AndroidPlaybackProfile.setCurrentHardware(hardware)

        // 上游参数：assets/upstream.json（从红果项目原样拷贝）
        val json = app.assets.open("upstream.json")
            .bufferedReader()
            .use { it.readText() }

        // dataDir 必须是绝对路径；缓存目录给解密后的媒体用
        val dataDir = app.cacheDir.resolve("hg_media").absolutePath

        Config.initialize(json, dataDir, deviceId, hardware)
        AppSource.initializePlaybackIdentityStorage(app.noBackupFilesDir, hardware)
        PlaybackDevice.initializeRecommendationIdentityStorage(app.noBackupFilesDir, hardware)
        ready = true
    }
}
