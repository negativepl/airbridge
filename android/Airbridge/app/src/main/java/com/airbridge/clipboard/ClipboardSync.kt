package com.airbridge.clipboard

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.util.Log

/**
 * Writes remote clipboard updates (Mac -> phone) into the local clipboard.
 *
 * There is no passive phone -> Mac path here on purpose: Android 10+ blocks
 * clipboard reads for background apps, so a PrimaryClipChangedListener would
 * only ever see empty content. Phone -> Mac goes through the "Send to Mac" text
 * action (SendToMacActivity), the "Send clipboard" buttons, or the Mac asking
 * for it at the moment of pasting ([ClipboardReader]).
 */
class ClipboardSync(private val context: Context) {

    companion object {
        private const val TAG = "ClipboardSync"
    }

    private val clipboardManager: ClipboardManager =
        context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

    fun setClipboard(text: String) {
        clipboardManager.setPrimaryClip(ClipData.newPlainText("AirBridge", text))
        Log.d(TAG, "Clipboard set from remote update")
    }
}
