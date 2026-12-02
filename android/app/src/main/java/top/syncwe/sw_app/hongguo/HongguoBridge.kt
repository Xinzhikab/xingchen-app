package top.syncwe.sw_app.hongguo

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.hongguo.api.core.Safeguards
import com.hongguo.api.service.Client
import com.hongguo.api.service.Stream
import com.hongguo.api.service.WebSource
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * 红果短剧的 Flutter ↔ Java 桥。
 *
 * 为什么这么设计：
 *   · 红果的取流核心（`com.hongguo.api`）是纯 Java/Kotlin，逻辑复杂且要跟着
 *     上游更新，直接复用比自己用 Dart 重写可靠得多；
 *   · 但它的调用是阻塞式的（okhttp 同步请求 + 签名计算），必须放到后台线程，
 *     否则会卡住 Flutter 的 UI 线程；
 *   · 网络请求耗时不定（几百 ms 到几秒），所以统一用线程池 + 主线程回调。
 *
 * 协议（Flutter 侧调用）：
 *   search      {query, limit}        → [{seriesId, title, cover, ...}]
 *   detail      {seriesId}            → {title, cover, episodes: [...]}
 *   play        {seriesId, episode}   → {url, name}   直链，交给播放器
 */
class HongguoBridge(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "top.syncwe.sw_app/hongguo"
    }

    /** 单线程池：红果接口有 260ms 最小间隔的防风控要求，并发请求会触发风控。 */
    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "hongguo-api").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // 第一次调用时才初始化（读 assets、生成设备 ID）
        runCatching { HongguoInit.ensure(context) }.onFailure {
            result.error("INIT_FAILED", it.message, null)
            return
        }

        when (call.method) {
            "search" -> handleSearch(call, result)
            "detail" -> handleDetail(call, result)
            "play" -> handlePlay(call, result)
            "webEpisodes" -> handleWebEpisodes(call, result)
            "webUrl" -> handleWebUrl(call, result)
            "cacheStats" -> handleCacheStats(result)
            "clearCache" -> handleClearCache(result)
            else -> result.notImplemented()
        }
    }

    private fun handleSearch(call: MethodCall, result: MethodChannel.Result) {
        val query = call.argument<String>("query")?.trim().orEmpty()
        val limit = call.argument<Int>("limit") ?: 20
        if (query.isEmpty()) {
            result.error("BAD_ARGS", "query 不能为空", null)
            return
        }
        worker.execute {
            try {
                val items = Client.search(query, limit)
                // Client.parseSearchCell 已经规范化过字段名（见 Client.java:437-450）：
                //   series_id / title / episode_cnt / cover / score / play_cnt / tags
                val out = items.mapNotNull { raw ->
                    @Suppress("UNCHECKED_CAST")
                    val m = raw as? Map<String, Any?> ?: return@mapNotNull null
                    val sid = str(m["series_id"])
                    if (sid.isEmpty()) return@mapNotNull null
                    mapOf(
                        "seriesId" to sid,
                        "title" to str(m["title"]),
                        "cover" to str(m["cover"]),
                        "episodeCount" to num(m["episode_cnt"]),
                        "score" to str(m["score"]),
                        "playCount" to num(m["play_cnt"]),
                        "hot" to str(m["hot"]),
                        "tags" to (m["tags"] ?: emptyList<Any>()),
                    )
                }
                main.post { result.success(out) }
            } catch (e: Exception) {
                main.post { result.error("SEARCH_FAILED", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun handleDetail(call: MethodCall, result: MethodChannel.Result) {
        val seriesId = call.argument<String>("seriesId")?.trim().orEmpty()
        if (seriesId.isEmpty()) {
            result.error("BAD_ARGS", "seriesId 不能为空", null)
            return
        }
        worker.execute {
            try {
                // getEpisodesBatch 返回 Object[]{out, failed}
                //   out = { seriesId -> meta }   ← meta 里没有 episodes
                //
                // 但它在内部把 parseEpisodeDetail 的**完整结果**
                // （{meta, episodes}，episodes 里带 vid）写进了 Safeguards 缓存
                // （Client.java:909）。所以调完之后从缓存读回完整结构，
                // 就能拿到每一集的 vid —— 取流要用它。
                val batch = Client.getEpisodesBatch(listOf(seriesId), 1)
                val okMap = batch.getOrNull(0)
                @Suppress("UNCHECKED_CAST")
                val out = okMap as? Map<String, Any?>
                val meta = out?.get(seriesId)
                @Suppress("UNCHECKED_CAST")
                val m = meta as? Map<String, Any?>

                // 从缓存取回 {meta, episodes}
                val cached = Safeguards.cacheGet(
                    Safeguards.cacheKey("episodes", seriesId)
                )
                @Suppress("UNCHECKED_CAST")
                val cachedMap = cached as? Map<String, Any?>
                @Suppress("UNCHECKED_CAST")
                val eps = (cachedMap?.get("episodes") as? List<Any?>).orEmpty()

                main.post {
                    if (m == null) {
                        result.error("DETAIL_EMPTY", "这部剧没有取到集数", null)
                        return@post
                    }
                    result.success(
                        mapOf(
                            "seriesId" to seriesId,
                            "title" to str(m["title"]),
                            "cover" to str(m["cover"]),
                            "abstract" to str(m["abstract"]),
                            "status" to str(m["status"]),
                            "total" to num(m["episode_cnt"]),
                            "episodes" to eps.mapIndexed { i, raw ->
                                @Suppress("UNCHECKED_CAST")
                                val e = raw as? Map<String, Any?>
                                val idx = num(e?.get("index"))
                                mapOf(
                                    "index" to (if (idx > 0) idx else i),
                                    "episode" to (if (idx > 0) idx else i + 1),
                                    "vid" to str(e?.get("vid")),
                                    "title" to str(e?.get("title")),
                                    "duration" to num(e?.get("duration")),
                                    "cover" to str(e?.get("cover")),
                                )
                            },
                        )
                    )
                }
            } catch (e: Exception) {
                main.post { result.error("DETAIL_FAILED", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    /**
     * 取流：把加密视频下载 + 解密成标准 mp4，返回本地绝对路径。
     *
     * 为什么走「下载解密成本地文件」而不是流式：
     *   · Stream.prepare 就是这个设计，它已经把解密、去加密盒、MP4 校验都做好了
     *   · 返回的是普通 mp4，libmpv 直接能播，播放页/进度条/倍速/字幕全部复用
     *   · 缺点是要等整集下完（红果单集 2-5 分钟，约 3-10 秒）
     *
     * 调用是阻塞的（下载+解密），必须放后台线程，同时通过 EventChannel
     * 或轮询把进度报给 Flutter。
     */
    private fun handlePlay(call: MethodCall, result: MethodChannel.Result) {
        val vid = call.argument<String>("vid")?.trim().orEmpty()
        val quality = call.argument<String>("quality") ?: "best"
        if (vid.isEmpty()) {
            result.error("BAD_ARGS", "vid 不能为空", null)
            return
        }
        worker.execute {
            try {
                // Stream.Progress 是 Java 接口（两个方法：update + isCancelled），
                // 不是 Kotlin 的 fun interface，所以不能直接传 lambda，
                // 必须写 object 实现。
                val progress = object : Stream.Progress {
                    override fun update(stage: String?, done: Long, total: Long) {
                        android.util.Log.d("hongguo", "prepare $stage $done/$total")
                    }

                    override fun isCancelled(): Boolean = false
                }
                val path = Stream.prepare(vid, quality, progress)
                main.post {
                    result.success(mapOf(
                        "path" to path,
                        "url" to "file://$path",
                    ))
                }
            } catch (e: Exception) {
                main.post { result.error("PLAY_FAILED", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    /**
     * 官网分集（免签）：直接从 hongguoduanju.com 的 SSR 页面抓 vid 列表。
     *
     * 为什么先用这条路：
     *   · 官网页面是服务端渲染的，`vid_list` 明文内嵌在 HTML 里，**完全免签**
     *   · 不需要 SM3/PureSign，也不需要 AES 解密
     *   · 拿到的是标准 mp4 直链，能立刻验证「红果房间 + 一起看同步」这套架子
     *
     * 局限（WebSource.java 头部注释写明）：
     *   官网改版后 SSR 不再输出 main_url，只剩 360p 预览 contentUrl，
     *   付费集下载即 404。所以这条路只适合**验证链路**和**看免费集**，
     *   要高画质/付费集还是得走 AppSource（Stream.prepare）。
     */
    private fun handleWebEpisodes(call: MethodCall, result: MethodChannel.Result) {
        val seriesId = call.argument<String>("seriesId")?.trim().orEmpty()
        if (seriesId.isEmpty()) {
            result.error("BAD_ARGS", "seriesId 不能为空", null)
            return
        }
        worker.execute {
            try {
                val w = WebSource.episodes(seriesId)
                if (w == null) {
                    main.post {
                        result.error("WEB_EMPTY", "官网没有这部剧的分集", null)
                    }
                    return@execute
                }
                @Suppress("UNCHECKED_CAST")
                val eps = (w["episodes"] as? List<Any?>).orEmpty()
                main.post {
                    result.success(
                        mapOf(
                            "seriesId" to seriesId,
                            "title" to str(w["series_title"]),
                            "cover" to str(w["cover"]),
                            "total" to num(w["total"]),
                            "webAccessible" to num(w["web_accessible_episodes"]),
                            "episodes" to eps.mapIndexed { i, raw ->
                                @Suppress("UNCHECKED_CAST")
                                val e = raw as? Map<String, Any?>
                                mapOf(
                                    "index" to (num(e?.get("vid_index")).let {
                                        if (it > 0) it - 1 else i
                                    }),
                                    "episode" to (num(e?.get("vid_index")).let {
                                        if (it > 0) it else i + 1
                                    }),
                                    "vid" to str(e?.get("vid")),
                                    "webAvailable" to (e?.get("web_available") == true),
                                )
                            },
                        )
                    )
                }
            } catch (e: Exception) {
                main.post {
                    result.error("WEB_FAILED", e.message ?: e.javaClass.simpleName, null)
                }
            }
        }
    }

    /**
     * 官网单集直链（免签）：从 /player/{sid}/{vid} 页面抓 contentUrl。
     *
     * 返回明文 mp4 地址，不需要解密。付费集可能 404（官网只给 360p 预览）。
     */
    private fun handleWebUrl(call: MethodCall, result: MethodChannel.Result) {
        val seriesId = call.argument<String>("seriesId")?.trim().orEmpty()
        val vid = call.argument<String>("vid")?.trim().orEmpty()
        if (seriesId.isEmpty() || vid.isEmpty()) {
            result.error("BAD_ARGS", "seriesId / vid 不能为空", null)
            return
        }
        worker.execute {
            try {
                val url = WebSource.playUrl(seriesId, vid)
                if (url.isNullOrEmpty()) {
                    main.post {
                        result.error("WEB_NO_URL", "官网这集没有直链（可能是付费集）", null)
                    }
                } else {
                    main.post {
                        result.success(mapOf("url" to url, "quality" to "360p"))
                    }
                }
            } catch (e: Exception) {
                main.post {
                    result.error("WEB_URL_FAILED", e.message ?: e.javaClass.simpleName, null)
                }
            }
        }
    }

    private fun handleCacheStats(result: MethodChannel.Result) {
        worker.execute {
            try {
                val dir = File(context.applicationContext.cacheDir, "hg_media/stream-cache")
                var bytes = 0L
                var count = 0
                if (dir.isDirectory) {
                    dir.listFiles()?.forEach { f ->
                        if (f.isFile && (f.name.endsWith(".play.mp4") || f.name.endsWith(".tmp"))) {
                            bytes += f.length()
                            count++
                        }
                    }
                }
                main.post { result.success(mapOf("bytes" to bytes, "count" to count)) }
            } catch (e: Exception) {
                main.post { result.error("CACHE_STATS_FAILED", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun handleClearCache(result: MethodChannel.Result) {
        worker.execute {
            try {
                val dir = File(context.applicationContext.cacheDir, "hg_media/stream-cache")
                var removed = 0
                var freedBytes = 0L
                if (dir.isDirectory) {
                    dir.listFiles()?.forEach { f ->
                        if (f.isFile && (f.name.endsWith(".play.mp4") || f.name.endsWith(".tmp"))) {
                            val len = f.length()
                            if (f.delete()) {
                                removed++
                                freedBytes += len
                            }
                        }
                    }
                }
                runCatching { Stream.pruneCache() }
                main.post { result.success(mapOf("removed" to removed, "freedBytes" to freedBytes)) }
            } catch (e: Exception) {
                main.post { result.error("CLEAR_CACHE_FAILED", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun str(v: Any?): String = when (v) {
        null -> ""
        is String -> v
        else -> v.toString()
    }

    private fun num(v: Any?): Int = when (v) {
        is Number -> v.toInt()
        is String -> v.toIntOrNull() ?: 0
        else -> 0
    }
}
