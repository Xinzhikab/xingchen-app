package top.syncwe.xingchen

import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import java.io.EOFException
import java.io.IOException
import java.io.InterruptedIOException
import java.lang.reflect.Proxy
import java.net.InetSocketAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

@UnstableApi
class Media3PrefetchDataSourceTest {
    private val original = "\"v1\""
    private val changed = "\"v2\""
    private val modified = "Wed, 21 Oct 2015 07:28:00 GMT"
    private val mib = 1024 * 1024
    private var total = 12L * mib + 57
    private val threads = Executors.newCachedThreadPool()
    private val server = server()
    private val url = endpoint(server)
    private val cancelled = AtomicInteger()
    private val truncated = AtomicBoolean()
    private val metrics = Media3DataSource.Metrics { _, _ -> }
    private val client = Media3DataSource.segmentClient(OkHttpClient.Builder()
        .eventListener(object : EventListener() {
            override fun responseFailed(call: Call, ioe: IOException) {
                if (Media3DataSource.isShortRead(ioe)) truncated.set(true)
            }
            override fun canceled(call: Call) { cancelled.incrementAndGet() }
        })
        .addInterceptor { chain -> Media3DataSource.withoutErrorBody(chain.proceed(chain.request())) }
        .addNetworkInterceptor { chain ->
            val request = chain.request()
            val response = chain.proceed(request)
            try {
                Media3DataSource.validateResponse(request, response)
                response
            } catch (e: IOException) {
                response.close()
                throw e
            }
        }.build())
    private val session = PrefetchSession(client, metrics, longArrayOf(15, 15, 15))
    private val singles = AtomicInteger()
    private val singleOffset = AtomicLong(-1)
    private val responses = ConcurrentHashMap.newKeySet<okhttp3.Response>()
    private val parts = AtomicInteger()
    private val ranges = ConcurrentLinkedQueue<Pair<Long, Long>>()
    private val badEncoding = AtomicBoolean()
    private var serve: (HttpExchange, Long, Long) -> Unit = { exchange, from, to ->
        reply(exchange, from, to)
    }

