package top.syncwe.xingchen

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.media3.common.util.Log
import androidx.media3.common.util.UnstableApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.UUID
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal data class PlaybackKey(val owner: Long, val generation: Long) {
    companion object {
        fun read(args: Map<*, *>) = PlaybackKey(
            (args["ownerId"] as Number).toLong(), (args["generation"] as Number).toLong()
        )
    }
}

@UnstableApi
internal class Media3Plugin : FlutterPlugin, EventChannel.StreamHandler {
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private lateinit var album: MediaAlbumBridge
    private var sink: EventChannel.EventSink? = null
    private val views = mutableMapOf<Int, Media3PlatformView>()
    private val players = mutableMapOf<Long, Media3Session>()
    private val proxies = mutableMapOf<Long, MpvPrefetchProxy>()
    private var nextProxyId = 0L
    private val main = Handler(Looper.getMainLooper())
    private lateinit var proxyOpener: java.util.concurrent.ExecutorService

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Default ExoPlayer error logging includes nested network exceptions and URIs.
        Log.setLogLevel(Log.LOG_LEVEL_OFF)
        proxyOpener = Executors.newSingleThreadExecutor()
        val context = binding.applicationContext
        album = MediaAlbumBridge(context, binding.binaryMessenger)
        binding.platformViewRegistry.registerViewFactory(
            "xingchen/media3/view", object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): Media3PlatformView {
                    val key = PlaybackKey.read(args as Map<*, *>)
                    return Media3PlatformView(context, viewId, key) { view ->
                        if (views.remove(view.id, view)) players[key.owner]?.detach(view)
                    }.also { views[viewId] = it }
                }
            }
        )
        events = EventChannel(binding.binaryMessenger, "xingchen/media3/events")
        events.setStreamHandler(this)
        methods = MethodChannel(binding.binaryMessenger, "xingchen/media3/methods")
        methods.setMethodCallHandler { call, result ->
            try {
                if (call.method == "openMpvProxy") {
                    openProxy(call.arguments as Map<*, *>, result)
                } else if (call.method == "captureFrame") {
                    val key = PlaybackKey.read(call.arguments as Map<*, *>)
                    val session = players[key.owner]?.takeIf { it.key == key }
                    if (session == null) {
                        result.error("CAPTURE_STALE", "Playback session has changed", null)
                    } else {
                        session.captureFrame(album) { error, frame ->
                            if (error == null) result.success(frame)
                            else result.error(error, "Frame capture unavailable", null)
                        }
                    }
                } else {
                    result.success(handle(context, call))
                }
            } catch (error: OutOfMemoryError) {
                if (call.method != "captureFrame") throw error
                result.error("CAPTURE_MEMORY", "Frame capture unavailable", null)
            } catch (_: IncompatibleMedia3Tracks) {
                result.error("MEDIA3_TRACKS_INCOMPATIBLE", "Separate tracks require seekable VOD", null)
            } catch (_: Exception) {
                result.error("MEDIA3_COMMAND", "Playback command failed", null)
            } catch (_: LinkageError) {
                result.error("MEDIA3_LIBRARY", "Playback library unavailable", null)
            }
        }
    }

    private fun openProxy(args: Map<*, *>, result: MethodChannel.Result) {
        val owner = (args["owner"] as Number).toLong()
        val generation = (args["generation"] as Number).toLong()
        val id = ++nextProxyId
        val opener = proxyOpener
        opener.execute {
            val proxy = runCatching {
                val media = Media3OpenSource(args)
                requireNotNull(media.prefetchTarget)
                val headers = Media3RequestHeaders(media.video, args["trustedOrigin"] as? String,
                    args["headers"] as? Map<*, *>, args["external"] == true)
                val factory = Media3DataSource.create(media, headers, Media3DataSource.Metrics { _, _ -> }) { _, _, _ -> }
                MpvPrefetchProxy(factory) { ms ->
                    main.post {
                        if (id in proxies) sink?.success(mapOf("type" to "mpvFirstByte", "ms" to ms,
                            "id" to id, "ownerId" to owner, "generation" to generation))
                    }
                }
            }.getOrNull()
            main.post {
                if (opener.isShutdown) {
                    proxy?.close()
                } else if (proxy == null) {
                    result.success(null)
                } else {
                    proxies[id] = proxy
                    result.success(mapOf("id" to id, "url" to proxy.url))
                }
            }
        }
    }

    private fun handle(context: Context, call: MethodCall): Boolean? {
        val args = call.arguments as Map<*, *>
        when (call.method) {
            "closeMpvProxy" -> {
                proxies.remove((args["id"] as Number).toLong())?.close()
                return null
            }
            "setMpvProxySuspended" -> {
                proxies[(args["id"] as Number).toLong()]?.setSuspended(args["suspended"] == true)
                return null
            }
        }
        val key = PlaybackKey.read(args)
        val old = players[key.owner]
        fun view() = requireNotNull(views[(args["viewId"] as Number).toInt()]?.takeIf { it.key == key })
        if (call.method == "open") {
            if (old != null && old.key.generation >= key.generation) return null
            val output = view()
            val source = Media3OpenSource(args)
            players.remove(key.owner)?.release()
            val player = Media3Session(context, key, source, args) { session, event ->
                if (players[key.owner] === session) sink?.success(event)
            }
            players[key.owner] = player
            try {
                player.open(output, args)
            } catch (error: Throwable) {
                players.remove(key.owner)
                player.release()
                throw error
            }
            return null
        }
        if (old == null || old.key != key) return if (call.method == "seek") false else null
        when (call.method) {
            "seek" -> return old.seek((args["positionMs"] as Number).toLong())
            "dispose" -> players.remove(key.owner)?.release()
            "attach" -> old.attach(view())
            else -> old.command(call.method, args)
        }
        return null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
    }

    override fun onCancel(arguments: Any?) { sink = null }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
        proxyOpener.shutdownNow()
        proxies.values.forEach { it.close() }
        proxies.clear()
        val sessions = players.values.toList()
        players.clear()
        sessions.forEach { runCatching { it.release() } }
        album.close()
        views.clear()
    }
}

