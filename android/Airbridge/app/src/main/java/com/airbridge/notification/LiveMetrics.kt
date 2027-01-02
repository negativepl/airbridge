package com.airbridge.notification

import android.app.Notification
import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.text.format.DateFormat
import com.airbridge.protocol.Message
import java.text.NumberFormat
import java.time.Duration
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/**
 * One value of a notification in Android 17's MetricStyle. Clock shows its
 * stopwatch and timer this way: no title or text, only labelled values.
 * Either [timerAt] (a running one, the moment it counts from or down to) or
 * [value] is set.
 */
data class LiveMetric(
    val label: String,
    val value: String = "",
    val timerAt: Long = 0L,
    val countsDown: Boolean = false,
)

object LiveMetrics {
    /** The metrics of a notification, the one the phone puts in its status bar first. */
    fun read(context: Context, notification: Notification): List<LiveMetric> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.CINNAMON_BUN) return emptyList()
        // Made by another app, so anything may be missing in it.
        val style = try {
            Notification.Builder.recoverBuilder(context, notification).style as? Notification.MetricStyle
        } catch (e: Exception) {
            null
        } ?: return emptyList()
        val critical = style.criticalMetric
        return style.metrics.sortedByDescending { it == critical }.mapNotNull { metric ->
            val label = metric.label.toString().trim()
            when (val value = metric.value) {
                is Notification.Metric.TimeDifference -> {
                    val zero = value.zeroTime?.toEpochMilli()
                        ?: value.zeroElapsedRealtime?.let { System.currentTimeMillis() - SystemClock.elapsedRealtime() + it }
                    when {
                        zero != null -> LiveMetric(label, timerAt = zero, countsDown = value.isTimer)
                        else -> value.pausedDuration?.let { LiveMetric(label, clock(it)) }
                    }
                }
                is Notification.Metric.FixedInt -> LiveMetric(label, withUnit(NumberFormat.getInstance().format(value.value), value.unit))
                is Notification.Metric.FixedFloat -> LiveMetric(label, withUnit(
                    NumberFormat.getInstance().apply {
                        maximumFractionDigits = value.maxFractionDigits
                        minimumFractionDigits = value.minFractionDigits
                    }.format(value.value), value.unit))
                is Notification.Metric.FixedText -> LiveMetric(label, withUnit(value.value, value.unit))
                is Notification.Metric.FixedTime ->
                    LiveMetric(label, value.value.format(DateTimeFormatter.ofPattern(if (DateFormat.is24HourFormat(context)) "H:mm" else "h:mm a")))
                is Notification.Metric.FixedDate ->
                    LiveMetric(label, value.value.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)))
                else -> null
            }
        }
    }

    private fun withUnit(value: CharSequence, unit: CharSequence?): String =
        if (unit.isNullOrBlank()) value.toString().trim() else "${value.toString().trim()} ${unit.toString().trim()}"

    /** "1:05", "1:02:05": as a stopwatch shows it. */
    fun clock(duration: Duration): String {
        val seconds = duration.seconds.coerceAtLeast(0)
        val (h, m, s) = Triple(seconds / 3600, seconds / 60 % 60, seconds % 60)
        return if (h > 0) String.format(Locale.ROOT, "%d:%02d:%02d", h, m, s) else String.format(Locale.ROOT, "%d:%02d", m, s)
    }
}

/**
 * Fills in from the metrics what the notification does not say itself: the
 * first label is the title, its value goes to the menu bar, the rest is text.
 */
fun Message.LiveUpdate.withMetrics(metrics: List<LiveMetric>): Message.LiveUpdate {
    val first = metrics.firstOrNull() ?: return this
    // Another running time cannot be written down: it would stand still.
    val rest = metrics.drop(1).filter { it.value.isNotEmpty() }.map { if (it.label.isEmpty()) it.value else "${it.label}: ${it.value}" }
    val lines = (listOf(first.value).filter { it.isNotEmpty() } + rest).joinToString(", ")
    return copy(
        title = title.ifEmpty { first.label },
        text = text.ifEmpty { lines },
        shortText = shortText.ifEmpty { first.value },
        timerAt = if (timerAt == 0L) first.timerAt else timerAt,
        countsDown = if (timerAt == 0L) first.countsDown else countsDown,
    )
}
