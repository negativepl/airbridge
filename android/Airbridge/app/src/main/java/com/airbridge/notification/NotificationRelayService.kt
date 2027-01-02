package com.airbridge.notification

import android.Manifest
import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import android.util.Base64
import android.util.Log
import androidx.core.graphics.createBitmap
import androidx.core.graphics.scale
import androidx.core.os.BundleCompat
import com.airbridge.service.AirbridgeService
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap

/**
 * Czyta powiadomienia systemowe i (po odsianiu szumu) przekazuje je na Maca przez
 * AirbridgeService. Wymaga uprawnienia BIND_NOTIFICATION_LISTENER_SERVICE (włączane
 * przez użytkownika w ustawieniach systemowych).
 */
class NotificationRelayService : NotificationListenerService() {

    // Ikony apek nie zmieniają się — licz raz per pakiet. ConcurrentHashMap, bo
    // onNotificationPosted może przychodzić z różnych wątków binder poola
    // (worst case przy wyścigu: podwójne zakodowanie ikony — akceptowalne).
    private val iconCache = ConcurrentHashMap<String, String>()

    /** Re-reads the call notifications when a ringing call is answered or ends; one per SIM. API 31+, needs READ_PHONE_STATE. */
    private val callStateCallbacks = mutableListOf<Pair<TelephonyManager, TelephonyCallback>>()

    override fun onListenerConnected() {
        instance = this
        ensureCallStateListener()
        // Those already running when the listener starts are never posted to it.
        val live = try {
            activeNotifications.orEmpty().filter { LiveUpdates.isLiveUpdate(it.notification.flags) }
        } catch (e: SecurityException) {
            return // unbound meanwhile
        }
        LiveUpdates.keepOnly(live.map { it.key }.toSet())
        live.forEach { relayLiveUpdate(it) }
    }

    override fun onListenerDisconnected() {
        removeCallStateListener()
    }

    override fun onDestroy() {
        super.onDestroy()
        if (instance === this) instance = null
        replyActions.clear()
        removeCallStateListener()
    }

