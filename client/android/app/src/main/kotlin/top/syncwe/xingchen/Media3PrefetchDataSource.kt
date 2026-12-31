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

internal object InitialRange

// Keep validators in memory only. Never stringify a response or its validator for diagnostics.
internal class EntityVersion private constructor(private val field: String, private val value: String) {
    val isStrongTag get() = field == "ETag"

    fun matches(response: Response) = response.headers(field).singleOrNull() == value

    fun requireMatch(builder: Request.Builder): Request.Builder {
        check(isStrongTag)
        return builder.header("If-Match", value)
    }

    companion object {
        private val strong = Regex("\"[!#-~\\x80-\\xff]*\"")
        fun from(response: Response): EntityVersion? {
            if (response.code != 200 && response.code != 206) return null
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
    FIRST("first-range"), FOUR("4x1M"), TWO("2x1M"), ONE("1x1M"),
    SINGLE("single"), SMALL("single-small"), RANGE("single-range"),
    UNKNOWN("single-unknown"), LIMITED("single-limit"), VERSION("single-version")
}

internal const val PART = 1024 * 1024
internal const val WINDOW_PARTS = 7

internal class PrefetchChunk(val start: Long, var size: Int) {
    val data = ByteArray(size)
    val end get() = start + size
    var filled = 0
    var finished = false
    var direct = false
}

internal class ReadyWindow(
    val request: Request,
    val entity: PinnedEntity,
    val cursor: Long,
    val chunks: List<PrefetchChunk>
)

@UnstableApi
internal class Media3PrefetchDataSource private constructor(private val factory: Factory) :
    BaseDataSource(true) {
    class Factory(
        val client: OkHttpClient,
        val metrics: Media3DataSource.Metrics,
        val initial: HttpUrl?
    ) : DataSource.Factory {
        val session = PrefetchSession(if (initial == null) client else Media3DataSource.segmentClient(client), metrics)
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
        // Custom headers come only from the session policy. Keep the extractor's
        // positions and lengths, including playlist-specified HLS byte ranges.
        val spec = dataSpec.withRequestHeaders(emptyMap())
        val stream = synchronized(this) {
            close()
            val target = spec.uri.toString().toHttpUrlOrNull()
            val request = if (target != null && target == factory.initial &&
                spec.httpMethod == DataSpec.HTTP_METHOD_GET && spec.httpBody == null) {
                Request.Builder().url(target).header("User-Agent", MEDIA3_USER_AGENT)
                    .header("Accept-Encoding", "identity").build()
            } else null
            transferInitializing(spec)
            PrefetchStream(factory.session, request, spec.position, spec.length,
                httpFailure = { status ->
                    HttpDataSource.InvalidResponseCodeException(
                        status, null, null, emptyMap(), spec, byteArrayOf()
                    )
                },
                fallback = { owner, offset ->
                    openSingle(owner, spec.subrange(offset - spec.position))
                }).also { current = it }
        }
        val size = stream.open()
        synchronized(this) {
            checkCurrent(stream)
            transferStarted(spec)
            started = true
        }
        return size
    }

    private fun openSingle(owner: PrefetchStream, spec: DataSpec): SingleReader {
        val delegate = OkHttpDataSource.Factory(object : Call.Factory {
            override fun newCall(request: Request) = owner.singleCall(factory.client, request)
        }).setUserAgent(MEDIA3_USER_AGENT).createDataSource()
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
    // A loopback server represents one immutable file, even on seeks back to zero.
    var pinAtZero = false
    var suspended = false
    var reserved = 0
    var readyWindow: ReadyWindow? = null
    var mpvRanges: MpvRetainedRanges? = null
        private set

    fun warmMpv(request: Request) = synchronized(lock) {
        check(!released && mpvRanges == null)
        pinAtZero = true
        val ranges = MpvRetainedRanges(this, request)
        mpvRanges = ranges
        ranges.warm()
    }

    fun clearReadyWindow() {
        val cached = readyWindow ?: return
        reserved -= cached.chunks.size
        readyWindow = null
        lock.notifyAll()
    }
    var released = false

    fun release() = synchronized(lock) {
        released = true
        pinned = null
        clearReadyWindow()
        streams.toList().forEach { it.cancel() }
        mpvRanges?.close()
        mpvRanges = null
        lock.notifyAll()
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
    private val window = ArrayDeque<PrefetchChunk>()
    private var openingFirst = false
    private var firstUsable = false
    private var validatingWindow = false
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
    private var retained: MpvRetainedRanges.Block? = null
    private var tailRead = false
    @Volatile var resolved: Response? = null
        private set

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
        val cached = synchronized(lock) {
            if (cancelled || session.released) throw InterruptedIOException()
            session.streams.add(this)
            checkActive()
            val ranges = session.mpvRanges?.takeIf { it.matches(request) && length != 0L }
            ranges?.acquireHead(start)?.let { block ->
                retained = block
                while (block.entity == null && block.error == null) {
                    await()
                    checkActive()
                }
                if (block.error == null) {
                    useEntity(requireNotNull(block.entity))
                    resolved = block.response
                    val end = block.bytes.end
                    if (end < limit && length !in 0L..PART.toLong() && session.owner == null) {
                        session.clearReadyWindow()
                        session.owner = this
                        next = end
                        metrics.prefetch = PrefetchMode.FOUR
                        schedule()
                    } else {
                        width = 0
                    }
                    return limit - start
                }
                releaseRetained()
            }
            val entity = session.pinned
            if (ranges != null && entity != null && start < entity.total && entity.total - start <= 2L * PART) {
                width = 0
                useEntity(entity)
                retained = ranges.acquireTail(start, limit, entity)
                retained?.let { block ->
                    while (!block.accepted && block.error == null) {
                        await()
                        checkActive()
                    }
                    val error = block.error
                    if (error == null) {
                        tailRead = true
                        return limit - start
                    }
                    releaseRetained()
                    if (error !is MpvRetainedRanges.IgnoredRange || length >= 0) throw error
                }
                return@synchronized null
            }
            if (ranges != null && length in 1L..PART.toLong() &&
                (entity == null || start < entity.total)) {
                entity?.let(::useEntity)
                return@synchronized null
            }
            // Inspect retained chunks and claim ownership without letting the old
            // owner close and retain the entire budget in between.
            stageWindow()?.let { return@synchronized it }
            val previous = if (request != null && (start > 0 || session.pinAtZero)) session.pinned else null
            if (previous != null && start >= previous.total) {
                if (session.owner == null) session.clearReadyWindow()
                if (start > previous.total) throw MediaResponseFailure("RANGE")
                limit = start
                return 0L
            }
            // Some CDNs ignore the entire Range if its end crosses EOF.
            val knownLimit = effectiveLimit(previous?.total ?: Long.MAX_VALUE)
            val remaining = if (previous != null) knownLimit - start else length
            // An independent loader must never wait behind a paused, full window.
            if (session.owner == null && request != null && remaining !in 0L until 2L * PART) {
                session.owner = this
                metrics.prefetch = PrefetchMode.FIRST
                while (session.reserved >= WINDOW_PARTS && !cancelled) await()
                checkActive()
                val end = start + minOf(PART.toLong(), knownLimit - start) - 1
                if (end < start) throw MediaResponseFailure("RANGE")
                val first = reserve(start, (end - start + 1).toInt())
                openingFirst = true
                val spec = range(start, end).tag(InitialRange::class.java, InitialRange).build()
                enqueue(spec, first, firstEnd = end, previous = previous)
                while (openingFirst && failure == null && !cancelled) await()
                checkActive()
                if (firstUsable) return limit - start
            } else if (session.owner == null) {
                session.clearReadyWindow()
                metrics.prefetch = PrefetchMode.SINGLE
            }
            // Pin the delegate for short reads and failed probes alike.
            if (previous != null && total == 0L) {
                total = previous.total
                version = previous.version
                limit = knownLimit
            }
            null
        }
        if (cached != null) return revalidateWindow(cached)
        val reader = openSingle()
        return if (limit > 0) limit - start else reader.size
    }

    private fun useEntity(entity: PinnedEntity) {
        total = entity.total
        version = entity.version
        limit = effectiveLimit(total)
    }

    private fun releaseRetained() {
        retained?.let { session.mpvRanges?.release(it) }
        retained = null
    }

    // Called under the session lock. Only acquire the next tail block when the
    // reader reaches it, so an abandoned probe doesn't download the rest of EOF.
    private fun readRetained(buffer: ByteArray, offset: Int, length: Int): Int? {
        val ranges = session.mpvRanges ?: return null
        if (retained == null && tailRead && cursor < limit) {
            retained = ranges.acquireTail(cursor, limit, requireNotNull(session.pinned))
            if (retained == null) tailRead = false
        }
        val block = retained ?: return null
        val chunk = block.bytes
        while (true) {
            checkActive()
            val error = block.error
            if (error != null) {
                releaseRetained()
                tailRead = false
                if (block.tail && (error !is MpvRetainedRanges.IgnoredRange || this.length >= 0)) throw error
                // Resume via the existing entity-validated path at the exact
                // byte consumed. An origin may reject bounded ranges.
                discard()
                width = 0
                return null
            }
            val used = (cursor - chunk.start).toInt()
            if (chunk.filled > used) {
                val n = minOf(length.toLong(), (chunk.filled - used).toLong(), limit - cursor).toInt()
                chunk.data.copyInto(buffer, offset, used, used + n)
                cursor += n
                if (cursor == limit || cursor == chunk.end) releaseRetained()
                return n
            }
            await()
        }
    }

    // Reserve the matching bytes before leaving the lock. open() cannot publish
    // them until the origin confirms the same strong ETag for this reopen.
    private fun stageWindow(): PinnedEntity? {
        if (session.owner != null || length == 0L) return null
        val cache = session.readyWindow ?: return null
        val source = request
        if (cache.entity !== session.pinned || source == null || source.url != cache.request.url ||
            source.headers != cache.request.headers || start <= cache.cursor ||
            start >= cache.chunks.last().end) {
            session.clearReadyWindow()
            return null
        }
        session.owner = this
        validatingWindow = true
        session.readyWindow = null
        total = cache.entity.total
        version = cache.entity.version
        limit = effectiveLimit(total)
        for (chunk in cache.chunks) {
            if (chunk.end <= start || chunk.start >= limit) session.reserved--
            else window.addLast(chunk)
        }
        next = minOf(limit, window.last.end)
        return cache.entity
    }

    private fun revalidateWindow(entity: PinnedEntity): Long {
        // A one-byte conditional Range works on the same path as the media
        // request. Check the returned ETag as well for origins that ignore If-Match.
        val spec = entity.version.requireMatch(range(start, start))
            .header("Cache-Control", "no-cache, no-store")
            .build()
        val call = track(session.client.newCall(spec))
        try {
            val validated = call.execute().use { response ->
                if (!response.isSuccessful && response.code != 412 && response.code != 416) {
                    throw httpFailure(response.code)
                }
                if (response.request.url != spec.url ||
                    Media3DataSource.rangeTotal(response, start, start) != entity.total ||
                    !entity.version.matches(response)) {
                    throw MediaResponseFailure("RANGE")
                }
                val byte = requireNotNull(response.body).byteStream()
                if (byte.read() == -1 || byte.read() != -1) throw MediaResponseFailure("RANGE")
                response.newBuilder().body(null).build()
            }
            synchronized(lock) {
                checkActive()
                resolved = validated
                calls.remove(call)
                validatingWindow = false
                lock.notifyAll()
                metrics.prefetch = PrefetchMode.FOUR
                schedule()
                return limit - start
            }
        } catch (error: IOException) {
            cancel()
            throw error
        }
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
            if (request != null && session.owner == null && transfer.entity != null &&
                (!session.pinAtZero || session.pinned == null)) {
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
            while (validatingWindow) {
                await()
                checkActive()
            }
            while (single == null) {
                if (cursor >= limit) return C.RESULT_END_OF_INPUT
                readRetained(buffer, offset, length)?.let { return it }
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
                        val n = minOf(length.toLong(), (head.filled - used).toLong(), limit - cursor).toInt()
                        head.data.copyInto(buffer, offset, used, used + n)
                        cursor += n
                        if (used + n == head.size || cursor == limit) {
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
        try {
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
        } catch (error: IOException) {
            synchronized(lock) {
                checkActive()
                if (cursor > start && version == null && transfer.entity == null) {
                    failure = MediaResponseFailure("UNVERIFIED_RESUME")
                    checkActive()
                }
            }
            throw error
        }
    }

    private fun checkActive() {
        // Only the reader waits. OkHttp callbacks must finish and return their slots.
        while (session.suspended && !cancelled) await()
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
    private fun reserve(start: Long, size: Int) = PrefetchChunk(start, size).also {
        session.reserved++
        window.addLast(it)
    }

    private fun schedule() {
        val budget = WINDOW_PARTS - (session.mpvRanges?.let { 2 - it.tailSlots } ?: 0)
        val parallelism = width - if (retained?.call != null) 1 else 0
        while (!session.suspended && failure == null && retryAt == 0L && calls.size < parallelism && next < limit &&
            session.reserved < budget) {
            val chunk = reserve(next, minOf(PART.toLong(), limit - next).toInt())
            next = chunk.end
            enqueue(range(chunk.start, next - 1).build(), chunk)
        }
    }

    private fun enqueue(
        spec: Request,
        chunk: PrefetchChunk,
        firstEnd: Long? = null,
        previous: PinnedEntity? = null
    ) {
        track(session.client.newCall(spec)).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = finish(call, chunk, e, first = firstEnd != null)

            override fun onResponse(call: Call, response: Response) {
                val error = try {
                    response.use {
                        if (firstEnd == null || acceptFirst(call, chunk, it, firstEnd, previous)) {
                            download(call, chunk, it)
                        }
                    }
                    null
                } catch (e: IOException) {
                    e
                }
                finish(call, chunk, error, response.code, firstEnd != null)
            }
        })
    }

    private fun acceptFirst(
        call: Call, chunk: PrefetchChunk, response: Response, end: Long, previous: PinnedEntity?
    ): Boolean = synchronized(lock) {
        if (call !in calls) return false
        val pinned = previous ?: session.pinned.takeIf { session.pinAtZero }
        if (pinned != null && length < 0 && response.code == 200) {
            // Discard the ignored probe. Only a validated open-ended 206 can resume.
            metrics.prefetch = PrefetchMode.RANGE
            return false
        }
        total = Media3DataSource.rangeTotal(response, start, end, clip = true) ?: 0L
        if (pinned != null && response.isSuccessful &&
            (total != pinned.total || !pinned.version.matches(response))) {
            throw MediaResponseFailure("RANGE")
        }
        if (response.code == 206 && total == 0L &&
            response.header("Content-Range")?.endsWith("/*") != true) throw MediaResponseFailure("RANGE")
        resolved = if (response.code == 200 || response.code == 206) {
            response.newBuilder().body(null).build()
        } else null
        if (total > 0) {
            version = pinned?.version ?: EntityVersion.from(response)
            limit = effectiveLimit(total)
            session.pinned = pinned ?: version?.let { PinnedEntity(total, it) }
            chunk.size = minOf(chunk.size.toLong(), total - start).toInt()
            next = chunk.end
        }
        val parallel = total >= 2L * PART && version != null
        firstUsable = parallel || total > 0 && next == limit
        metrics.prefetch = when {
            parallel -> PrefetchMode.FOUR
            response.code == 429 || response.code == 503 -> PrefetchMode.LIMITED
            response.code == 206 && total == 0L -> PrefetchMode.UNKNOWN
            total >= 2L * PART -> PrefetchMode.VERSION
            total > 0 -> PrefetchMode.SMALL
            else -> PrefetchMode.RANGE
        }
        if (!firstUsable) return false
        if (!parallel) width = 1
        openingFirst = false
        schedule() // The first live call already occupies one of the four slots.
        lock.notifyAll()
        true
    }

    private fun download(call: Call, chunk: PrefetchChunk, response: Response) {
        if (!response.isSuccessful) throw httpFailure(response.code)
        val end = chunk.start + chunk.size - 1
        if (Media3DataSource.rangeTotal(response, chunk.start, end) != total) {
            throw MediaResponseFailure("RANGE")
        }
        if (version?.matches(response) == false) throw VersionChanged()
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
                if (version != null && n < chunk.size && body.contentLength() == chunk.size.toLong()) {
                    chunk.filled = n
                }
                if (window.peekFirst() === chunk) lock.notifyAll()
            }
        }
        if (input.read() != -1) throw MediaResponseFailure("RANGE")
        chunk.direct = response.request.url == request?.url
    }

    private fun finish(call: Call, chunk: PrefetchChunk, error: IOException?, code: Int = 0, first: Boolean = false) {
        synchronized(lock) {
            if (!calls.remove(call)) {
                session.reserved--
            } else if (first && openingFirst) {
                // Unsupported/unknown ranges use the same single-stream path as before.
                openingFirst = false
                window.removeFirst()
                session.reserved--
                session.owner = null
                failure = error
            } else if (error != null) {
                session.reserved--
                discard()
                if (version == null) {
                    // Never reopen a truncated unvalidated block from a byte offset.
                    failure = MediaResponseFailure("UNVERIFIED_RESUME")
                } else if (error is VersionChanged) {
                    // Discard every speculative byte. Resume only if the original validator still matches.
                    width = 0
                    metrics.prefetch = PrefetchMode.VERSION
                } else if (code == 429 || code == 503 || code == 408 ||
                    error is SocketTimeoutException || error is SocketException || Media3DataSource.isShortRead(error)) {
                    val index = when (width) { 4 -> 0; 2 -> 1; else -> 2 }
                    width /= 2
                    retryAt = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(session.delays[index])
                    metrics.prefetch = when (width) {
                        2 -> PrefetchMode.TWO
                        1 -> PrefetchMode.ONE
                        else -> PrefetchMode.LIMITED
                    }
                } else failure = error
            } else {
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
        next = maxOf(cursor, retained?.bytes?.end ?: cursor)
    }

    fun cancel() = synchronized(lock) {
        cancelled = true
        releaseRetained()
        val entity = session.pinned
        val source = request
        if (!session.released && session.owner === this && width == 4 &&
            source != null && entity != null && resolved != null &&
            entity.version.isStrongTag && entity.version === version && failure == null) {
            val ready = window.takeWhile { it.finished && it.direct }
            if (ready.isNotEmpty()) {
                session.clearReadyWindow()
                repeat(ready.size) { window.removeFirst() }
                session.readyWindow = ReadyWindow(source, entity, cursor, ready)
            }
        }
        discard()
        if (session.owner === this) session.owner = null
        session.streams.remove(this)
        resolved = null
        lock.notifyAll()
    }
}
