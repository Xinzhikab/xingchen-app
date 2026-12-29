package top.syncwe.xingchen

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import java.io.EOFException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.util.ArrayDeque
import java.util.concurrent.TimeUnit
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal object RangeProbe

// Keep validators in memory only. Never stringify a response or its validator for diagnostics.
internal class EntityVersion private constructor(private val field: String, private val value: String) {
    fun matches(response: Response) = response.headers(field).singleOrNull() == value

    companion object {
        private val strong = Regex("\"[!#-~\\x80-\\xff]*\"")
        fun from(response: Response): EntityVersion? {
            val tag = response.headers("ETag").singleOrNull()
            if (tag != null && strong.matches(tag)) return EntityVersion("ETag", tag)
            val date = response.headers("Last-Modified").singleOrNull() ?: return null
            if (response.headers.getDate("Last-Modified") == null) return null
            return EntityVersion("Last-Modified", date)
        }
    }
}

internal class PinnedEntity(val total: Long, val version: EntityVersion)
internal class SingleTransfer {
    @Volatile var size: Long? = null
    @Volatile var entity: PinnedEntity? = null
}

internal class ResumeRange(val start: Long, val end: Long, val total: Long, val version: EntityVersion?)
private class VersionChanged : IOException()

internal enum class PrefetchMode(val label: String) {
    PROBE("probe"), FOUR("4x1M"), TWO("2x1M"), ONE("1x1M"),
    SINGLE("single"), SMALL("single-small"), RANGE("single-range"),
    UNKNOWN("single-unknown"), LIMITED("single-limit"), VERSION("single-version")
}

private const val USER_AGENT = "Xingchen/Android"
private const val PART = 1024 * 1024

@UnstableApi
internal class Media3PrefetchDataSource private constructor(private val factory: Factory) :
    BaseDataSource(true) {
    class Factory(
        val client: OkHttpClient,
        val metrics: Media3DataSource.Metrics,
        val initial: HttpUrl?
    ) : DataSource.Factory {
        val session = PrefetchSession(Media3DataSource.segmentClient(client), metrics)
        override fun createDataSource() = Media3PrefetchDataSource(this).apply {
            addTransferListener(metrics)
        }
        fun release() = session.release()
    }

    private var current: PrefetchStream? = null
    private var started = false
    private var single: DataSource? = null
    private var reading: DataSource? = null

    override fun open(dataSpec: DataSpec): Long {
        val stream = synchronized(this) {
            close()
            val target = dataSpec.uri.toString().toHttpUrlOrNull()
            val request = if (target != null && target == factory.initial &&
                dataSpec.httpMethod == DataSpec.HTTP_METHOD_GET && dataSpec.httpBody == null) {
                Request.Builder().url(target).apply {
                    dataSpec.httpRequestHeaders.forEach { (key, value) -> header(key, value) }
                }.header("User-Agent", USER_AGENT).header("Accept-Encoding", "identity").build()
            } else null
            transferInitializing(dataSpec)
            PrefetchStream(factory.session, request, dataSpec.position, dataSpec.length,
                httpFailure = { status ->
                    HttpDataSource.InvalidResponseCodeException(
                        status, null, null, emptyMap(), dataSpec, byteArrayOf()
                    )
                },
                fallback = { owner, offset ->
                    openSingle(owner, dataSpec.subrange(offset - dataSpec.position))
                }).also { current = it }
        }
        val size = stream.open()
        synchronized(this) {
            checkCurrent(stream)
            transferStarted(dataSpec)
            started = true
        }
        return size
    }

    private fun openSingle(owner: PrefetchStream, spec: DataSpec): SingleReader {
        val delegate = OkHttpDataSource.Factory(object : Call.Factory {
            override fun newCall(request: Request) = owner.singleCall(factory.client, request)
        }).setUserAgent(USER_AGENT).createDataSource()
        val size = try {
            val length = delegate.open(spec)
            synchronized(this) {
                checkCurrent(owner)
                single = delegate
            }
            length
        } catch (error: Exception) {
            delegate.close()
            throw error
        }
        return SingleReader(size) { buffer, offset, length ->
            synchronized(this) {
                checkCurrent(owner)
                reading = delegate
            }
            try {
                delegate.read(buffer, offset, length)
            } finally {
                // close() cancels the socket immediately. Only the loader touches a busy delegate.
                val detached = synchronized(this) {
                    if (reading === delegate) reading = null
                    single !== delegate
                }
                if (detached) delegate.close()
            }
        }
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        val stream = synchronized(this) { current ?: throw InterruptedIOException() }
        val count = stream.read(buffer, offset, length)
        synchronized(this) {
            checkCurrent(stream)
            if (count > 0) bytesTransferred(count)
        }
        return count
    }

    private fun checkCurrent(stream: PrefetchStream) {
        if (stream !== current) throw InterruptedIOException()
    }

    @Synchronized override fun getUri(): Uri? =
        single?.uri ?: current?.resolved?.let { Uri.parse(it.request.url.toString()) }

    @Synchronized override fun getResponseHeaders(): Map<String, List<String>> =
        single?.responseHeaders ?: current?.resolved?.headers?.toMultimap().orEmpty()

    @Synchronized override fun close() {
        current?.cancel()
        current = null
        val delegate = single?.takeUnless { it === reading }
        single = null
        try {
            delegate?.close()
        } finally {
            if (started) {
                started = false
                transferEnded()
            }
        }
    }
}

