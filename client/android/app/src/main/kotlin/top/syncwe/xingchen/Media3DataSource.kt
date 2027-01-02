package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.ParserException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo
import java.io.EOFException
import java.io.IOException
import java.net.ProtocolException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.net.InetAddress
import java.net.Socket
import javax.net.SocketFactory
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SSLException
import okhttp3.Dispatcher
import okhttp3.Protocol
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

internal class MediaResponseFailure(val category: String) : IOException(category)

private val externalMediaDomains = listOf(
    "bilibili.com", "bilivideo.com", "bilivideo.cn", "hdslb.com",
    "huya.com", "msstatic.com", "douyu.com", "douyucdn.cn", "douyucdn.com",
    "douyin.com", "douyincdn.com", "douyinvod.com"
)
private val directUserAgentDomains = listOf(
    "115cdn.net", "115cdn.com", "115.com"
)
private val mediaHeaderNames = listOf("Referer", "User-Agent", "Origin")
internal const val MEDIA3_USER_AGENT = "Xingchen/Android"

private class HighThroughputSocketFactory(
    private val delegate: SocketFactory = SocketFactory.getDefault()
) : SocketFactory() {
    private fun tune(socket: Socket): Socket = socket.apply {
        runCatching { receiveBufferSize = 512 * 1024 }
        runCatching { tcpNoDelay = true }
    }
    override fun createSocket(): Socket = tune(delegate.createSocket())
    override fun createSocket(host: String, port: Int): Socket = tune(delegate.createSocket(host, port))
    override fun createSocket(host: String, port: Int, localHost: InetAddress, localPort: Int): Socket =
        tune(delegate.createSocket(host, port, localHost, localPort))
    override fun createSocket(host: InetAddress, port: Int): Socket = tune(delegate.createSocket(host, port))
    override fun createSocket(host: InetAddress, port: Int, localHost: InetAddress, localPort: Int): Socket =
        tune(delegate.createSocket(host, port, localHost, localPort))
}

private fun validHeader(value: String) =
    value.isNotBlank() && value.length <= 4096 && value.all { it in ' '..'~' }

private fun sameOrigin(target: HttpUrl, trusted: HttpUrl?) =
    trusted != null && trusted.isHttps && target.isHttps &&
        target.host == trusted.host && target.port == trusted.port

internal class Media3RequestHeaders(
    video: HttpUrl,
    trustedOrigin: String?,
    headers: Map<*, *>?,
    private val external: Boolean
) {
    // The bridge supplies the connected room server origin independently of media metadata.
    private val trusted = trustedOrigin?.toHttpUrlOrNull()?.takeIf { !external && sameOrigin(video, it) }
    private val auth = headers?.get("Authorization") as? String
    private val safe = mediaHeaderNames.mapNotNull { name ->
        val value = headers?.entries?.singleOrNull { (it.key as? String).equals(name, true) }
            ?.value as? String ?: return@mapNotNull null
        sanitize(name, value)?.let { name to it }
    }

    private fun sanitize(name: String, value: String): String? {
        if (!validHeader(value)) return null
        if (name == "User-Agent") return value.trim()
        if (!value.startsWith("https://", ignoreCase = true) &&
            !value.startsWith("http://", ignoreCase = true)) return null
        val authority = value.substringAfter("://").takeWhile { it !in "/?#" }
        if (authority.isEmpty() || value.any { it <= ' ' || it == '\\' } || '@' in authority) return null
        val uri = value.toHttpUrlOrNull() ?: return null
        if (uri.fragment != null || uri.query != null) return null
        if (name == "Origin" && uri.encodedPath != "/") return null
        return value
    }

    private fun matchesDomain(host: String, domains: List<String>) =
        domains.any { host == it || host.endsWith(".$it") }

    fun apply(request: Request): Request {
        val target = request.url
        // scopedRequest rejects insecure hops and strips credentials before
        // external playback can reapply the allowlisted public headers.
        val scoped = Media3DataSource.scopedRequest(request, trusted, auth)
        if (sameOrigin(target, trusted) || safe.isEmpty()) return scoped
        if (external || matchesDomain(target.host, externalMediaDomains)) {
            return scoped.newBuilder().apply {
                safe.forEach { (name, value) -> header(name, value) }
            }.build()
        }
        if (matchesDomain(target.host, directUserAgentDomains)) {
            val userAgent = safe.firstOrNull { it.first == "User-Agent" }?.second ?: return scoped
            return scoped.newBuilder().header("User-Agent", userAgent).build()
        }
        return scoped
    }
}

