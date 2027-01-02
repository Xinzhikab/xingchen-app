package top.syncwe.xingchen

import androidx.media3.common.util.UnstableApi
import java.io.EOFException
import java.io.IOException
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Request
import okhttp3.Response

// All state is guarded by the session lock. This cache is for the proxy's one
// immutable resource. Media3 Loader reopens continue to revalidate their windows.
@UnstableApi
internal class MpvRetainedRanges(private val session: PrefetchSession, private val request: Request) {
    class IgnoredRange : IOException()

    class Block(val bytes: PrefetchChunk, val tail: Boolean) {
        var entity: PinnedEntity? = null
        var accepted = false
        var response: Response? = null
        var call: Call? = null
        var readers = 0
        var error: IOException? = null
    }

    private var head: Block? = null
    private val tail = mutableListOf<Block>()
    // Includes evicted blocks until both the reader and the OkHttp callback let go.
    private val allocated = mutableSetOf<Block>()
    val tailSlots get() = allocated.count { it.tail }
    val openingHead get() = head?.let { it.entity == null && it.call != null } == true

    fun matches(source: Request?) = source?.url == request.url && source.headers == request.headers

    fun warm() {
        check(head == null)
        head = fetch(0, PART, null)
    }

    fun acquireHead(start: Long): Block? = head?.takeIf {
        start < it.bytes.end && it.error == null &&
            (it.entity == null || it.entity === session.pinned)
    }?.also { it.readers++ }

    fun acquireTail(start: Long, limit: Long, entity: PinnedEntity): Block? {
        val existing = tail.firstOrNull {
            it.entity === entity && it.error == null && start in it.bytes.start until it.bytes.end
        }
        if (existing != null) {
            tail.remove(existing)
            tail.add(existing)
            existing.readers++
            return existing
        }
        if (tailSlots >= 2 || session.reserved >= WINDOW_PARTS) {
            val unused = tail.firstOrNull { it.readers == 0 && it.call == null } ?: return null
            evict(unused)
        }
        if (tailSlots >= 2 || session.reserved >= WINDOW_PARTS) return null
        // Stop at the next cached interval so overlapping Cues probes don't fetch it again.
        val next = tail.filter { it.entity === entity && it.bytes.start > start }.minOfOrNull { it.bytes.start }
        return fetch(start, minOf(PART.toLong(), (next ?: limit) - start, limit - start).toInt(), entity)
            .also { tail.add(it); it.readers++ }
    }

    fun release(block: Block) {
        block.readers--
        reclaim(block)
    }

    fun close() {
        allocated.toList().forEach(::evict)
    }

    private fun evict(block: Block) {
        if (head === block) head = null
        tail.remove(block)
        block.call?.cancel()
        reclaim(block)
    }

    private fun reclaim(block: Block) {
        if (block !== head && block !in tail && block.call == null && block.readers == 0 &&
            allocated.remove(block)) {
            session.reserved--
            session.lock.notifyAll()
        }
    }

    private fun fetch(start: Long, size: Int, expected: PinnedEntity?): Block {
        val block = Block(PrefetchChunk(start, size), expected != null)
        block.entity = expected
        allocated.add(block)
        session.reserved++
        val end = start + size - 1
        val spec = request.newBuilder().header("Range", "bytes=$start-$end")
            .tag(InitialRange::class.java, InitialRange).build()
        val call = session.client.newCall(spec)
        block.call = call
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = finish(block, e)

            override fun onResponse(call: Call, response: Response) {
                val error = try {
                    response.use { download(block, call, it, end, expected) }
                    null
                } catch (error: IOException) {
                    error
                }
                finish(block, error)
            }
        })
        return block
    }

    private fun download(block: Block, call: Call, response: Response, end: Long, expected: PinnedEntity?) {
        val chunk = block.bytes
        if (response.code == 200 && expected != null) throw IgnoredRange()
        val total = Media3DataSource.rangeTotal(response, chunk.start, end, clip = expected == null)
            ?: throw MediaResponseFailure("RANGE")
        val entity = synchronized(session.lock) {
            if (call.isCanceled() || session.released) return
            val previous = expected ?: session.pinned
            val version = previous?.version ?: EntityVersion.from(response) ?: throw MediaResponseFailure("RANGE")
            if (previous != null && (previous.total != total || !version.matches(response))) {
                throw MediaResponseFailure("RANGE")
            }
            val entity = previous ?: PinnedEntity(total, version)
            session.pinned = entity
            block.entity = entity
            chunk.size = minOf(chunk.size.toLong(), total - chunk.start).toInt()
            if (!block.tail) block.response = response.newBuilder().body(null).build()
            block.accepted = true
            session.lock.notifyAll()
            entity
        }
        val body = requireNotNull(response.body)
        val input = body.byteStream()
        var n = 0
        while (n < chunk.size) {
            val count = input.read(chunk.data, n, chunk.size - n)
            if (count < 0) throw EOFException()
            n += count
            synchronized(session.lock) {
                if (call.isCanceled() || session.released || session.pinned !== entity) return
                session.metrics.networkBytes.addAndGet(count.toLong())
                if (n < chunk.size && body.contentLength() == chunk.size.toLong()) {
                    chunk.filled = n
                    session.lock.notifyAll()
                }
            }
        }
        if (input.read() != -1) throw MediaResponseFailure("RANGE")
    }

    private fun finish(block: Block, error: IOException?) = synchronized(session.lock) {
        val cancelled = block.call?.isCanceled() == true
        block.call = null
        if (error != null || cancelled || session.released || block.entity !== session.pinned) {
            block.error = error ?: IOException()
            evict(block)
        } else {
            block.bytes.finished = true
            block.bytes.filled = block.bytes.size
        }
        session.lock.notifyAll()
    }
}