class AlbumFileProvider : FileProvider()

/** Only app-generated JPEGs directly within the private album may be opened. */
internal class MediaAlbumFiles(private val filesDir: File) {
    private val generatedName = Regex(
        "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.jpg"
    )
    private val displayPattern = Regex("[A-Za-z0-9][A-Za-z0-9_ -]{0,63}\\.jpg")

    fun validDisplayName(name: String): Boolean = displayPattern.matches(name)

    private fun root(): File {
        val expected = File(filesDir.canonicalFile, "watch_album")
        require(expected.canonicalFile == expected)
        return expected
    }

    fun newFrame(): File {
        val root = root()
        if (!root.isDirectory && !root.mkdirs()) throw IOException("Album unavailable")
        return File(root, "${UUID.randomUUID()}.jpg")
    }

    fun clearInterruptedWrites() {
        val directory = root()
        for (file in directory.listFiles().orEmpty()) {
            if (file.name.endsWith(".part") && generatedName.matches(file.name.removeSuffix(".part"))) {
                removePrivateFrame(file)
            }
        }
    }

    fun writeFrame(active: () -> Boolean, encode: (OutputStream) -> Boolean): File {
        requireExportActive(active)
        val target = newFrame()
        val partial = File(target.parentFile, "${target.name}.part")
        if (!partial.createNewFile()) throw IOException("Frame already exists")
        var renamed = false
        var complete = false
        try {
            val encoded = partial.outputStream().use(encode)
            if (!encoded) throw IOException("JPEG encoding failed")
            requireExportActive(active)
            if (!partial.renameTo(target)) throw IOException("JPEG rename failed")
            renamed = true
            requireExportActive(active)
            complete = true
            return target
        } finally {
            if (!complete) removePrivateFrame(if (renamed) target else partial)
        }
    }

