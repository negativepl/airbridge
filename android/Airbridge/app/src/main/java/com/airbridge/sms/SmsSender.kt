package com.airbridge.sms

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SmsManager
import android.util.Log
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger

/**
 * Sends an SMS and waits for the phone to say whether it left. Handing the
 * message over says nothing of that: with the radio off it "succeeded" too.
 */
internal class SmsSender(private val context: Context) {

    /** Null once sent, else one of the reasons below. */
    suspend fun send(address: String, body: String): String? {
        if (context.checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            return ERROR_PERMISSION
        }
        val outcome = CompletableDeferred<String?>()
        val action = "${context.packageName}.SMS_SENT.${UUID.randomUUID()}"
        val waiting = AtomicInteger()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (resultCode != Activity.RESULT_OK) {
                    Log.w(TAG, "SMS not sent, result $resultCode")
                    outcome.complete(errorFor(resultCode))
                } else if (waiting.decrementAndGet() == 0) {
                    outcome.complete(null)
                }
            }
        }
        ContextCompat.registerReceiver(context, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
        try {
            @Suppress("DEPRECATION")
            val manager = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                context.getSystemService(SmsManager::class.java)
            } else {
                SmsManager.getDefault()
            }
            val parts = manager.divideMessage(body)
            waiting.set(parts.size)
            val sent = ArrayList(parts.indices.map { part ->
                PendingIntent.getBroadcast(
                    context, part, Intent(action).setPackage(context.packageName),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT
                )
            })
            if (parts.size == 1) {
                manager.sendTextMessage(address, null, body, sent[0], null)
            } else {
                manager.sendMultipartTextMessage(address, null, parts, sent, null)
            }
            // A plain null would read as "sent"; the timeout has its own answer.
            return withTimeoutOrNull(CONFIRM_TIMEOUT_MS) { outcome.await() ?: SENT }
                .let { if (it == SENT) null else it ?: ERROR_UNCONFIRMED }
        } catch (e: IllegalArgumentException) {
            Log.e(TAG, "SMS rejected", e)
            return ERROR_FAILED
        } catch (e: SecurityException) {
            Log.e(TAG, "SMS rejected", e)
            return ERROR_FAILED
        } finally {
            context.unregisterReceiver(receiver)
        }
    }

    companion object {
        private const val TAG = "SmsSender"
        private const val SENT = "sent"
        private const val CONFIRM_TIMEOUT_MS = 45_000L

        // The Mac knows these words.
        const val ERROR_PERMISSION = "permission"
        const val ERROR_NO_SERVICE = "no_service"
        const val ERROR_UNCONFIRMED = "unconfirmed"
        const val ERROR_FAILED = "failed"

        internal fun errorFor(resultCode: Int): String = when (resultCode) {
            SmsManager.RESULT_ERROR_RADIO_OFF,
            SmsManager.RESULT_ERROR_NO_SERVICE,
            SmsManager.RESULT_RADIO_NOT_AVAILABLE,
            // What Android 12 gives in airplane mode.
            SmsManager.RESULT_RIL_RADIO_NOT_AVAILABLE,
            SmsManager.RESULT_RIL_NETWORK_NOT_READY -> ERROR_NO_SERVICE
            else -> ERROR_FAILED
        }
    }
}
