package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.ParserException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo
import java.io.EOFException
import java.io.IOException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SSLException
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal class MediaResponseFailure(val category: String) : IOException(category)

@UnstableApi
internal object Media3DataSource {
    private val rangeStart = Regex("""bytes=(\d+)-\d*""", RegexOption.IGNORE_CASE)
    private val contentRange = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE)
    private val base = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .followSslRedirects(false)
        .build()

    // Multiple loaders can run concurrently. Only pass numeric transfer data to the main thread.
    class Metrics(private val firstByte: (Long, Long) -> Unit) : TransferListener {
        val bytes = AtomicLong()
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

    fun create(url: String, trustedOrigin: String?, headers: Map<*, *>?, metrics: Metrics,
               report: (Long, Int, Long) -> Unit): OkHttpDataSource.Factory {
        val initial = requireNotNull(url.toHttpUrlOrNull())
        require(initial.isHttps && initial.username.isEmpty() && initial.password.isEmpty())
        val trusted = trustedOrigin?.toHttpUrlOrNull()
        val auth = headers?.get("Authorization") as? String
        require(auth == null || sameOrigin(initial, trusted))
        val client = base.newBuilder()
            .addInterceptor { chain ->
                // Also covers absolute URLs in playlists, before connecting.
                if (!chain.request().url.isHttps) throw MediaResponseFailure("HTTPS")
                chain.proceed(chain.request())
            }
            .addNetworkInterceptor { chain ->
                // Scope credentials to the destination of each actual network request.
                val request = scopedRequest(chain.request(), trusted, auth)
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
        return OkHttpDataSource.Factory(client).setUserAgent("Xingchen/Android").setTransferListener(metrics)
    }

    private fun sameOrigin(target: HttpUrl, trusted: HttpUrl?) =
        trusted != null && trusted.isHttps && target.isHttps &&
            target.host == trusted.host && target.port == trusted.port

    internal fun scopedRequest(request: Request, trusted: HttpUrl?, auth: String?): Request {
        val target = request.url
        if (!target.isHttps || target.username.isNotEmpty() || target.password.isNotEmpty()) {
            throw MediaResponseFailure("HTTPS")
        }
        val builder = request.newBuilder().removeHeader("Authorization")
            .removeHeader("Cookie").removeHeader("Proxy-Authorization")
        if (auth != null && sameOrigin(target, trusted)) builder.header("Authorization", auth)
        return builder.build()
    }

    internal fun validateResponse(request: Request, response: Response) {
        if (!response.isSuccessful) return // Preserve status codes for Media3.
        val start = request.header("Range")?.let {
            rangeStart.matchEntire(it)?.groupValues?.get(1)?.toLongOrNull()
                ?: throw MediaResponseFailure("RANGE")
        } ?: 0L
        if (start > 0 && (response.code != 206 || !validRange(response.header("Content-Range"), start))) {
            throw MediaResponseFailure("RANGE")
        }
        val type = response.header("Content-Type").orEmpty().substringBefore(';').trim().lowercase()
        if (type == "text/html" || type == "application/xhtml+xml" || type == "application/json" ||
            type == "text/json" || type.endsWith("+json")) throw MediaResponseFailure("NOT_MEDIA")
        // Some cloud providers return a portal/error document with a generic binary MIME.
        if (response.code == 200 && request.method == "GET" &&
            (type.isEmpty() || type == "application/octet-stream" || type == "text/plain")) {
            val prefix = response.peekBody(128).string().trimStart().lowercase()
            if (prefix.startsWith("<html") || prefix.startsWith("<!doctype html") ||
                prefix.startsWith("{\"") || prefix.startsWith("[{\"")) {
                throw MediaResponseFailure("NOT_MEDIA")
            }
        }
    }

    private fun validRange(header: String?, start: Long): Boolean {
        val parts = contentRange.matchEntire(header.orEmpty())?.groupValues ?: return false
        val end = parts[2].toLongOrNull() ?: return false
        return parts[1].toLongOrNull() == start && end >= start &&
            (parts[3] == "*" || (parts[3].toLongOrNull() ?: 0L) > end)
    }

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
            causes.any { it is EOFException } -> "EOF"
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
                it is UnknownHostException || it is EOFException }) delay else C.TIME_UNSET
    }
}