    // Check the original basename and direct parent as well as the canonical
    // path, so aliases/traversal and symlinks within the album are rejected.
    fun frame(path: String): File? {
        val input = File(path)
        if (!input.isAbsolute || !generatedName.matches(input.name)) return null
        val root = root()
        val canonical = input.canonicalFile
        return canonical.takeIf { input.parentFile == root && it == input }
    }
}

internal fun removePrivateFrame(file: File) {
    repeat(3) {
        if (file.delete() || !file.exists()) return
    }
    throw IOException("Album file cleanup failed")
}

internal fun requireExportActive(active: () -> Boolean) {
    if (Thread.currentThread().isInterrupted || !active()) throw CancellationException()
}

internal fun copyAlbumImage(source: InputStream, output: OutputStream, active: () -> Boolean) {
    val bytes = ByteArray(64 * 1024)
    while (true) {
        requireExportActive(active)
        val count = source.read(bytes)
        if (count < 0) break
        requireExportActive(active)
        output.write(bytes, 0, count)
    }
    requireExportActive(active)
}

/** Cleanup is required on errors (including OOM) and on mid-stage cancellation. */
internal fun <T> runAlbumStage(active: () -> Boolean, rollback: () -> Unit, action: () -> T): T {
    var complete = false
    try {
        requireExportActive(active)
        val value = action()
        requireExportActive(active)
        complete = true
        return value
    } finally {
        if (!complete) rollback()
    }
}

/** A zero-row delete is only successful if the provider confirms the URI is gone. */
internal fun cleanPendingAlbumExport(
    delete: () -> Int, stillExists: () -> Boolean, attempts: Int = 3
): Boolean {
    repeat(attempts) {
        try {
            if (delete() > 0 || !stillExists()) return true
        } catch (_: OutOfMemoryError) {
            // The encoding/copy buffers have been unwound. Retry deletion.
        } catch (_: Exception) {
            // A failing provider can recover before a later attempt.
        }
    }
    return false
}

