package top.syncwe.xingchen

import android.app.NotificationManager
import android.app.PendingIntent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RoomAlertNotificationTest {
    @Test fun alertUsesHighImportanceSeparateChannelAndImmutableIntent() {
        val alert = RoomAlertNotification.from(2, "成员动态", "朋友加入了房间")!!
        assertEquals(2, alert.id)
        assertEquals("成员动态", alert.title)
        assertEquals("朋友加入了房间", alert.body)
        assertEquals("xingchen_room_alerts", RoomAlertNotification.CHANNEL)
        assertEquals("房间动态提醒", RoomAlertNotification.NAME)
        assertEquals(NotificationManager.IMPORTANCE_HIGH, RoomAlertNotification.IMPORTANCE)
        assertTrue(RoomAlertNotification.INTENT_FLAGS and PendingIntent.FLAG_IMMUTABLE != 0)
    }

    @Test fun malformedAlertsAndConnectionNotificationIdAreRejected() {
        assertNull(RoomAlertNotification.from(8211, "标题", "正文"))
        assertNull(RoomAlertNotification.from(-1, "标题", "正文"))
        assertNull(RoomAlertNotification.from(0, null, "正文"))
        assertNull(RoomAlertNotification.from(0, "标题", " "))
    }

    @Test fun android13RequiresRuntimeGrant() {
        assertFalse(RoomAlertNotification.permitted(33, false, true, null))
        assertTrue(RoomAlertNotification.permitted(33, true, true, null))
        assertTrue(RoomAlertNotification.permitted(32, false, true, null))
    }

    @Test fun respectsAppAndChannelSettings() {
        assertFalse(RoomAlertNotification.permitted(24, false, false, null))
        assertFalse(RoomAlertNotification.permitted(34, true, false, NotificationManager.IMPORTANCE_HIGH))
        assertFalse(RoomAlertNotification.permitted(26, false, true, NotificationManager.IMPORTANCE_NONE))
        assertTrue(RoomAlertNotification.permitted(34, true, true, NotificationManager.IMPORTANCE_HIGH))
    }
}
