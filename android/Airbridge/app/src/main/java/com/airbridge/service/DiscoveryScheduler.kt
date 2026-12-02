package com.airbridge.service

import android.util.Log
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Decides when the phone looks for the Mac while it is disconnected.
 *
 * Discovery used to run continuously for as long as the connection was down,
 * holding a Wi-Fi multicast lock the whole time. With the Mac asleep or the
 * phone away from home that meant hours of the lock: every mDNS, SSDP and ARP
 * packet on the network woke the CPU (measured: one lock held for ~20 h,
 * ~75 000 `wlan_rx_wake` wakeups a day).
 *
 * Instead, discovery runs in short **windows** of [windowMs]. Only a window
 * holds the multicast lock (and a short CPU wake lock, so it ends on time).
 * Between windows nothing is held, and the pauses grow along [pausesMs] while
 * the Mac stays out of reach. Pauses are measured with coroutine `delay`,
 * which does not advance while the CPU is suspended, so a phone that is asleep
 * does not open windows from the pauses. While a sleeping phone stays
 * disconnected, a wall-clock backstop ([Hooks.armBackstop], an inexact alarm
 * every [BACKSTOP_MS]) opens a window, so a Mac that wakes up while the
 * phone's screen is off is still found within that time.
 *
 * Events that make a connection likely or wanted open a window at once and
 * restart the pause sequence: the service starting, a network change, the app
 * coming to the foreground, the screen turning on and an established session
 * dropping. Weaker signals ([Trigger.DEMAND], e.g. a notification that could
 * not be relayed) only open a window if none ran recently.
 *
 * Not thread-safe: every call, and [scope], must use one thread (the service
 * uses the main thread).
 */
