package com.airbridge.notification

import android.app.Notification
import com.airbridge.protocol.Message
import java.time.Duration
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

    private val bare = Message.LiveUpdate(key = "k", packageName = "com.clock", appName = "Clock", title = "", text = "")

    /** Clock's stopwatch on Android 17: no title, no text, one metric. */
    @Test fun aRunningStopwatchIsATimer() {
        val update = bare.withMetrics(listOf(LiveMetric("Stopwatch", timerAt = 1_798_891_425_000L)))
        assertEquals(bare.copy(title = "Stopwatch", timerAt = 1_798_891_425_000L), update)
    }

    @Test fun aRunningTimerCountsDown() {
        assertTrue(bare.withMetrics(listOf(LiveMetric("Timer", timerAt = 5L, countsDown = true))).countsDown)
    }

    @Test fun aPausedOneShowsItsTime() {
        val update = bare.withMetrics(listOf(LiveMetric("Stopwatch", "1:05")))
        assertEquals(bare.copy(title = "Stopwatch", text = "1:05", shortText = "1:05"), update)
    }

    @Test fun furtherMetricsAreText() {
        val update = bare.withMetrics(listOf(LiveMetric("Run", timerAt = 5L), LiveMetric("Distance", "3.2 km"), LiveMetric("Lap", timerAt = 7L)))
        assertEquals("Distance: 3.2 km", update.text)
        assertEquals("", update.shortText)
    }

    @Test fun whatTheNotificationSaysItselfComesFirst() {
        val own = bare.copy(title = "Morning run", text = "Keep going", shortText = "3 km")
        assertEquals(own, own.withMetrics(listOf(LiveMetric("Distance", "3.2 km"))))
        assertEquals(own, own.withMetrics(emptyList()))
    }

    @Test fun pausedTimeReadsLikeAClock() {
        assertEquals("0:07", LiveMetrics.clock(Duration.ofMillis(7_900)))
        assertEquals("12:05", LiveMetrics.clock(Duration.ofSeconds(725)))
        assertEquals("1:02:05", LiveMetrics.clock(Duration.ofSeconds(3725)))
    }

    @Test fun aTimerDoesNotJitter() {
        assertEquals(10_000L, LiveUpdates.steadyTimer(10_000L, 10_004L))
        assertEquals(12_000L, LiveUpdates.steadyTimer(10_000L, 12_000L))
        assertEquals(0L, LiveUpdates.steadyTimer(500L, 0L))
    }
}
