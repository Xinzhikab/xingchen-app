package top.syncwe.xingchen

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RoomKeepAliveStateTest {
    private val state = RoomKeepAliveState()

    @Test fun duplicateStartsAndStopsAreIdempotent() {
        assertFalse(state.requestStop())
        assertTrue(state.requestStart())
        assertFalse(state.requestStart())
        assertTrue(state.onPromoted())
        assertFalse(state.requestStart())
        assertTrue(state.requestStop())
        assertFalse(state.requestStop())
    }

    @Test fun logoutWhileStartingLetsAndroidPromoteThenStop() {
        assertTrue(state.requestStart())
        assertFalse(state.requestStop())
        assertFalse(state.onPromoted())
        assertFalse(state.requestStop())
        assertTrue(state.requestStart())
    }

    @Test fun reenableBeforePendingStartDoesNotQueueAnotherStart() {
        assertTrue(state.requestStart())
        assertFalse(state.requestStop())
        assertFalse(state.requestStart())
        assertTrue(state.onPromoted())
    }

    @Test fun timeoutClearsWantedStateAndAllowsForegroundRetry() {
        assertTrue(state.requestStart())
        assertTrue(state.onPromoted())
        state.reset()
        assertFalse(state.onPromoted())
        assertTrue(state.requestStart())
    }

    @Test fun oldServiceDestroyDoesNotCancelPendingStart() {
        assertTrue(state.requestStart())
        assertTrue(state.onPromoted())
        assertTrue(state.requestStop())
        assertTrue(state.requestStart())
        state.onDestroyed()
        assertFalse(state.requestStart())
        assertTrue(state.onPromoted())
    }
}
