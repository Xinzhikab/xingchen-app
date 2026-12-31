package top.syncwe.xingchen

import androidx.media3.common.util.UnstableApi
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

@UnstableApi
class MpvPrefetchProxyTest {
    private val threads = Executors.newCachedThreadPool()
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
    private val origin = "http://127.0.0.1:${server.address.port}/video".toHttpUrl()
    private val ranges = ConcurrentLinkedQueue<String>()
    private val samples = ConcurrentLinkedQueue<Long>()
    private val http = OkHttpClient.Builder().retryOnConnectionFailure(false)
        .readTimeout(5, TimeUnit.SECONDS).build()
    private val upstream = http.newBuilder().addNetworkInterceptor { chain ->
        val response = chain.proceed(chain.request())
        try {
            Media3DataSource.validateResponse(chain.request(), response)
            response
        } catch (e: IOException) {
            response.close()
            throw e
        }
    }.build()
    private val factory = Media3PrefetchDataSource.Factory(upstream, Media3DataSource.Metrics { _, _ -> }, origin)
    private val proxy = MpvPrefetchProxy(factory) { samples.add(it) }
    private val local = proxy.url.toHttpUrl()
    private val mib = 1024 * 1024L
    private var total = 5 * mib + 153
    @Volatile private var tag = "\"original\""
    @Volatile private var ignoreBounded = false
    private var afterPrefix: (Long) -> Unit = {}

    init {
        server.executor = threads
        server.createContext("/video") { exchange ->
            try { respond(exchange) } catch (_: IOException) {
                // MPV interrupts requests deliberately.
            } finally { exchange.close() }
        }
        server.start()
    }

    @After fun stop() {
        proxy.close()
        server.stop(0)
        threads.shutdownNow()
        http.connectionPool.evictAll()
    }

    private fun value(pos: Long) = (pos xor (pos ushr 13) xor (pos ushr 24)).toByte()

    private fun respond(exchange: HttpExchange) {
        val range = exchange.requestHeaders.getFirst("Range")
        ranges.add(range ?: "full")
        val partial = range != null && (!ignoreBounded || range.endsWith('-'))
        val start = if (partial) range!!.substringAfter('=').substringBefore('-').toLong() else 0L
        val end = if (partial) minOf(total - 1, range!!.substringAfter('-').toLongOrNull() ?: total - 1) else total - 1
        if (partial) exchange.responseHeaders.set("Content-Range", "bytes $start-$end/$total")
        exchange.responseHeaders.set("ETag", tag)
        exchange.sendResponseHeaders(if (partial) 206 else 200, end - start + 1)
        var pos = start
        val bytes = ByteArray(16384)
        while (pos <= end) {
            val n = minOf(bytes.size.toLong(), end - pos + 1).toInt()
            for (i in 0 until n) bytes[i] = value(pos + i)
            exchange.responseBody.write(bytes, 0, n)
            if (pos == start) {
                exchange.responseBody.flush()
                afterPrefix(start)
            }
            pos += n
        }
    }

    private fun get(range: String? = null, method: String = "GET", url: String = proxy.url) =
        http.newCall(Request.Builder().url(url).method(method, null).apply {
            if (range != null) header("Range", "bytes=$range")
        }.build()).execute()

    private fun verify(range: String?, start: Long, end: Long = total - 1) {
        get(range).use { response ->
            assertEquals(if (range == null) 200 else 206, response.code)
            assertEquals("bytes", response.header("Accept-Ranges"))
            assertEquals("close", response.header("Connection"))
            assertEquals((end - start + 1).toString(), response.header("Content-Length"))
            assertEquals(if (range == null) null else "bytes $start-$end/$total", response.header("Content-Range"))
            val actual = response.body!!.bytes()
            assertArrayEquals(ByteArray((end - start + 1).toInt()) { value(start + it) }, actual)
        }
    }

    @Test fun loopbackHeadAndRanges() {
        assertEquals("127.0.0.1", local.host)
        assertTrue(Regex("/[0-9a-f]{32}/media").matches(local.encodedPath))
        get(method = "HEAD").use {
            assertEquals(200, it.code)
            assertEquals(total.toString(), it.header("Content-Length"))
            assertEquals("bytes", it.header("Accept-Ranges"))
            assertEquals(0, it.body!!.bytes().size)
        }
        assertTrue(samples.isEmpty())
        verify(null, 0)
        verify("0-1048575", 0, mib - 1)
        verify("2000000-", 2000000)
        verify("-65536", total - 65536)
        verify("${total - 81}-${total + 77}", total - 81)
        assertEquals(1, samples.size)
        assertTrue(samples.first() >= 0)
    }

