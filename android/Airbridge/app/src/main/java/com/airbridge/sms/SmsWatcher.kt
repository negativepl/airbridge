package com.airbridge.sms

import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.Telephony
import android.util.Log

/** Says when the phone's SMS changed (received, sent, read, deleted), and when its contacts did. */
internal class SmsWatcher(
    private val context: Context,
    private val onSmsChanged: () -> Unit,
    private val onContactsChanged: () -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private var started = false
    private val report = Runnable { onSmsChanged() }

    private val smsObserver = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean) {
            // One SMS changes several rows in a row; one report covers them.
            if (!handler.hasCallbacks(report)) handler.postDelayed(report, SETTLE_MS)
        }
    }
    private val contactsObserver = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean) = onContactsChanged()
    }

    /** Main thread only. Does nothing when already started. */
    fun start() {
        if (started) return
        started = true
        watch(Telephony.Sms.CONTENT_URI, smsObserver)
        // Deleting a whole conversation is announced here instead.
        watch(Telephony.MmsSms.CONTENT_URI, smsObserver)
        watch(ContactsContract.AUTHORITY_URI, contactsObserver)
    }

    fun stop() {
        handler.removeCallbacks(report)
        context.contentResolver.unregisterContentObserver(smsObserver)
        context.contentResolver.unregisterContentObserver(contactsObserver)
        started = false
    }

    private fun watch(uri: Uri, observer: ContentObserver) {
        try {
            context.contentResolver.registerContentObserver(uri, true, observer)
        } catch (e: SecurityException) {
            // A device without that provider: the Mac refreshes on its own then.
            Log.w("SmsWatcher", "Cannot watch ${uri.authority}", e)
        }
    }

    private companion object {
        const val SETTLE_MS = 400L
    }
}
