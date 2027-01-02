package top.syncwe.xingchen

import org.junit.Assert.assertEquals
import org.junit.Test

class Media3WatchdogTest {
    private fun sample(now: Long, position: Long = 1_000, frames: Int = 10, video: Boolean = true) =
        Media3WatchdogSample(now, ready = true, playWhenReady = true, position, frames, video)

    @Test fun frozenReadyPlaybackRefreshesOnceThenFailsAfterCooldown() {
        val watchdog = Media3PlaybackWatchdog()
        assertEquals(Media3WatchdogAction.NONE, watchdog.evaluate(sample(0)))
        assertEquals(Media3WatchdogAction.NONE, watchdog.evaluate(sample(2_999)))
        assertEquals(Media3WatchdogAction.MICRO_REFRESH, watchdog.evaluate(sample(3_000)))
        assertEquals(Media3WatchdogAction.NONE, watchdog.evaluate(sample(7_999)))
        assertEquals(Media3WatchdogAction.STALL_ERROR, watchdog.evaluate(sample(8_000)))
    }

    @Test fun audioPositionProgressWithoutVideoFramesReportsVideoStall() {
        val watchdog = Media3PlaybackWatchdog()
        watchdog.evaluate(sample(0, position = 0, frames = 0))
        watchdog.evaluate(sample(1_000, position = 1_000, frames = 0))
        assertEquals(Media3WatchdogAction.VIDEO_STALL,
            watchdog.evaluate(sample(8_000, position = 8_000, frames = 0)))
    }

    @Test fun pauseAndBufferingResetTheWatchdog() {
        val watchdog = Media3PlaybackWatchdog()
        watchdog.evaluate(sample(0))
        watchdog.evaluate(sample(3_000))
        assertEquals(Media3WatchdogAction.NONE, watchdog.evaluate(
            Media3WatchdogSample(4_000, true, false, 1_000, 10, true)))
        assertEquals(Media3WatchdogAction.NONE, watchdog.evaluate(sample(5_000)))
    }

    @Test fun loudnessGainIsStrictlyBounded() {
        assertEquals(0, clampLoudnessGainMb(-1))
        assertEquals(1500, clampLoudnessGainMb(2000))
        assertEquals(900, clampLoudnessGainMb(900))
    }

    @Test fun audioTrackMetadataIsBoundedAndControlCharactersRemoved() {
        assertEquals("EnglishTrack", safeAudioTrackText("English\nTrack", 80))
        assertEquals(16, safeAudioTrackText("0123456789abcdefLONG", 16)!!.length)
        assertEquals(null, safeAudioTrackText("\u0000", 80))
    }
}
