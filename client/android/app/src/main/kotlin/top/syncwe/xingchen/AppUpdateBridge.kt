package top.syncwe.xingchen

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

// FileProvider recommends a subclass for compatibility with OEM devices.
class UpdateFileProvider : FileProvider()

internal class AppUpdateFiles(cache: File) {
    private val directory = File(cache.canonicalFile, "updates")

    fun cacheDir(): File {
        check(directory.mkdir() || directory.isDirectory)
        check(directory == directory.canonicalFile) { "Invalid update directory" }
        return directory
    }

    fun requireFile(path: String?, extensions: Set<String>): File {
        require(!path.isNullOrBlank()) { "Missing update path" }
        val file = File(path)
        require(
            file.parentFile == cacheDir() && file == file.canonicalFile &&
                file.extension in extensions && file.isFile
        ) { "Invalid update file" }
        return file
    }

    fun sha256(path: String?, extensions: Set<String> = setOf("apk", "part")): String {
        val digest = MessageDigest.getInstance("SHA-256")
        requireFile(path, extensions).inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    fun cleanup(keepFileName: String?, now: Long = System.currentTimeMillis()) {
        val root = cacheDir()
        root.listFiles()?.forEach { file ->
            val lifetime = when (file.extension) {
                "apk" -> 7 * DAY
                "part" -> DAY
                else -> return@forEach
            }
            if (file.name != keepFileName && file.isFile && file == file.canonicalFile &&
                file.lastModified() < now - lifetime
            ) {
                file.delete()
            }
        }
    }

    private companion object {
        const val DAY = 24 * 60 * 60 * 1000L
    }
}

// Registration, cancellation and the final launch all run on the main thread.
internal class AppInstallRequests {
    private var generation = 0L

    fun begin(): Long = ++generation

    fun cancel() {
        ++generation
    }

    fun complete(request: Long, launch: () -> Unit): Boolean {
        if (request != generation) return false
        ++generation
        launch()
        return true
    }
}

internal class AppUpdateBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val files = AppUpdateFiles(activity.cacheDir)
    private val worker = Executors.newSingleThreadExecutor()
    private val installRequests = AppInstallRequests()
    private val channel = MethodChannel(messenger, "xingchen/update")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "cancelInstall" -> {
                    installRequests.cancel()
                    result.success(null)
                }
                "installApk" -> {
                    val request = installRequests.begin()
                    worker.execute {
                        val prepared = try {
                            Result.success(prepareInstall(call))
                        } catch (error: Exception) {
                            Result.failure(error)
                        }
                        activity.runOnUiThread {
                            respond(result) {
                                val started = installRequests.complete(request) {
                                    activity.startActivity(prepared.getOrThrow())
                                }
                                if (started) {
                                    result.success(null)
                                } else {
                                    result.error("INSTALL_CANCELLED", "Installation cancelled", null)
                                }
                            }
                        }
                    }
                }
                else -> worker.execute { handleBackgroundCall(call, result) }
            }
        }
    }

    private fun handleBackgroundCall(call: MethodCall, result: MethodChannel.Result) {
        respond(result) {
            when (call.method) {
                "getUpdateCacheDir" -> result.success(files.cacheDir().absolutePath)
                "sha256File" -> result.success(files.sha256(call.argument<String>("path")))
                "canRequestPackageInstalls" -> result.success(canInstall())
                "openInstallPermissionSettings" -> {
                    check(Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                    launch(result, Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.fromParts("package", activity.packageName, null),
                    ))
                }
                "openExternalUrl" -> {
                    val url = java.net.URI(call.argument<String>("url").orEmpty())
                    require(url.scheme == "https" && !url.host.isNullOrEmpty() &&
                        url.userInfo == null && url.fragment == null)
                    launch(result, Intent(Intent.ACTION_VIEW, Uri.parse(url.toASCIIString()))
                        .addCategory(Intent.CATEGORY_BROWSABLE))
                }
                "cleanupUpdates" -> {
                    files.cleanup(call.argument<String>("keepFileName"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun prepareInstall(call: MethodCall): Intent {
        check(canInstall()) { "Install permission required" }
        val path = call.argument<String>("path")
        val expected = call.argument<String>("sha256")
        require(expected != null && expected.matches(Regex("[0-9a-f]{64}")))
        val file = files.requireFile(path, setOf("apk"))
        check(files.sha256(path, setOf("apk")) == expected) { "APK checksum mismatch" }
        val manager = activity.packageManager
        val installed = manager.getPackageInfo(activity.packageName, 0)
        val candidate = manager.getPackageArchiveInfo(file.absolutePath, 0)
        val expectedVersion = call.argument<String>("version")
        val expectedBuild = call.argument<Number>("buildNumber")?.toLong()
        check(candidate != null && candidate.packageName == activity.packageName &&
            candidate.versionName == expectedVersion &&
            versionCode(candidate) == expectedBuild &&
            versionCode(candidate) > versionCode(installed)
        ) { "APK must match the declared update" }
        // Android's package installer enforces signing continuity.
        val uri = FileProvider.getUriForFile(
            activity, "${activity.packageName}.update.fileprovider", file,
        )
        val install = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val installer = manager.queryIntentActivities(
            install, PackageManager.MATCH_DEFAULT_ONLY or PackageManager.MATCH_SYSTEM_ONLY,
        ).firstOrNull { it.activityInfo.exported }?.activityInfo
            ?: error("System package installer unavailable")
        install.component = ComponentName(installer.packageName, installer.name)
        return install
    }

    fun close() {
        installRequests.cancel()
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private fun canInstall() = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
        activity.packageManager.canRequestPackageInstalls()

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()

    private fun launch(result: MethodChannel.Result, intent: Intent) {
        activity.runOnUiThread {
            respond(result) {
                activity.startActivity(intent)
                result.success(null)
            }
        }
    }

    private inline fun respond(result: MethodChannel.Result, body: () -> Unit) {
        try {
            body()
        } catch (_: Exception) {
            result.error("UPDATE_FAILED", "The Android update operation failed", null)
        }
    }
}
