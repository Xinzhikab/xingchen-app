package top.syncwe.xingchen

import android.content.Context
import androidx.media3.common.util.Log
import androidx.media3.common.util.UnstableApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformViewFactory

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
    private var sink: EventChannel.EventSink? = null
    private val views = mutableMapOf<Int, Media3PlatformView>()
    private val players = mutableMapOf<Long, Media3Session>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Default ExoPlayer error logging includes nested network exceptions and URIs.
        Log.setLogLevel(Log.LOG_LEVEL_OFF)
        val context = binding.applicationContext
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
                result.success(handle(context, call))
            } catch (_: Exception) {
                result.error("MEDIA3_COMMAND", "Playback command failed", null)
            } catch (_: LinkageError) {
                result.error("MEDIA3_LIBRARY", "Playback library unavailable", null)
            }
        }
    }

    private fun handle(context: Context, call: MethodCall): Boolean? {
        val args = call.arguments as Map<*, *>
        val key = PlaybackKey.read(args)
        val old = players[key.owner]
        fun view() = requireNotNull(views[(args["viewId"] as Number).toInt()]?.takeIf { it.key == key })
        if (call.method == "open") {
            if (old != null && old.key.generation >= key.generation) return null
            val output = view()
            players.remove(key.owner)?.release()
            val player = Media3Session(context, key, args) { source, event ->
                if (players[key.owner] === source) sink?.success(event)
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
        val sessions = players.values.toList()
        players.clear()
        sessions.forEach { runCatching { it.release() } }
        views.clear()
    }
}
