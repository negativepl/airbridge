package com.airbridge.service

import com.airbridge.service.DiscoveryScheduler.Trigger
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DiscoverySchedulerTest {

    private class FakeHooks(private val scope: TestScope) : DiscoveryScheduler.Hooks {
        var connected = false
        val opens = mutableListOf<Long>()
        val closes = mutableListOf<Long>()
        /** Total virtual time the multicast lock would have been held. */
        var lockHeldMs = 0L
        /** Longest uninterrupted hold of the lock. */
        var longestHoldMs = 0L
        private var openedAt: Long? = null

        val lockHeld: Boolean get() = openedAt != null

        override fun isConnected() = connected

        override fun openWindow() {
            opens += scope.testScheduler.currentTime
            if (openedAt == null) openedAt = scope.testScheduler.currentTime
        }

        override fun closeWindow() {
            closes += scope.testScheduler.currentTime
            openedAt?.let {
                val held = scope.testScheduler.currentTime - it
                lockHeldMs += held
                longestHoldMs = maxOf(longestHoldMs, held)
            }
            openedAt = null
        }

        var backstopArmed = false
        override fun armBackstop() { backstopArmed = true }
        override fun disarmBackstop() { backstopArmed = false }
    }

    private fun TestScope.scheduler(hooks: FakeHooks) = DiscoveryScheduler(
        scope = backgroundScope,
        now = { testScheduler.currentTime },
        hooks = hooks,
    )

    private val window = DiscoveryScheduler.WINDOW_MS
    private val pauses = DiscoveryScheduler.PAUSES_MS

    @Test
    fun `start opens a window that is closed after the window length`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        runCurrent()
        assertEquals(listOf(0L), hooks.opens)
        assertTrue(s.isWindowOpen)

        advanceTimeBy(window - 1)
        assertTrue(hooks.lockHeld)
        advanceTimeBy(1)
        runCurrent()
        assertEquals(listOf(window), hooks.closes)
        assertFalse(s.isWindowOpen)
        assertFalse(hooks.lockHeld)
    }

    @Test
    fun `pauses between unsuccessful windows grow and then stay at the cap`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        runCurrent()
        // Run through more windows than there are pause steps.
        val windows = pauses.size + 2
        var expected = 0L
        val expectedOpens = mutableListOf<Long>()
        repeat(windows) { i ->
            expectedOpens += expected
            expected += window + pauses[i.coerceAtMost(pauses.lastIndex)]
        }
        advanceTimeBy(expectedOpens.last() + 1)
        runCurrent()
        assertEquals(expectedOpens, hooks.opens)
    }

    @Test
    fun `lock is held only a small share of a long disconnected period`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)
        val day = 24 * 60 * 60 * 1000L

        s.trigger(Trigger.START)
        advanceTimeBy(day)
        runCurrent()

        // Once the pauses reach the cap, a window runs every 15.5 min, i.e.
        // the lock is held ~3% of the time (it used to be held 100%).
        assertTrue("lock held ${hooks.lockHeldMs} ms in a day", hooks.lockHeldMs < day / 25)
        assertTrue(s.isRunning)
    }

    @Test
    fun `peer found ends the window early`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        advanceTimeBy(2_000)
        s.onPeerFound()
        runCurrent()

        assertEquals(listOf(2_000L), hooks.closes)
        assertFalse(s.isWindowOpen)
    }

    @Test
    fun `connecting stops the loop and closes an open window at once`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        advanceTimeBy(5_000)
        hooks.connected = true
        s.onConnected()

        assertEquals(listOf(5_000L), hooks.closes)
        assertFalse(s.isRunning)
        advanceTimeBy(60 * 60 * 1000L)
        runCurrent()
        assertEquals(1, hooks.opens.size)
        assertFalse(hooks.lockHeld)
    }

    @Test
    fun `connection established during a pause stops further windows`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        advanceTimeBy(window + 1_000)
        hooks.connected = true
        s.onConnected()
        advanceTimeBy(60 * 60 * 1000L)
        runCurrent()

        assertEquals(1, hooks.opens.size)
        assertEquals(1, hooks.closes.size)
    }

    @Test
    fun `triggers are ignored while connected`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)
        hooks.connected = true

        Trigger.entries.forEach { s.trigger(it) }
        runCurrent()

        assertTrue(hooks.opens.isEmpty())
        assertFalse(s.isRunning)
    }

    @Test
    fun `an urgent trigger during a long pause opens a window now and resets the backoff`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        runCurrent()
        // Let several windows fail so the pause is long.
        advanceTimeBy(window + pauses[0] + window + pauses[1] + window + 1_000)
        runCurrent()
        val opensBefore = hooks.opens.size

        val t = testScheduler.currentTime
        s.trigger(Trigger.APP_FOREGROUND)
        runCurrent()
        assertEquals(opensBefore + 1, hooks.opens.size)
        assertEquals(t, hooks.opens.last())

        // Backoff restarted: the next window follows after the first pause.
        advanceTimeBy(window + pauses[0])
        runCurrent()
        assertEquals(t + window + pauses[0], hooks.opens.last())
    }

    @Test
    fun `urgent triggers do not restart an open window, a network change restarts discovery in place`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        advanceTimeBy(10_000)
        s.trigger(Trigger.APP_FOREGROUND)
        s.trigger(Trigger.CONNECTION_LOST)
        s.trigger(Trigger.SCREEN_ON)
        runCurrent()
        assertEquals(1, hooks.opens.size)

        s.trigger(Trigger.NETWORK_CHANGED)
        runCurrent()
        // Discovery restarted on the new network without letting go of the lock...
        assertEquals(listOf(0L, 10_000L), hooks.opens)
        assertTrue(hooks.closes.isEmpty())
        // ...but the window keeps its original deadline.
        advanceTimeBy(window - 10_000L)
        runCurrent()
        assertEquals(listOf(window), hooks.closes)
    }

    @Test
    fun `a flapping network cannot keep the window open`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        runCurrent()
        // A network change every 10 s for an hour.
        repeat(360) {
            advanceTimeBy(10_000)
            s.trigger(Trigger.NETWORK_CHANGED)
            runCurrent()
        }
        s.stop()

        assertTrue("held ${hooks.longestHoldMs} ms in a row", hooks.longestHoldMs <= window)
        assertTrue(hooks.closes.size > 50)
    }

    @Test
    fun `screen on soon after a window is deferred, not dropped, and cuts a long pause`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        // Fail windows until the pause is at the cap.
        var t = 0L
        pauses.forEach { p -> t += window + p }
        advanceTimeBy(t + window + 20_000) // 20 s into a 15 min pause
        runCurrent()
        val opens = hooks.opens.size
        val endedAt = hooks.closes.last()

        s.trigger(Trigger.SCREEN_ON)
        runCurrent()
        assertEquals(opens, hooks.opens.size) // not at once: a window just ended

        advanceTimeBy(DiscoveryScheduler.SCREEN_ON_MIN_GAP_MS)
        runCurrent()
        assertEquals(opens + 1, hooks.opens.size)
        assertEquals(endedAt + DiscoveryScheduler.SCREEN_ON_MIN_GAP_MS, hooks.opens.last())

        // The backoff was reset: the next pause is the first one again.
        advanceTimeBy(window + pauses[0])
        runCurrent()
        assertEquals(endedAt + DiscoveryScheduler.SCREEN_ON_MIN_GAP_MS + window + pauses[0], hooks.opens.last())
    }

    @Test
    fun `screen on long after the last window opens one at once`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        // Windows: 0-30 s, 60-90 s, 150-180 s, then a 120 s pause until 300 s.
        s.trigger(Trigger.START)
        advanceTimeBy(241_000) // 61 s after the 3rd window ended
        runCurrent()
        assertEquals(3, hooks.opens.size)
        s.trigger(Trigger.SCREEN_ON)
        runCurrent()
        assertEquals(listOf(0L, 60_000L, 150_000L, 241_000L), hooks.opens)
    }

    @Test
    fun `backstop is armed after a failed window, opens a window, and is cancelled on connect`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        runCurrent()
        assertFalse(hooks.backstopArmed)
        advanceTimeBy(window + 1_000)
        runCurrent()
        assertTrue(hooks.backstopArmed)

        // Phone was asleep: the alarm fires in the middle of a pause.
        s.trigger(Trigger.BACKSTOP)
        runCurrent()
        assertEquals(2, hooks.opens.size)
        s.trigger(Trigger.BACKSTOP) // a window is open: no restart
        runCurrent()
        assertEquals(2, hooks.opens.size)

        hooks.connected = true
        s.onConnected()
        assertFalse(hooks.backstopArmed)
    }

    @Test
    fun `demand opens a window only when none ran recently and keeps the backoff`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        // Fail enough windows to reach a 5-minute pause.
        advanceTimeBy(window + pauses[0] + window + pauses[1] + window + pauses[2] + window + 1_000)
        runCurrent()
        val opens = hooks.opens.size

        s.trigger(Trigger.DEMAND) // window ended 1 s ago
        runCurrent()
        assertEquals(opens, hooks.opens.size)

        advanceTimeBy(DiscoveryScheduler.DEMAND_MIN_GAP_MS)
        s.trigger(Trigger.DEMAND)
        runCurrent()
        assertEquals(opens + 1, hooks.opens.size)
        val demandAt = hooks.opens.last()

        // Backoff was not reset: the following pause is the 5th step, not the 1st.
        advanceTimeBy(window + pauses[4])
        runCurrent()
        assertEquals(demandAt + window + pauses[4], hooks.opens.last())
    }

    @Test
    fun `reconnect exhausted only revives a stopped loop`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        advanceTimeBy(window + 1_000)
        runCurrent()
        s.trigger(Trigger.RECONNECT_EXHAUSTED)
        runCurrent()
        assertEquals(1, hooks.opens.size) // loop already running: no extra window

        hooks.connected = true
        s.onConnected()
        hooks.connected = false
        s.trigger(Trigger.RECONNECT_EXHAUSTED)
        runCurrent()
        assertEquals(2, hooks.opens.size)
    }

    @Test
    fun `stop closes an open window and schedules nothing more`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)

        s.trigger(Trigger.START)
        advanceTimeBy(1_000)
        s.stop()
        assertFalse(hooks.lockHeld)
        advanceTimeBy(60 * 60 * 1000L)
        runCurrent()
        assertEquals(1, hooks.opens.size)
    }

    @Test
    fun `every open is matched by a close across many trigger interleavings`() = runTest {
        val hooks = FakeHooks(this)
        val s = scheduler(hooks)
        val triggers = Trigger.entries
        val random = java.util.Random(42)

        repeat(500) {
            when (random.nextInt(6)) {
                0 -> s.trigger(triggers[random.nextInt(triggers.size)])
                1 -> s.onPeerFound()
                2 -> { hooks.connected = true; s.onConnected() }
                3 -> hooks.connected = false
                else -> advanceTimeBy(random.nextInt(120_000).toLong())
            }
            runCurrent()
            assertEquals(s.isWindowOpen, hooks.lockHeld)
        }
        s.stop()
        assertFalse(hooks.lockHeld)
    }
}