@UnstableApi
internal object Media3DataSource {
    private val rangeStart = Regex("""bytes=(\d+)-(\d*)""", RegexOption.IGNORE_CASE)
    private val contentRange = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE)
    private val markupPreamble = Regex("""^(?:<\?xml\s.*?\?>|<!--.*?-->)\s*""", RegexOption.DOT_MATCHES_ALL)
    private val htmlDocument = Regex("""^<(?:!doctype\s+html\b|(?:[\w.-]+:)?html(?:[\s/>]|$))""")
    private val base = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .followSslRedirects(false)
        .socketFactory(HighThroughputSocketFactory())
        .build()

    private val dispatcher = Dispatcher().apply {
        maxRequestsPerHost = 8
        maxRequests = 16
    }

    internal fun segmentClient(client: OkHttpClient) = client.newBuilder()
        .protocols(listOf(Protocol.HTTP_1_1))
        .dispatcher(dispatcher)
        .build()

    // Multiple loaders can run concurrently. Only pass numeric transfer data to the main thread.
    class Metrics(private val firstByte: (Long, Long) -> Unit) : TransferListener {
        val bytes = AtomicLong()
        val networkBytes = AtomicLong()
        @Volatile var prefetch = PrefetchMode.SINGLE
        private val opened = ConcurrentHashMap<DataSource, Long>()
        private val samples = AtomicLong()
        @Volatile var retrying = false
        override fun onTransferInitializing(source: DataSource, spec: DataSpec, network: Boolean) = Unit
        override fun onTransferStart(source: DataSource, spec: DataSpec, network: Boolean) {
            if (samples.incrementAndGet() <= 6) opened[source] = System.nanoTime()
        }
        override fun onTransferEnd(source: DataSource, spec: DataSpec, network: Boolean) {
            opened.remove(source)
        }
        override fun onBytesTransferred(source: DataSource, spec: DataSpec, network: Boolean, count: Int) {
            bytes.addAndGet(count.toLong())
            retrying = false
            if (count > 0 && opened.isNotEmpty()) opened.remove(source)?.let { start ->
                firstByte(spec.position, TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start))
            }
        }
    }

    fun create(source: Media3OpenSource, headers: Media3RequestHeaders, metrics: Metrics,
               report: (Long, Int, Long) -> Unit): Media3PrefetchDataSource.Factory {
        val client = base.newBuilder()
            .addInterceptor { chain ->
                // Also covers absolute URLs in playlists, before connecting.
                if (!chain.request().url.isHttps) throw MediaResponseFailure("HTTPS")
                withoutErrorBody(chain.proceed(chain.request()))
            }
            .addNetworkInterceptor { chain ->
                // Scope credentials to the destination of each actual network request.
                val request = headers.apply(chain.request())
                val start = request.header("Range")?.let {
                    rangeStart.matchEntire(it)?.groupValues?.get(1)?.toLongOrNull()
                } ?: 0L
                val before = System.nanoTime()
                val response = chain.proceed(request)
                if (!response.isRedirect) {
                    report(start, response.code, TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - before))
                }
                try {
                    validateResponse(request, response)
                    response
                } catch (error: IOException) {
                    response.close()
                    throw error
                }
            }.build()
        return Media3PrefetchDataSource.Factory(client, metrics, source.prefetchTarget)
    }

    internal fun scopedRequest(request: Request, trusted: HttpUrl?, auth: String?): Request {
        val target = request.url
        if (!target.isHttps || target.username.isNotEmpty() || target.password.isNotEmpty()) {
            throw MediaResponseFailure("HTTPS")
        }
        val builder = request.newBuilder().header("Accept-Encoding", "identity").removeHeader("Authorization")
            .removeHeader("Cookie").removeHeader("Proxy-Authorization")
        mediaHeaderNames.forEach(builder::removeHeader)
        builder.header("User-Agent", MEDIA3_USER_AGENT)
        if (auth != null && sameOrigin(target, trusted) && validHeader(auth)) builder.header("Authorization", auth)
        return builder.build()
    }

    // Application interceptor, after redirects. Media3 otherwise buffers the full error document.
    internal fun withoutErrorBody(response: Response): Response {
        if (response.isSuccessful) return response
        response.close()
        return response.newBuilder().body(byteArrayOf().toResponseBody()).build()
    }

    internal fun validateResponse(request: Request, response: Response) {
        if (!response.isSuccessful) return
        val range = request.header("Range")?.let {
            rangeStart.matchEntire(it)?.groupValues ?: throw MediaResponseFailure("RANGE")
        }
        val start = if (range == null) 0L else range[1].toLongOrNull() ?: throw MediaResponseFailure("RANGE")
        if (request.tag(InitialRange::class.java) == null || response.code == 206) {
            val expected = request.tag(ResumeRange::class.java)
            if (expected != null) {
                val valid = if (range == null) {
                    // A fresh full GET is allowed for small or unverifiable resources only.
                    val size = response.body?.contentLength()
                    response.code == 200 && (size == -1L || size == expected.total)
                } else {
                    val end = if (range[2].isEmpty()) expected.total - 1 else range[2].toLongOrNull()
                    end == expected.end && rangeTotal(response, start, end) == expected.total
                }
                if (!valid || start != expected.start || expected.version?.matches(response) == false) {
                    throw MediaResponseFailure("RANGE")
                }
            } else if (range != null || response.code == 206) {
                val end = range?.get(2)?.takeIf { it.isNotEmpty() }?.let {
                    it.toLongOrNull() ?: throw MediaResponseFailure("RANGE")
                }
                validatePartial(response, start, end, request.tag(SingleTransfer::class.java))
            }
        }
        val type = response.header("Content-Type").orEmpty().substringBefore(';').trim().lowercase()
        if (type == "text/html" || type == "application/xhtml+xml" || type == "application/json" ||
            type == "text/json" || type.endsWith("+json")) throw MediaResponseFailure("NOT_MEDIA")
        // Let Media3 parse XML and HLS manifests. Reject mislabeled portal documents.
        if (start == 0L && request.method == "GET" && (response.code == 200 || response.code == 206)) {
            var prefix = response.peekBody(128).string()
                .trimStart { it.isWhitespace() || it == '\uFEFF' }.lowercase()
            while (true) {
                val preamble = markupPreamble.find(prefix) ?: break
                prefix = prefix.substring(preamble.value.length)
            }
            if (htmlDocument.containsMatchIn(prefix) || prefix.startsWith("{\"") || prefix.startsWith("[{\"")) {
                throw MediaResponseFailure("NOT_MEDIA")
            }
        }
        // A failed probe can leave this full GET as the first usable entity description.
        if (response.code == 200 && range == null && request.method == "GET") {
            val transfer = request.tag(SingleTransfer::class.java) ?: return
            val total = response.body?.contentLength() ?: return
            if (total > 0) transfer.entity = EntityVersion.from(response)?.let { PinnedEntity(total, it) }
        }
    }

    internal fun rangeTotal(response: Response, start: Long, end: Long, clip: Boolean = false): Long? {
        if (response.code != 206 || response.headers("Content-Range").size != 1) return null
        val parts = contentRange.matchEntire(response.header("Content-Range").orEmpty())?.groupValues
            ?: return null
        val total = parts[3].toLongOrNull() ?: return null
        val last = if (clip) minOf(end, total - 1) else end
        if (last < start || parts[1].toLongOrNull() != start || parts[2].toLongOrNull() != last || total <= last ||
            !response.header("Content-Encoding", "identity").equals("identity", true)) return null
        val length = response.body?.contentLength() ?: return null
        return total.takeIf { length == -1L || length == last - start + 1 }
    }

    private fun validatePartial(
        response: Response, start: Long, requestedEnd: Long?, transfer: SingleTransfer?
    ) {
        val parts = contentRange.matchEntire(response.headers("Content-Range").singleOrNull().orEmpty())
            ?.groupValues ?: throw MediaResponseFailure("RANGE")
        val end = parts[2].toLongOrNull() ?: throw MediaResponseFailure("RANGE")
        // Only an unpinned single stream can have an unknown total.
        val total = if (parts[3] == "*") null else parts[3].toLongOrNull() ?: throw MediaResponseFailure("RANGE")
        val last = if (total == null) requestedEnd ?: end else minOf(requestedEnd ?: Long.MAX_VALUE, total - 1)
        if (end < start || end == Long.MAX_VALUE || end != last ||
            response.code != 206 || parts[1].toLongOrNull() != start ||
            !response.header("Content-Encoding", "identity").equals("identity", true) ||
            response.header("Content-Length")?.let { it.toLongOrNull() != end - start + 1 } == true) {
            throw MediaResponseFailure("RANGE")
        }
        if (transfer != null) {
            transfer.size = end - start + 1
            if (total != null) transfer.entity = EntityVersion.from(response)?.let { PinnedEntity(total, it) }
        }
    }

    // OkHttp 4.x signals truncated fixed-length bodies as ProtocolException.
    internal fun isShortRead(error: Throwable) = error is EOFException ||
        error is ProtocolException && error.message == "unexpected end of stream"

    class RetryPolicy(private val metrics: Metrics) : DefaultLoadErrorHandlingPolicy(3) {
        override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorInfo): Long {
            val delay = retryDelay(loadErrorInfo.exception, loadErrorInfo.errorCount)
            metrics.retrying = delay != C.TIME_UNSET
            return delay
        }
    }

    private val delays = longArrayOf(500, 1500, 3500)
    internal fun errorCategory(error: IOException): String {
        val causes = generateSequence<Throwable>(error) { it.cause }.take(12).toList()
        return when {
            causes.any { it is MediaResponseFailure } -> "RESPONSE"
            causes.any { it is HttpDataSource.InvalidResponseCodeException } -> "HTTP"
            causes.any { it is ParserException } -> "PARSE"
            causes.any { it is SocketTimeoutException } -> "TIMEOUT"
            causes.any { it is UnknownHostException } -> "DNS"
            causes.any { it is SSLException } -> "TLS"
            causes.any(::isShortRead) -> "EOF"
            causes.any { it is SocketException } -> "SOCKET"
            else -> "IO"
        }
    }

    internal fun retryDelay(error: IOException, count: Int): Long {
        val delay = delays.getOrNull(count - 1) ?: return C.TIME_UNSET
        val causes = generateSequence<Throwable>(error) { it.cause }.take(12).toList()
        if (causes.any { it is MediaResponseFailure || it is ParserException || it is SSLException }) {
            return C.TIME_UNSET
        }
        val status = causes.filterIsInstance<HttpDataSource.InvalidResponseCodeException>().firstOrNull()
        if (status != null) {
            return if (status.responseCode in listOf(408, 429, 500, 502, 503, 504)) delay else C.TIME_UNSET
        }
        return if (causes.any { it is SocketTimeoutException || it is SocketException ||
                it is UnknownHostException || isShortRead(it) }) delay else C.TIME_UNSET
    }
}
