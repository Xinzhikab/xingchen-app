package top.syncwe.xingchen

import android.app.ApplicationExitInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

    @Test fun serviceCreationAndForegroundPromotionAreDistinct() {
        state.requestStart()
        assertFalse(state.running)
        state.onCreated()
        assertTrue(state.running)
        assertFalse(state.promoted)
        assertTrue(state.onPromoted())
        assertEquals(true, state.snapshot()["promoted"])
        state.onDestroyed()
        assertFalse(state.running)
        assertFalse(state.promoted)
    }

    @Test fun notificationPauseBlocksLateStartsUntilResume() {
        state.requestStart()
        state.onCreated()
        state.onPromoted()
        val epoch = state.sessionEpoch
        assertTrue(state.pauseFromNotification(epoch))
        assertFalse(state.pauseFromNotification(epoch))
        state.onDestroyed()
        assertTrue(state.userPaused)
        assertFalse(state.requestStart())
        assertFalse(state.onPromoted())
        state.resume()
        assertTrue(state.requestStart())
        state.onCreated()
        assertTrue(state.onPromoted())
        assertTrue(state.sessionEpoch > epoch)
        assertFalse(state.pauseFromNotification(epoch))
        assertFalse(state.userPaused)
    }

    @Test fun lateAccountAPauseCannotBlockOrStopAccountB() {
        state.requestStart()
        state.onCreated()
        assertTrue(state.onPromoted())
        val accountA = state.sessionEpoch
        assertTrue(state.endSession())
        assertTrue(state.sessionEpoch > accountA)
        assertFalse(state.pauseFromNotification(accountA))
        assertFalse(state.userPaused)
        assertTrue(state.idle)

        assertTrue(state.requestStart())
        val accountB = state.sessionEpoch
        state.onDestroyed() // A's service can finish after B requests a start.
        state.onCreated()
        assertFalse(state.pauseFromNotification(accountA))
        assertFalse(state.pauseFromNotification(accountB))
        assertFalse(state.idle)
        assertTrue(state.onPromoted())
        assertFalse(state.pauseFromNotification(accountA))
        assertFalse(state.userPaused)
        assertTrue(state.running)
        assertTrue(state.promoted)
        assertFalse(state.idle)
        assertTrue(state.pauseFromNotification(accountB))
        assertTrue(state.userPaused)
    }

    @Test fun missingEpochAndDuplicateStartLeaveCurrentNotificationUsable() {
        state.requestStart()
        state.onCreated()
        state.onPromoted()
        val epoch = state.sessionEpoch
        assertFalse(state.requestStart())
        assertFalse(state.pauseFromNotification(-1L))
        assertFalse(state.userPaused)
        assertTrue(state.promoted)
        assertTrue(state.pauseFromNotification(epoch))
    }

    @Test fun stickyRestartRejectsActionFromDestroyedService() {
        state.requestStart()
        state.onCreated()
        state.onPromoted()
        val oldEpoch = state.sessionEpoch
        state.onDestroyed()
        state.onCreated()
        assertTrue(state.onPromoted())
        assertFalse(state.pauseFromNotification(oldEpoch))
        assertTrue(state.pauseFromNotification(state.sessionEpoch))
    }

    @Test fun pendingPromotionCannotOverridePause() {
        state.requestStart()
        assertFalse(state.pause())
        assertFalse(state.requestStart())
        assertFalse(state.onPromoted())
        state.onDestroyed()
        assertFalse(state.requestStart())
        assertTrue(state.userPaused)
    }

    @Test fun onlySuccessfulPromotionClearsFailure() {
        state.requestStart()
        state.reset("securityException")
        state.onDestroyed()
        assertTrue(state.requestStart())
        assertEquals("securityException", state.snapshot()["lastFailure"])
        state.onPromoted()
        assertNull(state.lastFailure)
    }

    @Test fun endingSessionClearsPauseAndFailureButDrainsPendingStart() {
        state.reset("timeout")
        state.requestStart()
        state.pause()
        assertFalse(state.endSession())
        assertNull(state.lastFailure)
        assertFalse(state.userPaused)
        assertFalse(state.onPromoted())
        assertTrue(state.requestStart())
    }

    @Test fun exceptionsOnlyExposeCategories() {
        assertEquals("securityException", serviceFailure(SecurityException("private"), 30))
        assertEquals("backgroundStartRestricted", serviceFailure(IllegalStateException(), 28))
        assertEquals("serviceError", serviceFailure(RuntimeException("private"), 30))
    }

    @Test fun exitHistoryOnlyExposesKnownNames() {
        assertEquals("REASON_LOW_MEMORY", exitReasonName(ApplicationExitInfo.REASON_LOW_MEMORY))
        assertEquals("REASON_USER_REQUESTED", exitReasonName(ApplicationExitInfo.REASON_USER_REQUESTED))
        assertEquals("REASON_CRASH", exitReasonName(ApplicationExitInfo.REASON_CRASH))
        assertEquals("REASON_UNKNOWN", exitReasonName(9999))
    }
}
