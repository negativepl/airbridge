package com.airbridge.clipboard

import android.app.KeyguardManager
import android.content.ClipboardManager
import android.content.Context
import android.graphics.PixelFormat
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import androidx.core.text.HtmlCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** What a read of the phone's clipboard gave. [wire] is the status the Mac gets. */
sealed class ClipboardRead(val wire: String) {
    /** [sensitive]: marked by the app it was copied in, for example a password. */
    data class Text(val text: String, val sensitive: Boolean) : ClipboardRead("ok")
    data object Empty : ClipboardRead("empty")

    /** An image or another file. */
    data object NotText : ClipboardRead("not_text")
    data object Locked : ClipboardRead("locked")

    /** "Display over other apps" is off. */
    data object NoAccess : ClipboardRead("no_access")

    /** Android gave this app no focus, so no clipboard either. */
    data object Unavailable : ClipboardRead("unavailable")
}

/**
 * Reads the clipboard while another app is on screen, for a Mac that asks.
 *
 * Since Android 10 only the app with the focused window may read it, whatever
 * kind of window that is. So an invisible 1x1 overlay takes the focus for about
 * a tenth of a second: the app underneath keeps running, its keyboard stays up
 * and its selection stays. Some apps (Settings, for one) hide overlays; there
 * an invisible activity does the same, at the price of pausing that app.
 *
 * A locked phone gives its clipboard to nobody.
 */
class ClipboardReader(private val context: Context) {

    private val mutex = Mutex()

    suspend fun read(): ClipboardRead = mutex.withLock {
        withContext(Dispatchers.Main) {
            when {
                isLocked() -> ClipboardRead.Locked
                !Settings.canDrawOverlays(context) -> ClipboardRead.NoAccess
                else -> readThroughOverlay() ?: ClipboardReadActivity.read(context) ?: ClipboardRead.Unavailable
            }
        }
    }

    private fun isLocked(): Boolean =
        context.getSystemService(KeyguardManager::class.java).isDeviceLocked ||
            !context.getSystemService(PowerManager::class.java).isInteractive

    /** Null when the overlay got no focus. */
    private suspend fun readThroughOverlay(): ClipboardRead? {
        val result = CompletableDeferred<ClipboardRead>()
        val view = object : View(context) {
            override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
                super.onWindowFocusChanged(hasWindowFocus)
                if (hasWindowFocus && result.isActive) result.complete(currentClip(context))
            }
        }
        val params = WindowManager.LayoutParams(
            1, 1,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            // Focusable, but touches go to the app below, and the keyboard
            // stays with the field it was opened for.
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            title = "AirBridge clipboard"
        }
        val windowManager = context.getSystemService(WindowManager::class.java)
        try {
            windowManager.addView(view, params)
        } catch (e: RuntimeException) {
            Log.w(TAG, "Overlay refused", e)
            return null
        }
        return try {
            withTimeoutOrNull(OVERLAY_TIMEOUT_MS) { result.await() }
        } finally {
            // Never from the focus callback itself: the framework still uses
            // the view there. await() resumes in a message of its own.
            windowManager.removeViewImmediate(view)
        }
    }

    companion object {
        private const val TAG = "ClipboardReader"

        /** Measured on a Pixel: 40 to 170 ms. */
        private const val OVERLAY_TIMEOUT_MS = 700L

        /** Only from a window that has the focus; otherwise Android answers with nothing. */
        fun currentClip(context: Context): ClipboardRead {
            val clip = context.getSystemService(ClipboardManager::class.java).primaryClip
            if (clip == null || clip.itemCount == 0) return ClipboardRead.Empty
            val item = clip.getItemAt(0)
            // Not coerceToText: for an image that is the address of the file.
            val text = item.text?.toString()
                ?: item.htmlText?.let { HtmlCompat.fromHtml(it, HtmlCompat.FROM_HTML_MODE_COMPACT).toString() }
                ?: return ClipboardRead.NotText
            if (text.isEmpty()) return ClipboardRead.Empty
            return ClipboardRead.Text(text, sensitive = clip.description.extras?.getBoolean(EXTRA_SENSITIVE) == true)
        }

        /** ClipDescription.EXTRA_IS_SENSITIVE, which has a name only from Android 13. */
        private const val EXTRA_SENSITIVE = "android.content.extra.IS_SENSITIVE"
    }
}