internal class SingleReader(val size: Long, val read: (ByteArray, Int, Int) -> Int)

// One budget per player, including cancelled requests whose callbacks are still unwinding.
@UnstableApi
internal class PrefetchSession(
    val client: OkHttpClient,
    val metrics: Media3DataSource.Metrics,
    val delays: LongArray = longArrayOf(500, 1500, 3500)
) {
    val lock = Object()
    val streams = mutableSetOf<PrefetchStream>()
    var owner: PrefetchStream? = null
    // Only the initial media resource participates. A Loader retry can create a new DataSource.
    var pinned: PinnedEntity? = null
    var reserved = 0
    var released = false

    fun release() = synchronized(lock) {
        released = true
        pinned = null
        streams.toList().forEach { it.cancel() }
    }
}

@UnstableApi
internal class PrefetchStream(
    private val session: PrefetchSession,
    private val request: Request?,
    private val start: Long,
    private val length: Long,
    private val httpFailure: (Int) -> IOException,
    private val fallback: (PrefetchStream, Long) -> SingleReader
) {
    private val lock = session.lock
    private val metrics = session.metrics
    private val calls = mutableSetOf<Call>()
    private val window = ArrayDeque<Chunk>()
    private var cancelled = false
    private var failure: IOException? = null
    private var width = 4
    private var retryAt = 0L
    private var cursor = start
    private var next = start
    private var version: EntityVersion? = null
    private var total = 0L
    private var limit = 0L
    private val transfer = SingleTransfer()
    private var single: SingleReader? = null
    @Volatile var resolved: Response? = null
        private set

    private class Chunk(val start: Long, val size: Int) {
        val data = ByteArray(size)
        var filled = 0
        var finished = false
    }

    fun singleCall(client: OkHttpClient, request: Request): Call {
        // Pin the actual delegate request, including retries from byte zero and bounded DataSpecs.
        val spec = if (total == 0L) {
            request.newBuilder().tag(SingleTransfer::class.java, transfer).build()
        } else {
            val resume = ResumeRange(cursor, limit - 1, total, version)
            val builder = request.newBuilder().tag(ResumeRange::class.java, resume)
            if (width == 0 || cursor != 0L || length >= 0) {
                builder.header("Range", "bytes=$cursor-" + if (length < 0) "" else resume.end.toString())
            } else if (version == null) {
                builder.tag(SingleTransfer::class.java, transfer)
            }
            builder.build()
        }
        return track(client.newCall(spec))
    }

    private fun track(call: Call): Call = synchronized(lock) {
        if (cancelled) call.cancel() else calls.add(call)
        call
    }

    fun open(): Long {
        synchronized(lock) {
            if (cancelled || session.released) throw InterruptedIOException()
            session.streams.add(this)
            val previous = if (request != null && start > 0) session.pinned else null
            if (previous != null && start >= previous.total) {
                if (start > previous.total) throw MediaResponseFailure("RANGE")
                limit = start
                return 0L
            }
            // An independent loader must never wait behind a paused, full window.
            if (session.owner == null && request != null && length !in 0L until 2L * PART) {
                session.owner = this
                metrics.prefetch = PrefetchMode.PROBE
                val probe = range(start, start).tag(RangeProbe::class.java, RangeProbe).build()
                enqueue(probe, null)
                while (calls.isNotEmpty() && failure == null && !cancelled) await()
                checkActive()
                val response = requireNotNull(resolved)
                if (previous != null && response.isSuccessful &&
                    (total != previous.total || !previous.version.matches(response))) {
                    throw MediaResponseFailure("RANGE")
                }
                version = previous?.version ?: EntityVersion.from(response)
                if (total > 0) {
                    limit = effectiveLimit(total)
                    session.pinned = version?.let { PinnedEntity(total, it) }
                }
                if (total >= 2L * PART && version != null) {
                    metrics.prefetch = PrefetchMode.FOUR
                    schedule()
                    return limit - start
                }
                session.owner = null
                metrics.prefetch = when {
                    response.code == 429 || response.code == 503 -> PrefetchMode.LIMITED
                    response.code == 206 && response.header("Content-Range")?.endsWith("/*") == true ->
                        PrefetchMode.UNKNOWN
                    total >= 2L * PART -> PrefetchMode.VERSION
                    total > 0 -> PrefetchMode.SMALL
                    else -> PrefetchMode.RANGE
                }
            } else if (session.owner == null) {
                metrics.prefetch = PrefetchMode.SINGLE
            }
            // Short bounded retries bypass the probe. Pin the delegate itself in this case,
            // and when the probe returned a transient HTTP error.
            if (previous != null && total == 0L) {
                total = previous.total
                version = previous.version
                limit = effectiveLimit(total)
            }
        }
        val reader = openSingle()
        return if (limit > 0) limit - start else reader.size
    }

    private fun effectiveLimit(size: Long) =
        if (length < 0) size else start + minOf(length, size - start)

    private fun openSingle(): SingleReader {
        synchronized(lock) { checkActive() }
        val reader = fallback(this, cursor)
        synchronized(lock) {
            checkActive()
            // OkHttpDataSource.open() returns the requested length for bounded requests.
            // The server may have legitimately clipped that range to the actual file end.
            val size = transfer.size ?: reader.size
            if (limit == 0L && size > 0 && size <= Long.MAX_VALUE - cursor) limit = cursor + size
            if (request != null && session.owner == null && transfer.entity != null) {
                session.pinned = transfer.entity
            }
            single = reader
        }
        return reader
    }

    fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        synchronized(lock) {
            checkActive()
            while (single == null) {
                if (cursor >= limit) return C.RESULT_END_OF_INPUT
                if (retryAt != 0L) {
                    val remaining = retryAt - System.nanoTime()
                    if (remaining > 0) {
                        await(remaining)
                        checkActive()
                        continue
                    }
                    retryAt = 0
                }
                if (width == 0) break
                schedule()
                val head = window.peekFirst()
                if (head != null) {
                    val used = (cursor - head.start).toInt()
                    if (head.filled > used) {
                        val n = minOf(length, head.filled - used)
                        head.data.copyInto(buffer, offset, used, used + n)
                        cursor += n
                        if (used + n == head.size) {
                            window.removeFirst()
                            session.reserved--
                            lock.notifyAll()
                            schedule()
                        }
                        return n
                    }
                }
                await()
                checkActive()
            }
        }
        if (limit > 0 && cursor >= limit) return C.RESULT_END_OF_INPUT
        val reader = single ?: openSingle()
        val remaining = if (limit > 0) minOf(length.toLong(), limit - cursor).toInt() else length
        val count = reader.read(buffer, offset, remaining)
        synchronized(lock) {
            checkActive()
            if (count == C.RESULT_END_OF_INPUT && cursor < limit) throw EOFException()
            if (count > 0) {
                cursor += count
                metrics.networkBytes.addAndGet(count.toLong())
            }
        }
        return count
    }

    private fun checkActive() {
        if (cancelled) throw InterruptedIOException()
        failure?.let { throw it }
    }

    private fun await(ns: Long = 0L) {
        try {
            if (ns == 0L) lock.wait() else TimeUnit.NANOSECONDS.timedWait(lock, ns)
        } catch (_: InterruptedException) {
            cancel()
            Thread.currentThread().interrupt()
            throw InterruptedIOException()
        }
    }

    private fun range(from: Long, to: Long) =
        requireNotNull(request).newBuilder().header("Range", "bytes=$from-$to")

    // Reserve before enqueue. The last MiB is headroom for transport buffers.
    private fun schedule() {
        while (failure == null && retryAt == 0L && calls.size < width && next < limit && session.reserved < 7) {
            val chunk = Chunk(next, minOf(PART.toLong(), limit - next).toInt())
            session.reserved++
            window.addLast(chunk)
            next += chunk.size
            enqueue(range(chunk.start, next - 1).build(), chunk)
        }
    }

    private fun enqueue(spec: Request, chunk: Chunk?) {
        track(session.client.newCall(spec)).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = finish(call, chunk, e)

            override fun onResponse(call: Call, response: Response) {
                val error = try {
                    response.use {
                        if (chunk == null) {
                            synchronized(lock) {
                                if (call in calls) {
                                    total = Media3DataSource.rangeTotal(it, start, start) ?: 0
                                    resolved = it.newBuilder().body(null).build()
                                }
                            }
                        } else download(call, chunk, it)
                    }
                    null
                } catch (e: IOException) {
                    e
                }
                finish(call, chunk, error, response.code)
            }
        })
    }

    private fun download(call: Call, chunk: Chunk, response: Response) {
        if (!response.isSuccessful) throw httpFailure(response.code)
        val end = chunk.start + chunk.size - 1
        if (Media3DataSource.rangeTotal(response, chunk.start, end) != total) {
            throw MediaResponseFailure("RANGE")
        }
        if (version?.matches(response) != true) throw VersionChanged()
        val body = requireNotNull(response.body)
        val input = body.byteStream()
        var n = 0
        while (n < chunk.size) {
            val count = input.read(chunk.data, n, chunk.size - n)
            if (count < 0) throw EOFException()
            n += count
            synchronized(lock) {
                if (call !in calls) return
                metrics.networkBytes.addAndGet(count.toLong())
                // Publish incrementally. Only publish the final bytes after verifying EOF.
                if (n < chunk.size && body.contentLength() == chunk.size.toLong()) chunk.filled = n
                if (window.peekFirst() === chunk) lock.notifyAll()
            }
        }
        if (input.read() != -1) throw MediaResponseFailure("RANGE")
    }

    private fun finish(call: Call, chunk: Chunk?, error: IOException?, code: Int = 0) {
        synchronized(lock) {
            if (!calls.remove(call)) {
                if (chunk != null) session.reserved--
            } else if (error != null) {
                if (chunk != null) session.reserved--
                discard()
                if (chunk != null && error is VersionChanged) {
                    // Discard every speculative byte. Resume only if the original validator still matches.
                    width = 0
                    metrics.prefetch = PrefetchMode.VERSION
                } else if (chunk != null && (code == 429 || code == 503 || code == 408 ||
                    error is SocketTimeoutException || error is SocketException || Media3DataSource.isShortRead(error))) {
                    val index = when (width) { 4 -> 0; 2 -> 1; else -> 2 }
                    width /= 2
                    retryAt = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(session.delays[index])
                    metrics.prefetch = when (width) {
                        2 -> PrefetchMode.TWO
                        1 -> PrefetchMode.ONE
                        else -> PrefetchMode.LIMITED
                    }
                } else failure = error
            } else if (chunk != null) {
                chunk.finished = true
                chunk.filled = chunk.size
                schedule()
            }
            lock.notifyAll()
        }
    }

    private fun discard() {
        calls.forEach { it.cancel() }
        calls.clear()
        session.reserved -= window.count { it.finished }
        window.clear()
        next = cursor
    }

    fun cancel() = synchronized(lock) {
        cancelled = true
        discard()
        if (session.owner === this) session.owner = null
        session.streams.remove(this)
        resolved = null
        lock.notifyAll()
    }
}
