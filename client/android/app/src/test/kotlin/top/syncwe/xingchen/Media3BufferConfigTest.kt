package top.syncwe.xingchen

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3BufferConfigTest {
    private val mib = 1024 * 1024

    @Test fun vodBuildsSixSecondsAfterAStallWithoutDelayingFirstPlayback() {
        val config = media3BufferConfig(isLive = false, maxHeapBytes = 256L * mib)
        assertEquals(Media3BufferConfig(30_000, 60_000, 1_500, 6_000, 64 * mib), config)
    }

    @Test fun liveKeepsShortStartupAndRecoveryThresholds() {
        val config = media3BufferConfig(isLive = true, maxHeapBytes = 256L * mib)
        assertEquals(Media3BufferConfig(10_000, 20_000, 1_000, 2_000, 32 * mib), config)
    }

    @Test fun thresholdsStayOrderedAndByteTargetsAreBoundedAcrossHeapSizes() {
        for (live in listOf(false, true)) {
            for (heap in listOf(48L * mib, 128L * mib, 512L * mib, Long.MAX_VALUE)) {
                val config = media3BufferConfig(live, heap)
                with(config) {
                    assertTrue(maxBufferMs >= minBufferMs)
                    assertTrue(minBufferMs >= bufferForPlaybackAfterRebufferMs)
                    assertTrue(bufferForPlaybackAfterRebufferMs >= bufferForPlaybackMs)
                    assertTrue(bufferForPlaybackMs > 0)
                    val bytesAt20Mbps = 20_000_000L * bufferForPlaybackAfterRebufferMs / 8000
                    assertTrue(targetBufferBytes > bytesAt20Mbps)
                    val range = if (live) 12L..32L else 24L..96L
                    assertEquals((heap / 4 / mib).coerceIn(range) * mib, targetBufferBytes.toLong())
                }
            }
        }
    }
}