internal class MediaAlbumBridge(
    private val context: Context, messenger: BinaryMessenger
) {
    internal class Export<T : Any> {
        val cancelled = AtomicBoolean()
        val active get() = !cancelled.get()
        // Only the album worker accesses MediaStore state.
        var uri: T? = null
        var published = false
        var expiry: ScheduledFuture<*>? = null

        fun requirePublishedUri(): T {
            requireExportActive { active }
            check(published)
            return checkNotNull(uri)
        }

        fun rollback(delete: (T) -> Unit) {
            expiry?.cancel(false)
            val target = uri ?: return
            delete(target)
            uri = null
        }
    }

    private val files = MediaAlbumFiles(context.filesDir)
    private val worker = ScheduledThreadPoolExecutor(1).apply {
        removeOnCancelPolicy = true
        setExecuteExistingDelayedTasksAfterShutdownPolicy(false)
    }
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "xingchen/watch_album")
    private val resolver = context.contentResolver
    private val pending = context.getSharedPreferences("watch_album_pending", Context.MODE_PRIVATE)
    private val exports = mutableMapOf<String, Export<Uri>>()
    private val retries = mutableSetOf<Uri>()
    @Volatile private var closed = false

    init {
        submit({
            albumFailure { files.clearInterruptedWrites() }
            // Retry deletions that could not finish before a restart.
            for (raw in pending.all.keys) {
                runCatching { rollback(Uri.parse(raw)) }
            }
        }) {}
        channel.setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *>
            val exportId = (args?.get("exportId") as? String)?.takeIf {
                it.length in 1..24 && it.all { digit -> digit in '0'..'9' }
            }
            if (call.method == "shareFrame") {
                try {
                    val file = files.frame(args?.get("path") as? String ?: "")
                    require(file != null && file.isFile)
                    val uri = FileProvider.getUriForFile(context, "${context.packageName}.album.fileprovider", file)
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "image/jpeg"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    context.startActivity(Intent.createChooser(send, "分享照片").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                } catch (_: Exception) {
                    result.error("ALBUM_SHARE", "Cannot share photo", null)
                }
                return@setMethodCallHandler
            }
            if (call.method == "deleteFrame") {
                val path = args?.get("path") as? String
                if (path == null) {
                    result.error("ALBUM_ARGUMENT", "Invalid album argument", null)
                } else {
                    reply(result) {
                        val source = files.frame(path) ?: throw IllegalArgumentException()
                        removePrivateFrame(source)
                    }
                }
                return@setMethodCallHandler
            }
            if (call.method !in setOf("saveToGallery", "publishExport", "finishExport", "releaseExport", "cancelExport")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (exportId == null) {
                result.error("ALBUM_ARGUMENT", "Invalid album argument", null)
                return@setMethodCallHandler
            }
            if (call.method == "saveToGallery") {
                val path = args["path"] as? String
                val name = args["displayName"] as? String
                if (path == null || name == null || !files.validDisplayName(name) ||
                    exports.containsKey(exportId)) {
                    result.error("ALBUM_ARGUMENT", "Invalid album argument", null)
                } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    result.error("ALBUM_UNSUPPORTED", "Gallery export requires Android 10", null)
                } else {
                    val export = Export<Uri>()
                    exports[exportId] = export
                    submit({
                        runAlbumStage({ export.active }, { rollback(export) }) {
                            val source = files.frame(path)?.takeIf { it.isFile }
                                ?: throw IllegalArgumentException()
                            stageExport(export, source, name)
                            // Dart may disappear before acknowledging this export.
                            export.expiry = worker.schedule({
                                export.cancelled.set(true)
                                albumFailure { rollback(export) }
                                main.post { exports.remove(exportId, export) }
                            }, 60, TimeUnit.SECONDS)
                        }
                    }) { error ->
                        if (error != null) exports.remove(exportId, export)
                        answer(result, error)
                    }
                }
                return@setMethodCallHandler
            }
            val export = exports[exportId]
            if (export == null) {
                answer(result, if (call.method == "cancelExport") null else "ALBUM_CANCELLED")
                return@setMethodCallHandler
            }
            when (call.method) {
                "cancelExport" -> {
                    export.cancelled.set(true)
                    reply(result, onDone = { exports.remove(exportId, export) }) { rollback(export) }
                }
                "publishExport" -> reply(result) {
                    runAlbumStage({ export.active }, { rollback(export) }) {
                        val uri = checkNotNull(export.uri)
                        val values = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                        if (resolver.update(uri, values, null, null) != 1) throw IOException("Album publish failed")
                        export.published = true
                    }
                }
                "finishExport" -> reply(result) {
                    // Keep the URI, journal and expiry while this reply is in transit.
                    export.requirePublishedUri()
                }
                "releaseExport" -> reply(result, onDone = { exports.remove(exportId, export) }) {
                    runAlbumStage({ export.active }, { rollback(export) }) {
                        val uri = export.requirePublishedUri()
                        if (!pending.edit().remove(uri.toString()).commit()) throw IOException("Album acknowledgement failed")
                    }
                    export.expiry?.cancel(false)
                    export.uri = null
                }
            }
        }
    }

    private fun answer(result: MethodChannel.Result, error: String?) {
        if (error == null) result.success(null)
        else result.error(error, "Album operation unavailable", null)
    }

    private fun reply(result: MethodChannel.Result, onDone: () -> Unit = {}, action: () -> Unit) =
        submit(action) { error ->
            onDone()
            answer(result, error)
        }

    private fun submit(action: () -> Unit, finish: (String?) -> Unit) {
        try {
            worker.execute {
                val error = albumFailure(action)
                main.post { finish(error) }
            }
        } catch (_: RejectedExecutionException) {
            finish("ALBUM_CLOSED")
        } catch (_: OutOfMemoryError) {
            finish("ALBUM_MEMORY")
        }
    }

    fun writeFrame(bitmap: Bitmap, active: () -> Boolean, finish: (String?, File?) -> Unit) {
        var frame: File? = null
        var error: String? = null
        val deliver = Runnable { finish(error, frame) }
        val encode = Runnable {
            try {
                error = albumFailure {
                    frame = files.writeFrame(active) { bitmap.compress(Bitmap.CompressFormat.JPEG, 92, it) }
                }
            } finally {
                bitmap.recycle()
            }
            var posted = false
            try {
                posted = main.post(deliver)
            } catch (_: OutOfMemoryError) {
                error = "ALBUM_MEMORY"
            } catch (_: Exception) {
                error = "ALBUM_IO"
            } finally {
                if (!posted) {
                    frame?.let { discardFrame(it) }
                    frame = null
                }
            }
            if (!posted && error != null) runCatching { main.post(deliver) }
        }
        val enqueueError = try {
            worker.execute(encode)
            null
        } catch (_: RejectedExecutionException) {
            "ALBUM_CLOSED"
        } catch (_: OutOfMemoryError) {
            "ALBUM_MEMORY"
        }
        if (enqueueError != null) {
            try {
                bitmap.recycle()
            } finally {
                finish(enqueueError, null)
            }
        }
    }

    fun discardFrame(file: File): String? = albumFailure {
        try {
            removePrivateFrame(file)
        } catch (error: IOException) {
            if (!closed) worker.schedule({ albumFailure { removePrivateFrame(file) } }, 1, TimeUnit.SECONDS)
            throw error
        }
    }

    private fun stageExport(export: Export<Uri>, source: File, name: String) {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Xingchen")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = resolver.insert(collection, values) ?: throw IOException("Album insert failed")
        export.uri = uri
        if (!pending.edit().putBoolean(uri.toString(), true).commit()) throw IOException("Album journal failed")
        requireExportActive { export.active }
        (resolver.openOutputStream(uri) ?: throw IOException("Album output unavailable")).use { out ->
            source.inputStream().use { copyAlbumImage(it, out) { export.active } }
        }
    }

    private fun rollback(export: Export<Uri>) = export.rollback(::rollback)

    private fun rollback(uri: Uri) {
        val deleted = cleanPendingAlbumExport(
            delete = { resolver.delete(uri, null, null) },
            stillExists = {
                @Suppress("DEPRECATION")
                val includingPending = MediaStore.setIncludePending(uri)
                resolver.query(includingPending, arrayOf(MediaStore.Images.Media._ID), null, null, null)
                    ?.use { it.moveToFirst() } ?: true
            }
        )
        if (deleted) {
            pending.edit().remove(uri.toString()).commit()
            return
        }
        // Keep the row private and retry, including after process restart.
        // A provider can also reject the delete or the re-hide operation.
        runCatching {
            val values = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 1) }
            resolver.update(uri, values, null, null)
        }
        try {
            pending.edit().putBoolean(uri.toString(), true).commit()
        } finally {
            scheduleRetry(uri)
        }
        throw AlbumCleanupException()
    }

    private fun scheduleRetry(uri: Uri) {
        if (closed || !retries.add(uri)) return
        worker.schedule({
            retries.remove(uri)
            albumFailure { rollback(uri) }
        }, 10, TimeUnit.SECONDS)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        closed = true
        val remaining = exports.values.toList()
        exports.clear()
        remaining.forEach { it.cancelled.set(true) }
        submit({ remaining.forEach { albumFailure { rollback(it) } } }) {}
        worker.shutdown()
    }
}

internal class AlbumCleanupException : IOException()

internal fun albumFailure(action: () -> Unit): String? = try {
    action()
    null
} catch (_: AlbumCleanupException) {
    "ALBUM_CLEANUP"
} catch (_: CancellationException) {
    "ALBUM_CANCELLED"
} catch (_: IllegalArgumentException) {
    "ALBUM_PATH"
} catch (_: OutOfMemoryError) {
    "ALBUM_MEMORY"
} catch (_: Exception) {
    "ALBUM_IO"
}