    /**
     * Registered once the Phone permission is there: on connect, and again on
     * each call notification, since the permission can be granted later.
     * Before Android 12 the only listener is the deprecated PhoneStateListener;
     * there the notification updates alone drive the Mac.
     */
    private fun ensureCallStateListener() {
        if (callStateCallbacks.isNotEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) return
        val telephony = getSystemService(TelephonyManager::class.java) ?: return
        CallNotifications.activeSubscriptionIds(this).forEach { subId ->
            val perSim = telephony.createForSubscriptionId(subId)
            val callback = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                override fun onCallStateChanged(state: Int) {
                    val active = try {
                        activeNotifications
                    } catch (e: SecurityException) {
                        return // listener unbound meanwhile
                    } ?: return
                    CallNotifications.onCallStateChanged(this@NotificationRelayService, active)
                }
            }
            try {
                perSim.registerTelephonyCallback(mainExecutor, callback)
                callStateCallbacks += perSim to callback
            } catch (e: SecurityException) {
                Log.w("NotificationRelay", "Call state listener refused", e)
            }
        }
    }

    private fun removeCallStateListener() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            callStateCallbacks.forEach { (telephony, callback) -> telephony.unregisterTelephonyCallback(callback) }
        }
        callStateCallbacks.clear()
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        replyActions.remove(sbn.key)
        CallNotifications.onRemoved(sbn.key)
        LiveUpdates.onRemoved(sbn.key)
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        // Calls go to the Mac as calls (with Answer / Decline), not as ordinary
        // notifications. Our own notifications are skipped, except the fake
        // call of a debug build.
        val ownDebugCall = com.airbridge.BuildConfig.DEBUG && sbn.packageName == packageName && sbn.tag == DebugCall.TAG
        if ((sbn.packageName != packageName || ownDebugCall) && CallNotifications.onPosted(this, sbn)) {
            ensureCallStateListener()
            return
        }
        val n = sbn.notification ?: return
        if (LiveUpdates.isLiveUpdate(n.flags)) {
            relayLiveUpdate(sbn)
            return
        }
        // No longer promoted: over as a Live Update.
        LiveUpdates.onRemoved(sbn.key)
        val extras = n.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
        if (!shouldRelayNotification(n.flags, sbn.packageName, packageName, title, text)) return

        val appName = appName(sbn)
        val icon = appIcon(sbn)

        // Akcja z RemoteInput = możliwość odpowiedzi inline (np. WhatsApp).
        val replyAction = n.actions?.firstOrNull { !it.remoteInputs.isNullOrEmpty() }
        if (replyAction != null) {
            replyActions[sbn.key] = replyAction
        } else {
            replyActions.remove(sbn.key)
        }

        AirbridgeService.relayNotification(
            packageName = sbn.packageName,
            appName = appName,
            title = title ?: "",
            text = text ?: "",
            timestamp = sbn.postTime,
            appIcon = icon,
            notificationKey = sbn.key,
            canReply = replyAction != null
        )
    }

    /** Another app's Live Update (or the fake one of a debug build). Our own transfers are on the Mac anyway. */
    private fun relayLiveUpdate(sbn: StatusBarNotification) {
        val ownDebug = com.airbridge.BuildConfig.DEBUG && sbn.tag == DebugLiveUpdate.TAG
        if (sbn.packageName == packageName && !ownDebug) return
        LiveUpdates.read(this, sbn, appName(sbn), appIcon(sbn))?.let { LiveUpdates.onPosted(it) }
    }

    /**
     * The app behind a notification. Android lets a listener look an app up only
     * after that app has posted to it, so for what was already there when the
     * listener started only the notification itself knows.
     */
    private fun appInfo(sbn: StatusBarNotification): ApplicationInfo = try {
        applicationContext.packageManager.getApplicationInfo(sbn.packageName, 0)
    } catch (e: PackageManager.NameNotFoundException) {
        BundleCompat.getParcelable(sbn.notification.extras, EXTRA_APP_INFO, ApplicationInfo::class.java)
            ?.takeIf { it.packageName == sbn.packageName } ?: throw e
    }

    private fun appName(sbn: StatusBarNotification): String = try {
        applicationContext.packageManager.getApplicationLabel(appInfo(sbn)).toString()
    } catch (e: Exception) {
        sbn.packageName
    }

    /** Empty when it cannot be read; then it is tried again next time. */
    private fun appIcon(sbn: StatusBarNotification): String {
        iconCache[sbn.packageName]?.let { return it }
        return try {
            encodeAppIcon(applicationContext.packageManager.getApplicationIcon(appInfo(sbn)))
                .also { if (it.isNotEmpty()) iconCache[sbn.packageName] = it }
        } catch (e: Exception) {
            ""
        }
    }

    /** Wypełnia RemoteInput tekstem i odpala PendingIntent akcji reply na telefonie. */
    private fun fireReply(action: Notification.Action, text: String): Boolean {
        val remoteInputs = action.remoteInputs ?: return false
        val intent = Intent()
        val results = Bundle()
        for (ri in remoteInputs) results.putCharSequence(ri.resultKey, text)
        RemoteInput.addResultsToIntent(remoteInputs, intent, results)
        return try {
            action.actionIntent.send(this, 0, intent)
            true
        } catch (e: PendingIntent.CanceledException) {
            Log.e("NotificationRelay", "reply send failed", e)
            false
        }
    }

    /** Drawable ikony aplikacji → 96px PNG → base64. */
    private fun encodeAppIcon(drawable: Drawable): String {
        val size = 96
        val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            drawable.bitmap.scale(size, size)
        } else {
            val bmp = createBitmap(size, size)
            val canvas = Canvas(bmp)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            bmp
        }
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

    companion object {
        /** Notification.EXTRA_BUILDER_APPLICATION_INFO, not public: who posted it. */
        private const val EXTRA_APP_INFO = "android.appInfo"

        @Volatile
        private var instance: NotificationRelayService? = null

        /** key (sbn.key) → akcja reply z RemoteInput. Trzymane, bo PendingIntenta
         *  nie da się serializować — odpalamy go po stronie telefonu na żądanie.
         *  ConcurrentHashMap: pisane z wątku binder listenera, czytane z wątku
         *  WebSocketa (sendReply). */
        private val replyActions = ConcurrentHashMap<String, Notification.Action>()

        /** Most z AirbridgeService: wpisany na Macu tekst → odpal reply na telefonie. */
        fun sendReply(notificationKey: String, text: String): Boolean {
            val action = replyActions[notificationKey] ?: return false
            return instance?.fireReply(action, text) ?: false
        }
    }
}
