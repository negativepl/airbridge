package com.airbridge.notification

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import androidx.annotation.RequiresApi
import com.airbridge.R
import java.time.Duration

/**
 * A made-up delivery for debug builds, so Live Updates can be tried on the Mac
 * without ordering anything. Takes the same path as another app's:
 *
 *   adb shell am start-foreground-service -n com.airbridge/.service.AirbridgeService \
 *       -a com.airbridge.action.DEBUG_LIVE_UPDATE --ei minutes 12 --ei p 40
 *   … -a com.airbridge.action.DEBUG_LIVE_UPDATE --ei minutes -1     (delivered)
 *   … --es title "Almost there" --es text "…" --es short "Get ready"    (any words)
 *   … --es kind stopwatch | timer | paused --ei minutes 2           (as Clock shows them, Android 17)
 */
object DebugLiveUpdate {
    const val TAG = "airbridge_debug_live_update"
    private const val ID = 4712
    private const val CHANNEL = "debug_live_update"

    fun post(context: Context, minutes: Int, percent: Int, kind: String?, words: Bundle?) {
        val nm = context.getSystemService(NotificationManager::class.java)
        if (minutes < 0) {
            nm.cancel(TAG, ID)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.BAKLAVA || Build.VERSION.SDK_INT_FULL < Build.VERSION_CODES_FULL.BAKLAVA_1) return
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Debug live update", NotificationManager.IMPORTANCE_DEFAULT)
            .apply { setSound(null, null) })
        if (kind != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.CINNAMON_BUN) {
            nm.notify(TAG, ID, metric(context, minutes, kind))
            return
        }
        nm.notify(TAG, ID, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(words?.getString("title") ?: "Przyjazd za $minutes min")
            .setContentText(words?.getString("text") ?: "Zamówienie jest w trakcie dostawy")
            .setShortCriticalText(words?.getString("short") ?: "$minutes min")
            .setStyle(Notification.ProgressStyle().setProgress(percent))
            .setRequestPromotedOngoing(true)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build())
    }

    @RequiresApi(Build.VERSION_CODES.CINNAMON_BUN)
    private fun metric(context: Context, minutes: Int, kind: String): Notification {
        val length = Duration.ofMinutes(minutes.toLong())
        val format = Notification.Metric.TimeDifference.FORMAT_CHRONOMETER
        val now = SystemClock.elapsedRealtime()
        val value = when (kind) {
            "timer" -> Notification.Metric.TimeDifference.forTimer(now + length.toMillis(), format)
            "paused" -> Notification.Metric.TimeDifference.forPausedStopwatch(length, format)
            else -> Notification.Metric.TimeDifference.forStopwatch((now - length.toMillis()).coerceAtLeast(0), format)
        }
        return Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setStyle(Notification.MetricStyle().addMetric(Notification.Metric(value, if (kind == "timer") "Minutnik" else "Stoper")))
            .setRequestPromotedOngoing(true)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }
}
