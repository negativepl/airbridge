package com.airbridge.clipboard

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.Log
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Invisible window for [ClipboardReader] over apps that hide overlays: it reads
 * the clipboard once it has the focus and closes.
 */
class ClipboardReadActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Started too late: nobody waits for the answer any more.
        if (pending == null) finish()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || isFinishing) return
        pending?.complete(ClipboardReader.currentClip(this))
        finish()
    }

    companion object {
        private const val TAG = "ClipboardReadActivity"
        private const val TIMEOUT_MS = 1_200L

        /** The read in progress. Main thread only. */
        private var pending: CompletableDeferred<ClipboardRead>? = null

        /** Null when the window did not get the focus in time. Call on the main thread. */
        suspend fun read(context: Context): ClipboardRead? {
            val result = CompletableDeferred<ClipboardRead>()
            pending = result
            return try {
                context.startActivity(
                    Intent(context, ClipboardReadActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
                )
                withTimeoutOrNull(TIMEOUT_MS) { result.await() }
            } catch (e: RuntimeException) {
                // A cancelled read passes through as such.
                if (e is kotlinx.coroutines.CancellationException) throw e
                Log.w(TAG, "Clipboard window could not be started", e)
                null
            } finally {
                pending = null
            }
        }
    }
}
