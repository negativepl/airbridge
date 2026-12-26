package com.airbridge.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.edit
import com.airbridge.BuildConfig
import com.airbridge.security.PairedDeviceStore

/**
 * Starts the service again after an app update, which stops it, and after the
 * phone restarts (once it is first unlocked). Otherwise the Mac would stay
 * disconnected until someone opens the app. The system allows starting a
 * foreground service of the connectedDevice type from the background for both
 * broadcasts.
 */
class ResumeReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (!isResumeAction(intent.action)) return
        val resume = shouldResume(
            demo = BuildConfig.DEMO,
            hasPairedMac = PairedDeviceStore(context).getAll().isNotEmpty(),
            stoppedByUser = isStoppedByUser(context),
            autoConnect = context.getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE).getBoolean("auto_connect", true),
        )
        Log.i(TAG, "${intent.action}: resuming the service: $resume")
        if (!resume) return
        try {
            context.startForegroundService(
                Intent(context, AirbridgeService::class.java).setAction(AirbridgeService.ACTION_START_DISCOVERY)
            )
        } catch (e: IllegalStateException) {
            // Refused by the system (ForegroundServiceStartNotAllowedException
            // on API 31+): the connection comes back when the app is opened.
            Log.w(TAG, "The system refused to start the service", e)
        }
    }

    companion object {
        private const val TAG = "ResumeReceiver"
        private const val PREFS = "airbridge_service"
        private const val KEY_STOPPED_BY_USER = "stopped_by_user"

        internal fun isResumeAction(action: String?): Boolean =
            action == Intent.ACTION_MY_PACKAGE_REPLACED || action == Intent.ACTION_BOOT_COMPLETED

        /**
         * Nothing to connect to without a paired Mac, and a disconnect chosen on
         * this phone outlives an update and a restart. With connecting
         * automatically turned off in Settings, the app waits to be opened.
         */
        internal fun shouldResume(demo: Boolean, hasPairedMac: Boolean, stoppedByUser: Boolean, autoConnect: Boolean): Boolean =
            !demo && hasPairedMac && !stoppedByUser && autoConnect

        private fun isStoppedByUser(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_STOPPED_BY_USER, false)

        /** Kept by the service: true from Disconnect on this phone until the service starts again. */
        fun setStoppedByUser(context: Context, stopped: Boolean) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit { putBoolean(KEY_STOPPED_BY_USER, stopped) }
        }
    }
}