    private fun server() = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
        executor = threads
        start()
    }

    private fun endpoint(server: HttpServer) = HttpUrl.Builder().scheme("http")
        .host(server.address.hostString).port(server.address.port).build()

    init {
        server.createContext("/") { exchange ->
            try {
                if (exchange.requestHeaders.getFirst("Accept-Encoding") != "identity") badEncoding.set(true)
                val range = exchange.requestHeaders.getFirst("Range")?.substringAfter('=') ?: "-"
                val from = range.substringBefore('-').toLongOrNull() ?: 0
                val to = range.substringAfter('-').toLongOrNull() ?: -1
                ranges.add(from to to)
                if (to > from) parts.incrementAndGet()
                exchange.responseHeaders.set("ETag", original)
                serve(exchange, from, to)
            } catch (_: IOException) {
                // The client deliberately aborts in-flight bodies.
            } finally {
                exchange.close()
            }
        }
    }

    @After fun stop() {
        session.release()
        responses.forEach { it.close() }
        server.stop(0)
        threads.shutdownNow()
        client.connectionPool.evictAll()
    }

    private fun value(index: Long) = (index xor (index ushr 13) xor (index ushr 32)).toByte()

    private fun reply(exchange: HttpExchange, from: Long, to: Long, size: String = total.toString(),
                      end: Long = if (to < 0) total - 1 else minOf(to, total - 1), first: Long = from,
                      partial: Boolean = exchange.requestHeaders.containsKey("Range"),
                      afterPrefix: (() -> Unit)? = null) {
        val count = end - from + 1
        if (partial) exchange.responseHeaders.set("Content-Range", "bytes $first-$end/$size")
        exchange.sendResponseHeaders(if (partial) 206 else 200, count)
        var position = from
        val buffer = ByteArray(16384)
        if (afterPrefix != null) {
            val prefix = ByteArray(minOf(count, 128L).toInt()) { value(position + it) }
            exchange.responseBody.write(prefix)
            exchange.responseBody.flush()
            position += prefix.size
            afterPrefix()
        }
        while (position <= end) {
            val n = minOf(end - position + 1, buffer.size.toLong()).toInt()
            for (i in 0 until n) buffer[i] = value(position + i)
            exchange.responseBody.write(buffer, 0, n)
            position += n
        }
    }

    // JVM tests have no Android Uri. Use a real streaming GET at the same fallback boundary.
    private fun stream(start: Long = 0L, length: Long = -1L, variant: String? = null,
                       allowPrefetch: Boolean = true) = PrefetchStream(
        session, Request.Builder().url(url).header("Accept-Encoding", "identity").apply {
            if (variant != null) header("X-Test-Variant", variant)
        }.build().takeIf { allowPrefetch },
        start, length, { IOException() }
    ) { owner, offset ->
        singles.incrementAndGet()
        singleOffset.set(offset)
        val request = Request.Builder().url(url).header("Accept-Encoding", "identity")
        if (length >= 0) request.header("Range", "bytes=$offset-${start + length - 1}")
        else if (offset > 0L) request.header("Range", "bytes=$offset-")
        val response = owner.singleCall(client, request.build()).execute()
        responses.add(response)
        val body = requireNotNull(response.body)
        // Media3 reports the requested length for bounded opens even if the server clipped it.
        SingleReader(if (length >= 0) length else body.contentLength(), body.byteStream()::read)
    }

    @Test fun liveStreamUsesOneGetAndNeverProbesForRanges() {
        val source = Media3OpenSource(mapOf("url" to "https://live.invalid/play", "isLive" to true))
        val ranged = AtomicBoolean()
        total = 3L * mib
        serve = { exchange, from, to ->
            if (exchange.requestHeaders.containsKey("Range")) ranged.set(true)
            reply(exchange, from, to)
        }
        val live = stream(allowPrefetch = source.prefetchTarget != null)
        assertEquals(total, live.open())
        verify(live)
        assertFalse(ranged.get())
        assertEquals(1, singles.get())
        assertEquals(1, ranges.size)
        assertEquals(PrefetchMode.SINGLE, metrics.prefetch)
    }

    @Test fun terminalFailureStopsPlayerAndCancelsBothInFlightTrackRequests() {
        val entered = CountDownLatch(2)
        val finish = CountDownLatch(1)
        serve = { _, _, _ ->
            entered.countDown()
            finish.await(5, TimeUnit.SECONDS)
        }
        val operations = mutableListOf<String>()
        val player = Proxy.newProxyInstance(Player::class.java.classLoader, arrayOf(Player::class.java)) {
            _, method, _ ->
            assertEquals(2, cancelled.get())
            operations += method.name
            null
        } as Player
        val loads = (1..2).map {
            threads.submit<Boolean> {
                try {
                    stream(allowPrefetch = false).open()
                    false
                } catch (_: IOException) { true }
            }
        }
        try {
            assertTrue(entered.await(3, TimeUnit.SECONDS))
            stopMedia3Loading(player, session::release)
            assertEquals(listOf("pause", "stop", "clearMediaItems"), operations)
            assertTrue(loads.all { it.get(2, TimeUnit.SECONDS) })
            assertThrows(InterruptedIOException::class.java) { stream(allowPrefetch = false).open() }
            assertEquals(2, ranges.size)
        } finally {
            finish.countDown()
        }
    }

    private fun verify(stream: PrefetchStream, start: Long = 0L, end: Long = total) {
        val buffer = ByteArray(32781)
        assertEquals(0, stream.read(buffer, 1, 0))
        var position = start
        while (true) {
            val count = stream.read(buffer, 7, buffer.size - 7)
            if (count == -1) break
            assertTrue(count > 0)
            for (i in 0 until count) {
                if (buffer[i + 7] != value(position + i)) fail("Incorrect byte at ${position + i}")
            }
            position += count
        }
        assertEquals(end, position)
    }

    private fun eventually(condition: () -> Boolean) {
        val until = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (!condition()) {
            if (System.nanoTime() >= until) fail("Condition timed out")
            Thread.sleep(5)
        }
    }

    @Test fun fourDistinctConnectionsBoundedWindowAndSequentialBytes() {
        val ports = ConcurrentHashMap.newKeySet<Int>()
        val barrier = CountDownLatch(4)
        val active = AtomicInteger()
        val peak = AtomicInteger()
        serve = { exchange, from, to ->
            peak.accumulateAndGet(active.incrementAndGet(), ::maxOf)
            ports.add(exchange.remoteAddress.port)
            try {
                // Byte zero must pass the MIME sniff before the other three calls are scheduled.
                reply(exchange, from, to, afterPrefix = {
                    barrier.countDown()
                    barrier.await(5, TimeUnit.SECONDS)
                })
            } finally {
                active.decrementAndGet()
            }
        }
        assertEquals(listOf(Protocol.HTTP_1_1), client.protocols)
        assertEquals(8, client.dispatcher.maxRequestsPerHost)
        assertEquals(16, client.dispatcher.maxRequests)
        val source = stream()
        assertEquals(total, source.open())
        assertTrue(barrier.await(5, TimeUnit.SECONDS))
        assertTrue(ports.size >= 4)
        eventually {
            metrics.networkBytes.get() == 7L * mib && client.dispatcher.runningCallsCount() == 0
        }
        assertEquals(7, parts.get())
        assertEquals(7, synchronized(session.lock) { session.reserved })
        assertTrue(metrics.networkBytes.get() <= 8L * mib)
        verify(source)
        assertEquals(4, peak.get())
        assertEquals(0, singles.get())
        assertFalse(badEncoding.get())
        assertEquals(total, metrics.networkBytes.get())
        assertEquals(0, synchronized(session.lock) { session.reserved })
    }

    @Test fun eachStartupOffsetUsesOneRequestAndSkipsPrefetchNearKnownEnd() {
        total = 15_822_410_001L
        for (start in listOf(0L, 15_822_181_027L, 43_452_992L)) {
            val source = stream(start)
            assertEquals(total - start, source.open())
            val bytes = ByteArray(1)
            assertEquals(1, source.read(bytes, 0, 1))
            assertEquals(value(start), bytes[0])
            val end = if (total - start < 2L * mib) -1L else start + mib - 1
            assertEquals(listOf(start to end), ranges.filter { it.first == start })
            source.cancel()
        }
        assertEquals(1, singles.get())
    }

    @Test fun pinnedCuesSeekNeverSendsAnEndBeyondEof() {
        total = 1_398_714_424L
        val start = 1_398_707_560L
        serve = { exchange, from, to ->
            if (to >= total) exchange.sendResponseHeaders(200, -1)
            else reply(exchange, from, to)
        }
        val first = stream()
        assertEquals(total, first.open())
        first.cancel()
        for (length in listOf(C.LENGTH_UNSET.toLong(), 4L * mib, 128L)) {
            val tail = stream(start, length)
            val size = if (length == 128L) length else 6_864L
            assertEquals(size, tail.open())
            verify(tail, start, start + size)
            tail.cancel()
        }
        assertTrue(ranges.all { it.second < total })
        assertEquals(listOf(start to -1L, start to (total - 1), start to (start + 127)),
            ranges.filter { it.first == start })
    }

    @Test fun ignoredPinnedProbeRetriesOnlyUnboundedReadsAndValidatesTheNewResponse() {
        val start = total - 2L * mib
        val first = stream(length = 1)
        assertEquals(1L, first.open())
        first.cancel()
        for (mode in listOf("valid", "ignored", "changed", "wrongRange", "bounded")) {
            ranges.clear()
            serve = { exchange, from, to ->
                when {
                    to >= 0 || mode == "ignored" -> exchange.sendResponseHeaders(200, -1)
                    mode == "wrongRange" -> reply(exchange, from, to, first = from + 1)
                    else -> {
                        if (mode == "changed") exchange.responseHeaders.set("ETag", changed)
                        reply(exchange, from, to)
                    }
                }
            }
            val source = stream(start, if (mode == "bounded") 2L * mib else -1L)
            if (mode == "valid") {
                assertEquals(total - start, source.open())
                verify(source, start)
            } else {
                val error = assertThrows(MediaResponseFailure::class.java) { source.open() }
                assertEquals("RANGE", error.category)
            }
            source.cancel()
            val expected = mutableListOf(start to (start + mib - 1))
            if (mode != "bounded") expected.add(start to -1L)
            assertEquals(mode, expected, ranges.toList())
        }
    }

    @Test fun forwardReopenRevalidatesStrongTagWithoutRefetchingBlocksAndClipsBoundedRead() {
        val first = stream()
        assertEquals(total, first.open())
        assertEquals(1, first.read(ByteArray(1), 0, 1))
        eventually {
            metrics.networkBytes.get() == 7L * mib && client.dispatcher.runningCallsCount() == 0
        }
        val start = mib.toLong() + 17
        val length = mib.toLong() + 19
        first.cancel()
        assertEquals(7, synchronized(session.lock) { session.readyWindow?.chunks?.size })
        val before = ranges.toList()
        val condition = AtomicReference<String?>()
        val cacheControl = AtomicReference<String?>()
        serve = { exchange, from, to ->
            condition.set(exchange.requestHeaders.getFirst("If-Match"))
            cacheControl.set(exchange.requestHeaders.getFirst("Cache-Control"))
            reply(exchange, from, to)
        }
        val next = stream(start, length)
        assertEquals(length, next.open())
        verify(next, start, start + length)
        assertEquals(before + (start to start), ranges.toList())
        assertEquals(original, condition.get())
        assertEquals("no-cache, no-store", cacheControl.get())
        assertEquals(0, singles.get())
        assertTrue(synchronized(session.lock) { session.reserved <= 7 })
        next.cancel()
        assertEquals(0, synchronized(session.lock) { session.reserved })
    }

    @Test fun forwardReopenWithDifferentHeadersDoesNotUseCachedBytes() {
        val first = stream()
        first.open()
        eventually {
            metrics.networkBytes.get() == 7L * mib && client.dispatcher.runningCallsCount() == 0
        }
        first.cancel()
        assertEquals(7, synchronized(session.lock) { session.readyWindow?.chunks?.size })
        val start = mib + 19L
        serve = { exchange, from, to ->
            if (exchange.requestHeaders.getFirst("X-Test-Variant") != null) {
                exchange.responseHeaders.set("ETag", changed)
            }
            reply(exchange, from, to)
        }
        val next = stream(start, variant = "changed")
        assertThrows(MediaResponseFailure::class.java) { next.open() }
        assertEquals(listOf(start to (start + mib - 1)), ranges.filter { it.first == start })
        next.cancel()
        assertEquals(0, synchronized(session.lock) { session.reserved })
    }

    @Test fun closingFullWindowCannotBlockConcurrentNonmatchingOpen() {
        val start = total - 8192
        repeat(6) { iteration ->
            val first = stream()
            val before = metrics.networkBytes.get()
            assertEquals(total, first.open())
            eventually {
                metrics.networkBytes.get() == before + 7L * mib &&
                    client.dispatcher.runningCallsCount() == 0
            }
            assertEquals(7, synchronized(session.lock) { session.reserved })

            val reopen = stream(start)
            val ready = CountDownLatch(2)
            val go = CountDownLatch(1)
            val closing = threads.submit {
                ready.countDown()
                assertTrue(go.await(2, TimeUnit.SECONDS))
                first.cancel()
            }
            val opening = threads.submit<Long> {
                ready.countDown()
                assertTrue(go.await(2, TimeUnit.SECONDS))
                if (iteration == 0) closing.get(2, TimeUnit.SECONDS)
                reopen.open()
            }
            assertTrue(ready.await(2, TimeUnit.SECONDS))
            go.countDown()
            closing.get(2, TimeUnit.SECONDS)
            assertEquals(8192L, opening.get(3, TimeUnit.SECONDS))
            verify(reopen, start)
            reopen.cancel()
            synchronized(session.lock) {
                // If open won the race it used an independent loader. Only
                // the old retained window may still hold any reservations.
                assertEquals(session.readyWindow?.chunks?.size ?: 0, session.reserved)
                assertNull(session.owner)
                session.clearReadyWindow()
                assertEquals(0, session.reserved)
            }
        }
    }

    @Test fun sameUrlAndHeadersCannotReplayWindowAfterEntityChanges() {
        for (status in listOf(206, 412)) {
            val first = stream()
            val before = metrics.networkBytes.get()
            first.open()
            eventually {
                metrics.networkBytes.get() - before == 7L * mib && client.dispatcher.runningCallsCount() == 0
            }
            first.cancel()
            assertEquals(7, synchronized(session.lock) { session.readyWindow?.chunks?.size })
            val start = mib + 19L
            serve = { exchange, from, to ->
                if (status == 412) {
                    exchange.sendResponseHeaders(412, -1)
                } else {
                    // Origin ignores If-Match and replies with the new version instead.
                    exchange.responseHeaders.set("ETag", changed)
                    reply(exchange, from, to)
                }
            }
            val next = stream(start, 128)
            assertThrows(MediaResponseFailure::class.java) { next.open() }
            assertThrows(InterruptedIOException::class.java) { next.read(ByteArray(1), 0, 1) }
            assertNull(synchronized(session.lock) { session.readyWindow })
            assertEquals(0, synchronized(session.lock) { session.reserved })
            serve = { exchange, from, to -> reply(exchange, from, to) }
        }
        assertEquals(0, singles.get())
    }

    @Test fun cacheRevalidationRequiresExactResponseAndCancelsCleanly() {
        val first = stream()
        first.open()
        eventually {
            metrics.networkBytes.get() == 7L * mib && client.dispatcher.runningCallsCount() == 0
        }
        first.cancel()
        val entered = CountDownLatch(1)
        val unblock = CountDownLatch(1)
        serve = { exchange, _, _ ->
            entered.countDown()
            unblock.await(5, TimeUnit.SECONDS)
            exchange.sendResponseHeaders(503, -1)
        }
        val next = stream(mib + 17L, 64)
        val opening = threads.submit<IOException> {
            assertThrows(IOException::class.java) { next.open() }
        }
        assertTrue(entered.await(3, TimeUnit.SECONDS))
        next.cancel()
        assertNotNull(opening.get(2, TimeUnit.SECONDS))
        unblock.countDown()
        assertTrue(cancelled.get() > 0)
        assertNull(synchronized(session.lock) { session.readyWindow })
        assertEquals(0, synchronized(session.lock) { session.reserved })
    }

    @Test fun lastModifiedAloneCanPrefetchButCannotRetainAWindowForReopen() {
        serve = { exchange, from, to ->
            exchange.responseHeaders.remove("ETag")
            exchange.responseHeaders.set("Last-Modified", modified)
            reply(exchange, from, to)
        }
        val first = stream()
        first.open()
        eventually {
            metrics.networkBytes.get() == 7L * mib && client.dispatcher.runningCallsCount() == 0
        }
        assertEquals(PrefetchMode.FOUR, metrics.prefetch)
        first.cancel()
        assertNull(synchronized(session.lock) { session.readyWindow })
        assertEquals(0, synchronized(session.lock) { session.reserved })
        val start = mib + 17L
        val next = stream(start, 128)
        assertEquals(128L, next.open())
        verify(next, start, start + 128)
        assertEquals(listOf(start to (start + 127)), ranges.filter { it.first == start })
        assertEquals(1, singles.get())
    }

    @Test fun longPositionAndBoundedLastPart() {
        val start = 5_000_000_000L
        total = 15_800_000_000L
        val size = 2L * mib + 43
        val source = stream(start, size)
        assertEquals(size, source.open())
        verify(source, start, start + size)
        assertEquals(3, parts.get())
    }

    @Test fun closeSeekAndReleaseCancelPendingSocketsAndWakeReader() {
        val stalled = CountDownLatch(4)
        val resume = CountDownLatch(1)
        val seek = 8L * mib + 97
        serve = { exchange, from, to ->
            if (to > from && from < seek) {
                exchange.responseHeaders.set("Content-Range", "bytes $from-$to/$total")
                exchange.sendResponseHeaders(206, to - from + 1)
                exchange.responseBody.write(ByteArray(128) { value(from + it) })
                exchange.responseBody.flush()
                stalled.countDown()
                resume.await(8, TimeUnit.SECONDS)
            } else reply(exchange, from, to)
        }
        val first = stream()
        first.open()
        val prefix = ByteArray(128)
        var offset = 0
        while (offset < prefix.size) offset += first.read(prefix, offset, prefix.size - offset)
        val waiting = threads.submit<Boolean> {
            try {
                first.read(ByteArray(1), 0, 1)
                false
            } catch (_: InterruptedIOException) { true }
        }
        assertTrue(stalled.await(4, TimeUnit.SECONDS))
        first.cancel()
        assertEquals(4, cancelled.get())
        assertTrue(waiting.get(1, TimeUnit.SECONDS))
        val next = stream(seek)
        assertEquals(total - seek, next.open())
        verify(next, seek)
        assertThrows(InterruptedIOException::class.java) { first.read(ByteArray(1), 0, 1) }
        next.cancel()
        val last = stream()
        last.open()
        session.release()
        assertTrue(cancelled.get() >= 8)
        assertThrows(InterruptedIOException::class.java) { last.read(ByteArray(1), 0, 1) }
        assertThrows(InterruptedIOException::class.java) { stream().open() }
        resume.countDown()
        eventually { synchronized(session.lock) { session.reserved == 0 } }
    }

    @Test fun sessionReleaseCancelsBlockedFirstRangeBeforeOpenReturns() {
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        serve = { exchange, from, to ->
            entered.countDown()
            resume.await(5, TimeUnit.SECONDS)
            reply(exchange, from, to)
        }
        val opening = threads.submit<Boolean> {
            try {
                stream().open()
                false
            } catch (_: InterruptedIOException) { true }
        }
        assertTrue(entered.await(3, TimeUnit.SECONDS))
        session.release()
        assertEquals(1, cancelled.get())
        assertTrue(opening.get(1, TimeUnit.SECONDS))
        resume.countDown()
    }

    @Test fun currentChunkStreamsBeforeCompletionAndIndependentLoaderCannotStarve() {
        val resume = CountDownLatch(1)
        serve = { exchange, from, to ->
            if (from == 0L && to > from) {
                exchange.responseHeaders.set("Content-Range", "bytes $from-$to/$total")
                exchange.sendResponseHeaders(206, to + 1)
                exchange.responseBody.write(ByteArray(8192) { value(it.toLong()) })
                exchange.responseBody.flush()
                resume.await(5, TimeUnit.SECONDS)
            } else reply(exchange, from, to)
        }
        val source = stream()
        source.open()
        val bytes = ByteArray(1024)
        val n = threads.submit<Int> { source.read(bytes, 0, bytes.size) }.get(2, TimeUnit.SECONDS)
        assertTrue(n > 0)
        assertArrayEquals(ByteArray(n) { value(it.toLong()) }, bytes.copyOf(n))
        val other = stream(total - 93)
        assertEquals(93L, other.open())
        verify(other, total - 93)
        assertEquals(1, singles.get())
        other.cancel()
        source.cancel()
        resume.countDown()
    }

    @Test fun rateLimitHalvesParallelismThenResumesAtConsumedPosition() {
        total = 5L * mib
        val modes = ConcurrentHashMap.newKeySet<PrefetchMode>()
        val consumed = CountDownLatch(1)
        serve = { exchange, from, to ->
            if (to <= from || from == 0L) {
                reply(exchange, from, to)
            } else {
                consumed.await(4, TimeUnit.SECONDS)
                val mode = metrics.prefetch
                modes.add(mode)
                exchange.sendResponseHeaders(if (mode == PrefetchMode.TWO) 503 else 429, -1)
            }
        }
        val source = stream()
        source.open()
        val buffer = ByteArray(111)
        assertEquals(buffer.size, source.read(buffer, 0, buffer.size))
        assertArrayEquals(ByteArray(buffer.size) { value(it.toLong()) }, buffer)
        consumed.countDown()
        verify(source, buffer.size.toLong())
        assertTrue(modes.containsAll(setOf(PrefetchMode.FOUR, PrefetchMode.TWO, PrefetchMode.ONE)))
        assertEquals(PrefetchMode.LIMITED, metrics.prefetch)
        assertEquals(1, singles.get())
        assertTrue(singleOffset.get() >= buffer.size)
        // The successful head can free one slot before the first rejection arrives.
        assertTrue(parts.get() <= 4 + 1 + 2 + 1)
    }

    @Test fun closeInterruptsThrottleBackoffWithoutReopening() {
        session.delays[0] = 30_000
        serve = { exchange, from, to ->
            if (from == 0L) reply(exchange, from, to) else exchange.sendResponseHeaders(503, -1)
        }
        val source = stream()
        source.open()
        eventually { metrics.prefetch == PrefetchMode.TWO }
        val waiting = threads.submit<Boolean> {
            try {
                source.read(ByteArray(1), 0, 1)
                false
            } catch (_: InterruptedIOException) { true }
        }
        source.cancel()
        assertTrue(waiting.get(1, TimeUnit.SECONDS))
        eventually { synchronized(session.lock) { session.reserved == 0 } }
        assertEquals(0, singles.get())
    }

    @Test fun smallRangeReusesFirstBlockAndUnknownOrUnsupportedRangeUsesSingleStream() {
        for (mode in listOf(PrefetchMode.SMALL, PrefetchMode.UNKNOWN, PrefetchMode.RANGE)) {
            total = if (mode == PrefetchMode.SMALL) 45678L else 3L * mib
            serve = { exchange, from, to ->
                when (mode) {
                    PrefetchMode.UNKNOWN -> reply(exchange, from, to, "*")
                    PrefetchMode.RANGE -> reply(exchange, from, -1, partial = false)
                    else -> reply(exchange, from, to)
                }
            }
            val source = stream()
            assertEquals(total, source.open())
            assertEquals(mode, metrics.prefetch)
            verify(source)
            source.cancel()
        }
        assertEquals(2, singles.get())
        assertEquals(3, parts.get())
    }

    @Test fun truncatedShortRangeWithoutValidatorPublishesNoBytesAndCannotResume() {
        total = 64L * 1024
        for (validator in listOf(null, "W/$original")) {
            ranges.clear()
            val before = metrics.networkBytes.get()
            val closeBody = CountDownLatch(1)
            serve = { exchange, from, to ->
                if (validator == null) exchange.responseHeaders.remove("ETag")
                else exchange.responseHeaders.set("ETag", validator)
                if (from == 0L && to == mib - 1L) {
                    exchange.responseHeaders.set("Content-Range", "bytes 0-${total - 1}/$total")
                    exchange.sendResponseHeaders(206, total)
                    exchange.responseBody.write(ByteArray(4096))
                    exchange.responseBody.flush()
                    closeBody.await(5, TimeUnit.SECONDS)
                } else {
                    // A replay at the partially consumed offset would read new bytes.
                    exchange.responseHeaders.set("ETag", changed)
                    reply(exchange, from, to)
                }
            }
            val source = stream()
            assertEquals(total, source.open())
            val reading = threads.submit<MediaResponseFailure> {
                assertThrows(MediaResponseFailure::class.java) {
                    source.read(ByteArray(1024), 0, 1024)
                }
            }
            eventually { metrics.networkBytes.get() - before == 4096L }
            closeBody.countDown()
            val error = reading.get(2, TimeUnit.SECONDS)
            assertEquals("UNVERIFIED_RESUME", error.category)
            assertEquals(C.TIME_UNSET, Media3DataSource.retryDelay(error, 1))
            assertEquals(listOf(0L to (mib - 1L)), ranges.toList())
            assertEquals(0, singles.get())
            source.cancel()
            assertNull(synchronized(session.lock) { session.readyWindow })
            assertEquals(0, synchronized(session.lock) { session.reserved })
        }
    }

    @Test fun unvalidatedSingleReaderCutAfterDeliveringBytesDisablesLoaderRetry() {
        total = 64L * 1024
        serve = { exchange, from, to ->
            exchange.responseHeaders.remove("ETag")
            exchange.responseHeaders.set("Content-Range", "bytes $from-$to/$total")
            exchange.sendResponseHeaders(206, 0)
            exchange.responseBody.write(ByteArray(4096) { value(from + it) })
        }
        val start = 99L
        val requested = 8192L
        val source = stream(start, requested)
        assertEquals(requested, source.open())
        val bytes = ByteArray(1024)
        val count = source.read(bytes, 0, bytes.size)
        assertTrue(count > 0)
        assertArrayEquals(ByteArray(count) { value(start + it) }, bytes.copyOf(count))
        val error = assertThrows(MediaResponseFailure::class.java) {
            while (source.read(bytes, 0, bytes.size) > 0) { /* Drain until the cut. */ }
        }
        assertEquals("UNVERIFIED_RESUME", error.category)
        assertEquals(C.TIME_UNSET, Media3DataSource.retryDelay(error, 1))
        assertEquals(listOf(start to (start + requested - 1)), ranges.toList())
        assertEquals(1, singles.get())
        source.cancel()
    }

    @Test fun errorResponseValidatorsCannotAuthorizeSingleReaderResume() {
        for (useDate in listOf(false, true)) {
            ranges.clear()
            val broken = server()
            val delivered = CountDownLatch(1)
            val consumed = 8192
            broken.createContext("/") { exchange ->
                exchange.sendResponseHeaders(200, total)
                exchange.responseBody.write(ByteArray(consumed) { value(it.toLong()) })
                exchange.responseBody.flush()
                delivered.await(5, TimeUnit.SECONDS)
            }
            serve = { exchange, from, to ->
                if (from == 0L && to == mib - 1L) {
                    if (useDate) {
                        exchange.responseHeaders.remove("ETag")
                        exchange.responseHeaders.set("Last-Modified", modified)
                    } else {
                        exchange.responseHeaders.set("ETag", changed)
                    }
                    exchange.sendResponseHeaders(503, -1)
                } else {
                    exchange.responseHeaders.set("Location", endpoint(broken).toString())
                    exchange.sendResponseHeaders(302, -1)
                }
            }
            val source = stream()
            val buffer = ByteArray(consumed)
            try {
                assertEquals(total, source.open())
                var read = 0
                while (read < consumed) {
                    val count = source.read(buffer, read, consumed - read)
                    assertTrue(count > 0)
                    read += count
                }
                assertArrayEquals(ByteArray(consumed) { value(it.toLong()) }, buffer)
            } finally {
                broken.stop(0)
                delivered.countDown()
            }
            val error = assertThrows(MediaResponseFailure::class.java) { source.read(buffer, 0, 1) }
            assertEquals("UNVERIFIED_RESUME", error.category)
            assertEquals(C.TIME_UNSET, Media3DataSource.retryDelay(error, 1))
            assertEquals(listOf(0L to (mib - 1L), 0L to -1L), ranges.toList())
            assertNull(synchronized(session.lock) { session.pinned })
            source.cancel()
        }
    }

    @Test fun errorResponseValidatorsAreNotPublishedAsResolvedHeaders() {
        total = 64L * 1024
        for (status in listOf(503, 404)) {
            ranges.clear()
            serve = { exchange, from, to ->
                if (to >= 0) {
                    exchange.responseHeaders.set("Last-Modified", modified)
                    exchange.sendResponseHeaders(status, -1)
                } else {
                    exchange.responseHeaders.remove("ETag")
                    reply(exchange, from, to)
                }
            }
            val source = stream()
            try {
                assertEquals(total, source.open())
                assertNull(source.resolved)
                assertEquals(listOf(0L to (mib - 1L), 0L to -1L), ranges.toList())
                verify(source)
            } finally {
                source.cancel()
            }
        }
    }

    @Test fun rejectWrongStartEndTotalIgnoredRangesAndDisguisedPortals() {
        total = 3L * mib
        for (bad in 0..6) {
            serve = { exchange, from, to ->
                if (from == 0L && bad !in 5..6) reply(exchange, from, to)
                else when (bad) {
                    0 -> reply(exchange, from, to, first = from + 1)
                    1 -> reply(exchange, from, to, end = to - 1)
                    2 -> reply(exchange, from, to, (total + 1).toString())
                    3 -> reply(exchange, 0, -1, partial = false)
                    4 -> {
                        exchange.responseHeaders.set("Content-Range", "bytes $from-$to/$total")
                        exchange.sendResponseHeaders(206, 256)
                        exchange.responseBody.write(ByteArray(256))
                    }
                    else -> {
                        val bytes = (if (bad == 5) "<html>" else """{"error":1}""").toByteArray()
                        exchange.responseHeaders.set("Content-Range", "bytes $from-$to/$total")
                        exchange.sendResponseHeaders(206, 0)
                        exchange.responseBody.write(bytes)
                    }
                }
            }
            val source = stream()
            val error = assertThrows(MediaResponseFailure::class.java) {
                source.open()
                verify(source)
            }
            assertEquals(if (bad < 5) "RANGE" else "NOT_MEDIA", error.category)
            source.cancel()
        }
    }

    @Test fun fixedLengthConnectionCutResumesAtDeliveredCursor() {
        total = 3L * mib
        val broken = server()
        val resumed = AtomicLong(-1)
        val delivered = CountDownLatch(1)
        broken.createContext("/") { exchange ->
            exchange.responseHeaders.set("ETag", original)
            exchange.responseHeaders.set("Content-Range", "bytes 0-${mib - 1}/$total")
            exchange.sendResponseHeaders(206, mib.toLong())
            exchange.responseBody.write(ByteArray(8192) { value(it.toLong()) })
            exchange.responseBody.flush()
            delivered.await(5, TimeUnit.SECONDS)
        }
        serve = { exchange, from, to ->
            if (from == 0L && to > 0) {
                exchange.responseHeaders.set("Location", endpoint(broken).toString())
                exchange.sendResponseHeaders(302, -1)
            } else {
                if (from in 1L..8192L) resumed.set(from)
                reply(exchange, from, to)
            }
        }
        val source = stream()
        val bytes = ByteArray(8192)
        var used = 0
        try {
            source.open()
            while (used < bytes.size) {
                val count = source.read(bytes, used, bytes.size - used)
                assertTrue(count > 0)
                used += count
            }
            assertArrayEquals(ByteArray(bytes.size) { value(it.toLong()) }, bytes)
        } finally {
            broken.stop(0)
            delivered.countDown()
        }
        verify(source, used.toLong())
        assertTrue(truncated.get())
        assertEquals(used.toLong(), resumed.get())
        assertEquals(PrefetchMode.TWO, metrics.prefetch)
    }

    @Test fun degradedConnectionRejectsInvalidRangeOrVersionEvenAtZero() {
        total = 3L * mib
        for (bad in 0..5) {
            serve = { exchange, from, to ->
                when {
                    from == (if (bad % 2 == 0) 0L else 999L) && to - from == mib - 1L ->
                        reply(exchange, from, to)
                    to > from -> exchange.sendResponseHeaders(429, -1)
                    bad == 0 -> reply(exchange, 0, -1, partial = false)
                    else -> {
                        if (bad == 4) exchange.responseHeaders.set("ETag", changed)
                        if (bad == 5) exchange.responseHeaders.remove("ETag")
                        val begin = if (bad == 1) from + 1 else from
                        val end = if (bad == 2) total - 2 else total - 1
                        val size = if (bad == 3) total + 1 else total
                        exchange.responseHeaders.set("Content-Range", "bytes $begin-$end/$size")
                        exchange.sendResponseHeaders(206, 0)
                        exchange.responseBody.write(ByteArray(512))
                    }
                }
            }
            val source = stream(if (bad % 2 == 0) 0 else 999)
            source.open()
            assertThrows(MediaResponseFailure::class.java) { verify(source, if (bad % 2 == 0) 0 else 999) }
            source.cancel()
        }
        assertEquals(6, singles.get())
    }

    @Test fun boundedDegradedReadEndsAtRequestedByteBeyondFourGiB() {
        val start = 5_000_000_000L
        total = 15_800_000_000L
        val count = 2L * mib + 73
        val end = start + count - 1
        serve = { exchange, from, to ->
            if ((from == start && to == start + mib - 1L) || to == end &&
                exchange.requestHeaders.getFirst("Range") != null && metrics.prefetch == PrefetchMode.LIMITED) {
                reply(exchange, from, to)
            } else exchange.sendResponseHeaders(503, -1)
        }
        val source = stream(start, count)
        assertEquals(count, source.open())
        verify(source, start, start + count)
        assertEquals(1, singles.get())
    }

    @Test fun degradedChunkedEarlyEofIsRetryable() {
        total = 3L * mib
        serve = { exchange, from, to ->
            when {
                from == 123L && to - from == mib - 1L -> reply(exchange, from, to)
                to > from -> exchange.sendResponseHeaders(503, -1)
                else -> {
                    exchange.responseHeaders.set("Content-Range", "bytes $from-${total - 1}/$total")
                    exchange.sendResponseHeaders(206, 0)
                    exchange.responseBody.write(ByteArray(512))
                }
            }
        }
        val source = stream(123)
        source.open()
        val buffer = ByteArray(1024)
        val error = assertThrows(EOFException::class.java) {
            while (source.read(buffer, 0, buffer.size) > 0) { /* Drain up to EOF. */ }
        }
        assertEquals(500L, Media3DataSource.retryDelay(error, 1))
        assertEquals(1, singles.get())
    }

    @Test fun failedFirstRangeThenTruncatedFullResponseRejectsChangedEntityOnReopen() {
        val broken = server()
        val delivered = CountDownLatch(1)
        val consumed = 8192
        broken.createContext("/") { exchange ->
            exchange.responseHeaders.set("ETag", original)
            exchange.sendResponseHeaders(200, total)
            exchange.responseBody.write(ByteArray(consumed) { value(it.toLong()) })
            exchange.responseBody.flush()
            delivered.await(5, TimeUnit.SECONDS)
        }
        serve = { exchange, from, to ->
            exchange.responseHeaders.set("ETag", changed)
            when {
                from == 0L && to == mib - 1L -> exchange.sendResponseHeaders(503, -1)
                to < 0 -> {
                    exchange.responseHeaders.set("Location", endpoint(broken).toString())
                    exchange.sendResponseHeaders(302, -1)
                }
                else -> reply(exchange, from, to)
            }
        }
        val first = stream()
        val buffer = ByteArray(consumed)
        try {
            assertEquals(total, first.open())
            assertEquals(1, singles.get())
            var n = 0
            while (n < consumed) {
                val count = first.read(buffer, n, consumed - n)
                assertTrue(count > 0)
                n += count
            }
            assertArrayEquals(ByteArray(consumed) { value(it.toLong()) }, buffer)
        } finally {
            broken.stop(0)
            delivered.countDown()
        }
        val cut = assertThrows(IOException::class.java) { first.read(buffer, 0, 1) }
        assertTrue(Media3DataSource.isShortRead(cut))
        first.cancel()
        val retry = stream(consumed.toLong())
        assertThrows(MediaResponseFailure::class.java) { retry.open() }
        assertEquals(2, parts.get())
    }

    @Test fun loaderReopenAfterShortReadKeepsSessionVersion() {
        total = 3L * mib
        for (useDate in listOf(false, true)) {
            val retry = AtomicBoolean()
            val mismatch = AtomicInteger()
            serve = { exchange, from, to ->
                if (useDate) {
                    exchange.responseHeaders.remove("ETag")
                    exchange.responseHeaders.set("Last-Modified",
                        if (mismatch.get() == 1) "Thu, 22 Oct 2015 07:28:00 GMT" else modified)
                } else if (mismatch.get() == 1) {
                    exchange.responseHeaders.set("ETag", changed)
                }
                when {
                    retry.get() -> reply(exchange, from, to, (total + if (mismatch.get() == 2) 1 else 0).toString())
                    from == 0L && to == mib - 1L -> reply(exchange, from, to)
                    to > from -> exchange.sendResponseHeaders(503, -1)
                    else -> {
                        exchange.responseHeaders.set("Content-Range", "bytes $from-${total - 1}/$total")
                        exchange.sendResponseHeaders(206, 0)
                        exchange.responseBody.write(ByteArray(512) { value(it.toLong()) })
                    }
                }
            }
            val first = stream()
            first.open()
            val buffer = ByteArray(1024)
            var consumed = 0L
            assertThrows(EOFException::class.java) {
                while (true) {
                    val n = first.read(buffer, 0, buffer.size)
                    assertTrue(n > 0)
                    consumed += n
                }
            }
            assertTrue(consumed in 512L..mib + 512L)
            first.cancel()
            retry.set(true)
            for (bad in listOf(1, 2)) {
                mismatch.set(bad)
                for (length in listOf(-1L, 128L)) {
                    val reopened = stream(consumed, length)
                    try {
                        assertThrows(MediaResponseFailure::class.java) { reopened.open() }
                    } finally {
                        reopened.cancel()
                    }
                }
            }
            mismatch.set(0)
            val resumed = stream(consumed)
            assertEquals(total - consumed, resumed.open())
            verify(resumed, consumed)
            resumed.cancel()
        }
    }

    @Test fun unprobedBoundedReadClipsToValidatedEndButRejectsRealTruncation() {
        total = 5_000_000_000L
        val position = total - 73
        val requested = 1024L
        val requests = AtomicInteger()
        for (short in listOf(false, true)) {
            serve = { exchange, from, to ->
                requests.incrementAndGet()
                val expectedEnd = if (short) total - 1 else position + requested - 1
                if (from == position && to == expectedEnd) {
                    exchange.responseHeaders.set("Content-Range", "bytes $from-${total - 1}/$total")
                    exchange.sendResponseHeaders(206, 0)
                    exchange.responseBody.write(ByteArray(if (short) 72 else 73) { value(position + it) })
                } else exchange.sendResponseHeaders(400, -1)
            }
            val source = stream(position, requested)
            assertEquals(73L, source.open())
            if (short) {
                assertThrows(EOFException::class.java) { verify(source, position) }
            } else {
                verify(source, position)
                assertEquals(-1, source.read(ByteArray(1), 0, 1))
            }
            source.cancel()
        }
        assertEquals(2, requests.get())
        assertEquals(2, singles.get())
        assertEquals(73L + 72L, metrics.networkBytes.get())
    }

    @Test fun changedSegmentNeverMixesWithConsumedEntity() {
        total = 3L * mib
        val delivered = CountDownLatch(1)
        serve = { exchange, from, to ->
            if (from > 0 && to > from) {
                delivered.await(4, TimeUnit.SECONDS)
                exchange.responseHeaders.set("ETag", changed)
            }
            reply(exchange, from, to)
        }
        val source = stream()
        source.open()
        val head = ByteArray(321)
        val count = source.read(head, 0, head.size)
        assertTrue(count > 0)
        assertArrayEquals(ByteArray(count) { value(it.toLong()) }, head.copyOf(count))
        delivered.countDown()
        verify(source, count.toLong())
        assertEquals(1, singles.get())
        assertTrue(singleOffset.get() >= count)
    }

    @Test fun weakOrMissingValidatorUsesDateOrSingleConnection() {
        total = 3L * mib
        for (mode in 0..3) {
            serve = { exchange, from, to ->
                if (mode == 0) exchange.responseHeaders.remove("ETag")
                else exchange.responseHeaders.set("ETag", "W/$original")
                if (mode >= 2) {
                    val date = if (mode == 3 && from > 0 && to > from) "Thu, 22 Oct 2015 07:28:00 GMT" else modified
                    exchange.responseHeaders.set("Last-Modified", date)
                }
                reply(exchange, from, to)
            }
            val source = stream()
            source.open()
            verify(source)
            source.cancel()
            if (mode < 2) assertEquals(mode + 1, parts.get())
            if (mode == 2) assertEquals(5, parts.get())
        }
        assertEquals(3, singles.get())
    }

    @Test fun nonzeroBinaryPrefixAndXmlAreAllowedButErrorMimeIsRejected() {
        total = 3L * mib
        val start = total - 64
        for (mime in listOf("application/octet-stream", "application/xml", "text/html", "application/json")) {
            val payload = (if (mime == "application/xml") "<Segment/>" else """{"$mime""")
                .toByteArray().copyOf(64)
            serve = { exchange, from, to ->
                if (from == to) reply(exchange, from, to)
                else {
                    exchange.responseHeaders.set("Content-Type", mime)
                    exchange.responseHeaders.set("Content-Range", "bytes $from-${total - 1}/$total")
                    exchange.sendResponseHeaders(206, 64)
                    exchange.responseBody.write(payload)
                }
            }
            val source = stream(start)
            val bytes = ByteArray(64)
            if (mime == "application/octet-stream" || mime == "application/xml") {
                assertEquals(64L, source.open())
                assertEquals(64, source.read(bytes, 0, 64))
                assertArrayEquals(payload, bytes)
            } else {
                val error = assertThrows(MediaResponseFailure::class.java) { source.open() }
                assertEquals("NOT_MEDIA", error.category)
            }
            source.cancel()
        }
    }

    @Test fun hugeFailureBodyIsClosedBeforeDelegateCanBufferItAnd416Survives() {
        for (status in listOf(429, 503, 416)) {
            val sent = AtomicInteger()
            val ended = CountDownLatch(1)
            serve = { exchange, _, _ ->
                try {
                    if (status == 416) exchange.responseHeaders.set("Content-Range", "bytes */$total")
                    val buffer = ByteArray(16384)
                    exchange.sendResponseHeaders(status, 64L * mib)
                    repeat(4096) {
                        exchange.responseBody.write(buffer)
                        sent.addAndGet(buffer.size)
                        Thread.sleep(1)
                    }
                } finally {
                    ended.countDown()
                }
            }
            client.newCall(Request.Builder().url(url).build()).execute().use {
                assertEquals(status, it.code)
                assertEquals(0L, it.body!!.contentLength())
                assertEquals(-1, it.body!!.byteStream().read())
                if (status == 416) assertTrue(it.header("Content-Range") == "bytes */$total")
            }
            assertTrue(ended.await(3, TimeUnit.SECONDS))
            assertTrue(sent.get() < 8 * mib)
        }
    }

    @Test fun redirectScopesCredentialsOnEveryNetworkHop() {
        val destination = server()
        val seen = AtomicBoolean()
        val leaked = AtomicBoolean()
        val trusted = url.newBuilder().scheme("https").build()
        val restricted = listOf("Authorization", "Cookie", "Proxy-Authorization")
        try {
            serve = { exchange, _, _ ->
                seen.set(exchange.requestHeaders.containsKey(restricted.first()))
                exchange.responseHeaders.set("Location", endpoint(destination).toString())
                exchange.sendResponseHeaders(302, -1)
            }
            destination.createContext("/") { exchange ->
                leaked.set(restricted.any { exchange.requestHeaders.containsKey(it) })
                exchange.sendResponseHeaders(204, -1)
                exchange.close()
            }
            // Simulate HTTPS origins only at the policy boundary. Transport remains loopback.
            val scoped = OkHttpClient.Builder().addNetworkInterceptor { chain ->
                val wire = chain.request()
                val secure = wire.newBuilder().url(wire.url.newBuilder().scheme("https").build())
                restricted.forEach { secure.header(it, "fixture") }
                val safe = Media3DataSource.scopedRequest(secure.build(), trusted, "fixture")
                chain.proceed(safe.newBuilder().url(wire.url).build())
            }.build()
            val request = Request.Builder().url(url).build()
            scoped.newCall(request).execute().use { assertEquals(204, it.code) }
            assertTrue(seen.get())
            assertFalse(leaked.get())
            assertThrows(MediaResponseFailure::class.java) {
                Media3DataSource.scopedRequest(request, trusted, null)
            }
        } finally {
            destination.stop(0)
        }
    }
}
