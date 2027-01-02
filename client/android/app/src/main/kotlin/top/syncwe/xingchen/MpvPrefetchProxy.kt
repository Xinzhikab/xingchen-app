package top.syncwe.xingchen

import androidx.media3.common.util.UnstableApi
import java.io.Closeable
import java.io.IOException
import java.io.InterruptedIOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import okhttp3.Call
import okhttp3.Request
import okhttp3.Response

/** One private, immutable VOD resource. No client request headers reach the origin. */
@UnstableApi
internal class MpvPrefetchProxy(
    private val factory: Media3PrefetchDataSource.Factory,
    private val firstByte: (Long) -> Unit
) : Closeable {
    private val session = factory.session
    private val lock = session.lock
    private val request = Request.Builder().url(requireNotNull(factory.initial))
        .header("User-Agent", MEDIA3_USER_AGENT).header("Accept-Encoding", "identity").build()
    private val path = "/" + ByteArray(16).also { SecureRandom().nextBytes(it) }
        .joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') } + "/media"
    private val workers = ThreadPoolExecutor(4, 4, 0, TimeUnit.SECONDS, ArrayBlockingQueue(8))
    private val clients = mutableSetOf<Client>()
    private val reported = AtomicBoolean()
    private var serial = 0L
    private var latestGet = 0L
    private var active: Client? = null
    private var size: Long? = null
    private val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    private val acceptor = Thread({ accept() }, "mpv-loopback")
    val url = "http://127.0.0.1:${server.localPort}$path"

    init {
        try {
            session.warmMpv(request)
            acceptor.start()
        } catch (error: Throwable) {
            close()
            throw error
        }
    }

    private fun accept() {
        while (!server.isClosed) {
            val socket = try { server.accept() } catch (_: IOException) {
                close()
                return
            }
            synchronized(lock) {
                if (session.released) {
                    runCatching { socket.close() }
                    return
                }
                val client = Client(socket, ++serial)
                clients.add(client)
                // Only this thread enqueues and shutdown shares the lock. Retain the latest seek.
                if (workers.queue.remainingCapacity() == 0) {
                    (workers.queue.poll() as? Client)?.cancel()
                }
                workers.execute(client)
            }
        }
    }

    fun setSuspended(value: Boolean) = synchronized(lock) {
        session.suspended = value
        lock.notifyAll()
    }

    override fun close() {
        synchronized(lock) {
            if (session.released) return
            runCatching { server.close() }
            factory.release()
            clients.toList().forEach { it.cancel() }
            workers.shutdownNow()
            lock.notifyAll()
        }
        // A blocked accept can keep the listening descriptor alive until it unwinds.
        // Never join under the session lock or from the accept thread itself.
        if (Thread.currentThread() !== acceptor) {
            try { acceptor.join(100) } catch (_: InterruptedException) { Thread.currentThread().interrupt() }
        }
    }

    private inner class Client(private val socket: Socket, private val order: Long) : Runnable {
        private var stream: PrefetchStream? = null
        private var probe: Call? = null
        private var single: Response? = null // Only the worker closes a busy response body.
        private var committed = false

        fun cancel() = synchronized(lock) {
            if (clients.remove(this)) {
                if (active === this) active = null
                runCatching { socket.close() }
                probe?.cancel()
                stream?.cancel()
                lock.notifyAll()
            }
        }

        override fun run() {
            try {
                socket.soTimeout = 5000
                val input = socket.getInputStream().buffered()
                val raw = StringBuilder()
                while (!raw.endsWith("\r\n\r\n")) {
                    if (raw.length >= 16384) return reply("431 Request Header Fields Too Large")
                    val byte = input.read()
                    if (byte == -1) return
                    raw.append(byte.toChar())
                }
                val lines = raw.toString().split("\r\n")
                val line = lines.first().split(' ')
                if (line.size != 3 || line[1] != path) return reply("404 Not Found")
                val head = line[0] == "HEAD"
                if (!head && line[0] != "GET") return reply("405 Method Not Allowed", extra = "Allow: GET, HEAD\r\n")
                val ranges = lines.drop(1).filter { it.substringBefore(':').equals("Range", true) }
                val range = ranges.singleOrNull()?.let { RANGE.matchEntire(it.substringAfter(':').trim()) }
                if (ranges.isNotEmpty() && range == null) return reply("416 Range Not Satisfiable")
                serve(head, range)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            } catch (_: Exception) {
                // A seek usually closes the socket during a write. Never log the request or exception.
                if (!committed) runCatching { reply("502 Bad Gateway") }
            } finally {
                cancel()
                single?.close()
            }
        }

        private fun awaitResume() {
            while (session.suspended && this in clients) lock.wait()
            if (this !in clients) throw InterruptedIOException()
        }

        private fun serve(head: Boolean, range: MatchResult?) {
            val started = System.nanoTime()
            val from = range?.groupValues?.get(1)
            val to = range?.groupValues?.get(2)
            if (from == "" && to.isNullOrEmpty()) return reply("416 Range Not Satisfiable")
            var total = synchronized(lock) {
                awaitResume()
                // Reuse the warmup's metadata for HEAD and ranges that need
                // the total length before opening a reader.
                while (size == null && session.pinned == null &&
                    session.mpvRanges?.openingHead == true &&
                    (head || range != null && (from != "0" || to != ""))) {
                    lock.wait()
                    awaitResume()
                }
                size ?: session.pinned?.total
            }
            // The usual bytes=0- obtains its length from the first live MiB without a probe.
            if (total == null && (head || range != null && (from != "0" || to != ""))) {
                total = probeLength()
            }
            val start = when {
                range == null -> 0L
                from == "" -> (total!! - (to?.toLongOrNull() ?: 0L)).coerceAtLeast(0)
                else -> from?.toLongOrNull() ?: Long.MAX_VALUE
            }
            val end = if (from == "" || to.isNullOrEmpty()) null else to.toLongOrNull() ?: Long.MAX_VALUE
            if (total != null && (start >= total || end != null && end < start)) {
                return reply("416 Range Not Satisfiable", extra = "Content-Range: bytes */$total\r\n")
            }
            val length = if (end == null) -1L else minOf(end, total!! - 1) - start + 1
            if (head) return headers(range != null, start, length, total!!)
            val source = synchronized(lock) {
                awaitResume()
                val requestedBytes = if (length >= 0) length else total?.minus(start)
                if (requestedBytes == null || requestedBytes !in 1L..PART.toLong()) {
                    // Workers can parse out of order. Only streaming GETs
                    // supersede an earlier playback request.
                    if (order <= latestGet) return
                    latestGet = order
                    active?.cancel()
                    active = this
                }
                PrefetchStream(session, request, start, length, { IOException() }) { owner, offset ->
                    val builder = request.newBuilder()
                    if (length >= 0) builder.header("Range", "bytes=$offset-${start + length - 1}")
                    else if (offset > 0) builder.header("Range", "bytes=$offset-")
                    val response = owner.singleCall(factory.client, builder.build()).execute()
                    single = response
                    if (!response.isSuccessful) throw IOException()
                    val body = response.body ?: throw IOException()
                    SingleReader(body.contentLength(), body.byteStream()::read)
                }.also { stream = it }
            }
            val opened = source.open()
            val count = synchronized(lock) {
                awaitResume()
                val actual = total ?: opened
                val expected = if (length < 0) actual - start else length
                if (actual <= 0 || opened != expected || session.pinned?.total?.let { it != actual } == true) {
                    throw IOException()
                }
                size = actual
                actual
            }
            headers(range != null, start, length, count)
            val output = socket.getOutputStream()
            val buffer = ByteArray(64 * 1024)
            var left = opened
            while (left > 0) {
                val n = source.read(buffer, 0, minOf(left, buffer.size.toLong()).toInt())
                if (n <= 0) throw IOException()
                output.write(buffer, 0, n)
                if (reported.compareAndSet(false, true)) {
                    firstByte(TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started))
                }
                left -= n
            }
        }

        // Some CDNs do not implement HEAD. Use the same validated Range path for metadata.
        private fun probeLength(): Long {
            val spec = request.newBuilder().header("Range", "bytes=0-0")
                .tag(InitialRange::class.java, InitialRange).build()
            val call = synchronized(lock) {
                awaitResume()
                session.client.newCall(spec).also { probe = it }
            }
            return call.execute().use { response ->
                val total = when (response.code) {
                    206 -> Media3DataSource.rangeTotal(response, 0, 0)
                    200 -> response.body?.contentLength()
                    else -> null
                } ?: throw IOException()
                synchronized(lock) {
                    awaitResume()
                    val pinned = session.pinned
                    if (total <= 0 || size?.let { it != total } == true || pinned != null &&
                        (pinned.total != total || !pinned.version.matches(response))) throw IOException()
                    if (pinned == null && session.streams.isEmpty()) {
                        session.pinned = EntityVersion.from(response)?.let { PinnedEntity(total, it) }
                    }
                    size = total
                    total
                }
            }
        }

        private fun headers(partial: Boolean, start: Long, length: Long, total: Long) {
            val n = if (length < 0) total - start else length
            if (partial) reply("206 Partial Content", n, "Content-Range: bytes $start-${start + n - 1}/$total\r\n")
            else reply("200 OK", n)
        }

        private fun reply(status: String, length: Long = 0, extra: String = "") {
            committed = true
            socket.getOutputStream().write(("HTTP/1.1 $status\r\nConnection: close\r\n" +
                "Accept-Ranges: bytes\r\nContent-Length: $length\r\n$extra\r\n").toByteArray(Charsets.US_ASCII))
        }
    }

    companion object {
        private val RANGE = Regex("bytes=([0-9]*)-([0-9]*)", RegexOption.IGNORE_CASE)
    }
}