    @Test fun filtersBeforeAnyOriginTrafficAndRejectsUnsatisfiableRanges() {
        for (url in listOf("http://127.0.0.1:${local.port}/wrong/media", proxy.url + "?x")) {
            get(url = url).use { assertEquals(404, it.code) }
        }
        get(method = "DELETE").use { assertEquals(405, it.code) }
        assertTrue(ranges.isEmpty())
        for (range in listOf("$total-", "99-1", "-0", "0-3,4-9")) {
            get(range).use { assertEquals(416, it.code) }
        }
        get("${total + 1}-").use { assertEquals("bytes */$total", it.header("Content-Range")) }
    }

    @Test fun largeSeekAndIgnoredBoundedProbeUseValidatedOpenEndedRequest() {
        total = 2930405836L + 3 * mib
        get(method = "HEAD").close()
        ignoreBounded = true
        verify("2930405836-", 2930405836L)
        assertTrue(ranges.contains("bytes=2930405836-"))
        tag = "\"changed\""
        get("-65536").use { assertEquals(502, it.code) }
        get("0-127").use { assertEquals(502, it.code) }
    }

    @Test fun interruptedParallelReadsYieldToNewSeekWithoutWaitingForOrigin() {
        val entered = CountDownLatch(4)
        val release = CountDownLatch(1)
        afterPrefix = { from ->
            if (from < 4 * mib) {
                entered.countDown()
                release.await(12, TimeUnit.SECONDS)
            }
        }
        try {
            get("0-").use {
                assertEquals(206, it.code)
                assertEquals(0, it.body!!.byteStream().read())
                assertTrue(entered.await(3, TimeUnit.SECONDS))
                assertEquals(PrefetchMode.FOUR, factory.metrics.prefetch)
                assertEquals(4, ranges.size)
            }
            repeat(12) { index ->
                get("${4 * mib + index}-").use {
                    assertEquals(206, it.code)
                    assertEquals(value(4 * mib + index).toInt() and 255, it.body!!.byteStream().read())
                }
            }
            verify("-65536", total - 65536)
        } finally { release.countDown() }
        verify("0-", 0)
    }

    @Test fun suspensionBlocksFetchAndCloseWakesReadersAndReleasesPort() {
        proxy.setSuspended(true)
        val result = threads.submit { verify("-65536", total - 65536) }
        Thread.sleep(120)
        assertTrue(ranges.isEmpty())
        assertFalse(result.isDone)
        proxy.setSuspended(false)
        result.get(5, TimeUnit.SECONDS)
        proxy.setSuspended(true)
        Socket(local.host, local.port).use { socket ->
            socket.soTimeout = 2000
            socket.getOutputStream().write("GET ${local.encodedPath} HTTP/1.1\r\n\r\n".toByteArray())
            proxy.close()
            proxy.close()
            try { assertEquals(-1, socket.getInputStream().read()) } catch (_: java.net.SocketException) { }
        }
        assertThrows(IOException::class.java) { Socket(local.host, local.port).close() }
        synchronized(factory.session.lock) {
            assertTrue(factory.session.released)
            assertTrue(factory.session.streams.isEmpty())
            assertNull(factory.session.owner)
            assertNull(factory.session.pinned)
        }
    }

    @Test fun suspendDuringReadLetsOnlyInflightChunksFinishThenRefills() {
        val entered = CountDownLatch(4)
        val release = CountDownLatch(1)
        afterPrefix = { from ->
            if (from < 4 * mib) {
                entered.countDown()
                release.await(8, TimeUnit.SECONDS)
            }
        }
        val result = threads.submit { verify("0-", 0) }
        try {
            assertTrue(entered.await(3, TimeUnit.SECONDS))
            proxy.setSuspended(true)
            release.countDown()
            val session = factory.session
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
            synchronized(session.lock) {
                while (session.metrics.networkBytes.get() < 4 * mib && System.nanoTime() < deadline) {
                    session.lock.wait(50)
                }
                assertEquals(4 * mib, session.metrics.networkBytes.get())
                assertEquals(4, ranges.size)
                assertFalse(result.isDone)
            }
            proxy.setSuspended(false)
            result.get(5, TimeUnit.SECONDS)
        } finally { release.countDown() }
    }

    @Test fun closingMidStreamCancelsAllChunksAndReturnsWindowBudget() {
        val entered = CountDownLatch(4)
        val release = CountDownLatch(1)
        afterPrefix = {
            entered.countDown()
            release.await(10, TimeUnit.SECONDS)
        }
        try {
            get("0-").use { response ->
                assertTrue(entered.await(3, TimeUnit.SECONDS))
                proxy.setSuspended(true)
                proxy.close()
                val session = factory.session
                val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
                synchronized(session.lock) {
                    while (session.reserved != 0 && System.nanoTime() < deadline) session.lock.wait(50)
                    assertEquals(0, session.reserved)
                    assertTrue(session.streams.isEmpty())
                    assertNull(session.owner)
                    assertNull(session.readyWindow)
                }
                assertThrows(IOException::class.java) { response.body!!.bytes() }
            }
        } finally { release.countDown() }
    }
}