class DiscoveryScheduler(
    private val scope: CoroutineScope,
    private val now: () -> Long,
    private val hooks: Hooks,
    private val windowMs: Long = WINDOW_MS,
    private val pausesMs: List<Long> = PAUSES_MS,
    private val screenOnMinGapMs: Long = SCREEN_ON_MIN_GAP_MS,
    private val demandMinGapMs: Long = DEMAND_MIN_GAP_MS,
) {
    interface Hooks {
        /** Whether an authenticated session to the Mac exists. */
        fun isConnected(): Boolean

        /** Start (or restart) a discovery window: lock, unicast probe, mDNS. */
        fun openWindow()

        /** End the window: stop mDNS and release everything it held. */
        fun closeWindow()

        /** (Re)arm the wall-clock backstop that delivers [Trigger.BACKSTOP]. */
        fun armBackstop()

        /** Cancel the backstop (connected, or the service stops). */
        fun disarmBackstop()
    }

    enum class Trigger {
        /** Service created or the app asked for discovery. */
        START,

        /** The default network changed; the old discovery is on a dead network. */
        NETWORK_CHANGED,

        /** The app came to the foreground: the user expects a connection now. */
        APP_FOREGROUND,

        /** The screen turned on: the user is about to use the phone. */
        SCREEN_ON,

        /** An authenticated session just dropped (Mac asleep, moved, restarted). */
        CONNECTION_LOST,

        /** Something wanted the Mac (e.g. a notification to relay). Rate limited. */
        DEMAND,

        /** The WebSocket gave up on its cached host; make sure discovery is scheduled. */
        RECONNECT_EXHAUSTED,

        /** The wall-clock backstop fired while the phone may have been asleep. */
        BACKSTOP,
    }

    companion object {
        private const val TAG = "DiscoveryScheduler"

        /** A resolve on a reachable Mac takes a second or two; 30 s leaves room for Wi-Fi to settle. */
        const val WINDOW_MS = 30_000L

        /** Pauses after the 1st, 2nd, ... unsuccessful window; the last one repeats. */
        val PAUSES_MS = listOf(30_000L, 60_000L, 120_000L, 300_000L, 600_000L, 900_000L)

        /** The screen turns on often; one window per minute is enough. */
        const val SCREEN_ON_MIN_GAP_MS = 60_000L

        /** Notifications can arrive in bursts; one extra window per two minutes. */
        const val DEMAND_MIN_GAP_MS = 120_000L

        /**
         * Longest real time a disconnected phone goes without a window, even
         * asleep. Doze may stretch it (while-idle alarms are throttled to
         * roughly one per 9 min there), which is acceptable.
         */
        const val BACKSTOP_MS = 15 * 60_000L
    }

    private var job: Job? = null
    private var windowOpen = false
    private var windowEnd: CompletableDeferred<Unit>? = null
    private var failedWindows = 0
    private var lastWindowEndedAt: Long? = null

    /** True while a discovery window holds the multicast lock. Exposed for tests and logs. */
    val isWindowOpen: Boolean get() = windowOpen

    /** True while windows are scheduled (open or waiting out a pause). */
    val isRunning: Boolean get() = job?.isActive == true

    fun trigger(trigger: Trigger) {
        if (hooks.isConnected()) return
        when (trigger) {
            Trigger.NETWORK_CHANGED -> {
                failedWindows = 0
                if (windowOpen) {
                    // The running discovery belongs to the old network:
                    // restart it in place, but keep the window's deadline, so
                    // a network that keeps flapping cannot hold the locks
                    // past the window.
                    hooks.openWindow()
                } else {
                    launchLoop(trigger)
                }
            }
            Trigger.START, Trigger.APP_FOREGROUND, Trigger.CONNECTION_LOST -> {
                failedWindows = 0
                if (!windowOpen) launchLoop(trigger)
            }
            Trigger.SCREEN_ON -> {
                if (windowOpen) return
                failedWindows = 0
                // Too soon after the last window: not dropped, but deferred to
                // the end of the gap (instead of waiting out a long pause).
                val endedAt = lastWindowEndedAt
                val wait = if (endedAt == null) 0L else (screenOnMinGapMs - (now() - endedAt)).coerceAtLeast(0L)
                launchLoop(trigger, wait)
            }
            Trigger.DEMAND -> {
                if (windowOpen || endedWithin(demandMinGapMs)) return
                launchLoop(trigger)
            }
            Trigger.BACKSTOP -> {
                // Keeps the backoff: it only guarantees an upper bound.
                if (!windowOpen) launchLoop(trigger)
            }
            Trigger.RECONNECT_EXHAUSTED -> {
                // Normally the loop is already running (it only stops once
                // connected). This is a safety net, not a reason for an extra
                // window — doing one here could spin with a failing probe.
                if (!isRunning) launchLoop(trigger)
            }
        }
    }

    /**
     * The Mac was found during the current window. Ends the window early so
     * the multicast and CPU locks go back before the connection completes.
     */
    fun onPeerFound() {
        windowEnd?.complete(Unit)
    }

    /** An authenticated session exists: stop looking and forget the backoff. */
    fun onConnected() {
        cancelLoop()
        hooks.disarmBackstop()
        failedWindows = 0
        lastWindowEndedAt = null
    }

    /** Service shutdown. */
    fun stop() {
        cancelLoop()
        hooks.disarmBackstop()
    }

    private fun endedWithin(gapMs: Long): Boolean {
        val endedAt = lastWindowEndedAt ?: return false
        return now() - endedAt < gapMs
    }

    private fun cancelLoop() {
        job?.cancel()
        job = null
        windowEnd = null
        // Closed here, synchronously, rather than in a `finally` of the
        // cancelled coroutine: that `finally` would run later, after a new
        // window may already have started, and stop the new discovery.
        if (windowOpen) {
            windowOpen = false
            hooks.closeWindow()
        }
    }

    private fun launchLoop(reason: Trigger, initialDelayMs: Long = 0L) {
        // An open window is not closed here: the new loop's openWindow()
        // restarts discovery in place, without a close/open churn.
        job?.cancel()
        Log.d(TAG, "Discovery window requested ($reason), failed windows so far: $failedWindows")
        job = scope.launch {
            if (initialDelayMs > 0) delay(initialDelayMs)
            while (!hooks.isConnected()) {
                val end = CompletableDeferred<Unit>()
                windowEnd = end
                windowOpen = true
                hooks.openWindow()
                withTimeoutOrNull(windowMs) { end.await() }
                windowEnd = null
                windowOpen = false
                hooks.closeWindow()
                if (hooks.isConnected()) break
                val pause = pausesMs[failedWindows.coerceAtMost(pausesMs.lastIndex)]
                failedWindows++
                lastWindowEndedAt = now()
                hooks.armBackstop()
                Log.d(TAG, "Mac not connected after the window, next window in ${pause / 1000} s")
                delay(pause)
            }
        }
    }
}
