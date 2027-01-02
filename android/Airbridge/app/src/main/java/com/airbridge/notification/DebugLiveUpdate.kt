package com.airbridge.notification

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import com.airbridge.R

/**
 * A made-up delivery for debug builds, so Live Updates can be tried on the Mac
 * without ordering anything. Takes the same path as another app's:
 *
 *   adb shell am start-foreground-service -n com.airbridge/.service.AirbridgeService \
 *       -a com.airbridge.action.DEBUG_LIVE_UPDATE --ei minutes 12 --ei p 40
 *   … -a com.airbridge.action.DEBUG_LIVE_UPDATE --ei minutes -1     (delivered)
 */
object DebugLiveUpdate {
    const val TAG = "airbridge_debug_live_update"
    private const val ID = 4712
    private const val CHANNEL = "debug_live_update"

    fun post(context: Context, minutes: Int, percent: Int) {
        val nm = context.getSystemService(NotificationManager::class.java)
        if (minutes < 0) {
            nm.cancel(TAG, ID)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.BAKLAVA || Build.VERSION.SDK_INT_FULL < Build.VERSION_CODES_FULL.BAKLAVA_1) return
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Debug live update", NotificationManager.IMPORTANCE_DEFAULT)
            .apply { setSound(null, null) })
        nm.notify(TAG, ID, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Przyjazd za $minutes min")
            .setContentText("Zamówienie jest w trakcie dostawy")
            .setShortCriticalText("$minutes min")
            .setStyle(Notification.ProgressStyle().setProgress(percent))
            .setRequestPromotedOngoing(true)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build())
    }
}
