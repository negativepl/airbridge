package com.airbridge.notification

import android.app.Notification
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.service.notification.StatusBarNotification
import com.airbridge.protocol.Message
import com.airbridge.service.AirbridgeService
import kotlin.math.abs

/**
 * Live Updates of other apps (a delivery, a ride, a timer): the notifications
 * Android itself promotes to a chip in the status bar. The Mac shows them as
 * Live Activities.
 *
 * Only what the system promoted counts (FLAG_PROMOTED_ONGOING, Android 16 QPR1
 * and newer). Other ongoing notifications are mostly noise, and makers with a
 * system of their own (Samsung's Now Bar) need not set the flag at all.
 */
object LiveUpdates {
    /** Between two updates of the same activity; a download reports far more often. */
    const val MIN_INTERVAL_MS = 1000L

    // Not public in the SDK; Notification.getShortCriticalText() needs API 36.
    private const val EXTRA_SHORT_CRITICAL_TEXT = "android.shortCriticalText"

    private class Entry(var update: Message.LiveUpdate, var sentAt: Long, var pending: Boolean = false)

    /** sbn.key → what the phone shows now. Main thread only. */
    private val active = LinkedHashMap<String, Entry>()
    private val main = Handler(Looper.getMainLooper())

    fun isLiveUpdate(flags: Int): Boolean =
        flags and Notification.FLAG_PROMOTED_ONGOING != 0 && flags and Notification.FLAG_GROUP_SUMMARY == 0

    /** From the listener, on any thread. */
    fun onPosted(update: Message.LiveUpdate) {
        main.post {
            val now = SystemClock.elapsedRealtime()
            val entry = active[update.key]
            if (entry == null) {
                active[update.key] = Entry(update, now)
                AirbridgeService.sendLiveUpdate(update)
                return@post
            }
            val changed = update.copy(timerAt = steadyTimer(entry.update.timerAt, update.timerAt))
            if (entry.update == changed) return@post
            entry.update = changed
            if (entry.pending) return@post
            val wait = entry.sentAt + MIN_INTERVAL_MS - now
            if (wait <= 0) {
                send(entry)
            } else {
                entry.pending = true
                main.postDelayed({
                    entry.pending = false
                    if (active[update.key] === entry) send(entry)
                }, wait)
            }
        }
    }

    private fun send(entry: Entry) {
        entry.sentAt = SystemClock.elapsedRealtime()
        AirbridgeService.sendLiveUpdate(entry.update)
    }

    /** Gone, or posted again as an ordinary notification. */
    fun onRemoved(key: String) {
        main.post { if (active.remove(key) != null) AirbridgeService.sendLiveUpdateEnded(key) }
    }

    /** The listener (re)connected: whatever ended meanwhile has to end on the Mac as well. */
    fun keepOnly(keys: Set<String>) {
        main.post { (active.keys - keys).forEach { onRemoved(it) } }
    }

    /** For a Mac that has just connected. Main thread only. */
    fun current(): List<Message.LiveUpdate> = active.values.map { it.update }

    /** Reads a promoted notification; null when it has nothing to show. */
    fun read(context: Context, sbn: StatusBarNotification, appName: String, appIcon: String): Message.LiveUpdate? {
        val n = sbn.notification ?: return null
        val extras = n.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val max = extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0)
        val indeterminate = extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false)
        val chronometer = extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER, false)
        val update = Message.LiveUpdate(
            key = sbn.key,
            packageName = sbn.packageName,
            appName = appName,
            title = title,
            text = text,
            shortText = extras.getCharSequence(EXTRA_SHORT_CRITICAL_TEXT)?.toString()?.trim().orEmpty(),
            progress = if (indeterminate) null else progressFraction(extras.getInt(Notification.EXTRA_PROGRESS, 0), max),
            timerAt = if (chronometer) n.`when` else 0L,
            countsDown = chronometer && extras.getBoolean(Notification.EXTRA_CHRONOMETER_COUNT_DOWN, false),
            appIcon = appIcon,
        ).withMetrics(LiveMetrics.read(context, n))
        val isEmpty = update.title.isEmpty() && update.text.isEmpty() && update.shortText.isEmpty() &&
            update.progress == null && update.timerAt == 0L
        return if (isEmpty) null else update
    }

    /**
     * A stopwatch's start is given in time since boot. Turned into a date it
     * comes out a few milliseconds different each time, which is no change.
     */
    fun steadyTimer(old: Long, new: Long): Long = if (new != 0L && abs(new - old) < 1000) old else new

    /** 0…1, or null for a notification without progress. */
    fun progressFraction(progress: Int, max: Int): Double? =
        if (max <= 0) null else (progress.toDouble() / max).coerceIn(0.0, 1.0)
}
