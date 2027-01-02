package top.syncwe.xingchen

import androidx.media3.common.Player
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3SeekTest {
    @Test fun rejectedCommandsDoNotDispatchOrAdvanceTheSeekBaseline() {
        val unexpected = { error("Rejected seek was dispatched") }
        assertFalse(dispatchMedia3Seek(Player.STATE_IDLE, true, true, unexpected))
        assertFalse(dispatchMedia3Seek(Player.STATE_BUFFERING, false, true, unexpected))
        assertFalse(dispatchMedia3Seek(Player.STATE_READY, true, false, unexpected))
    }

    @Test fun earlyRoomJumpRegularSeekAndReplayAreAcceptedOnce() {
        for (state in listOf(Player.STATE_BUFFERING, Player.STATE_READY, Player.STATE_ENDED)) {
            var calls = 0
            assertTrue(dispatchMedia3Seek(state, true, true) { calls++ })
            assertEquals(1, calls)
        }
    }
}
