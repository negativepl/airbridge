package com.airbridge.notification

import android.app.Notification
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveUpdatesTest {
    @Test fun onlyPromotedNotificationsCount() {
        val ongoing = Notification.FLAG_ONGOING_EVENT
        assertTrue(LiveUpdates.isLiveUpdate(ongoing or Notification.FLAG_PROMOTED_ONGOING))
        // A music player, a VPN: ongoing, but not promoted.
        assertFalse(LiveUpdates.isLiveUpdate(ongoing))
    }

    @Test fun groupSummaryIsSkipped() {
        assertFalse(LiveUpdates.isLiveUpdate(Notification.FLAG_PROMOTED_ONGOING or Notification.FLAG_GROUP_SUMMARY))
    }

    @Test fun progressIsAFraction() {
        assertEquals(0.81, LiveUpdates.progressFraction(81, 100)!!, 1e-9)
        assertEquals(1.0, LiveUpdates.progressFraction(7, 5)!!, 1e-9)
        assertNull(LiveUpdates.progressFraction(3, 0))
    }
}
