package com.airbridge.ui

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.IntentCompat
import com.airbridge.service.AirbridgeService

/**
 * Deleting a photo from the shared library needs the user's consent on
 * Android 11+: [MediaStore.createDeleteRequest] shows the system's own
 * "Delete this photo?" sheet. On Android 10 the storage permission covers it,
 * and without it the system asks for this one photo. This invisible activity hosts that sheet for a
 * delete the Mac asked for and reports the outcome back to the service.
 */
class GalleryDeleteActivity : ComponentActivity() {

    private var photoId: String = ""

    /** Android 10: the consent only opens access to the photo; deleting it is still up to us. */
    private var deleteAfterConsent: Uri? = null

    private val consent = registerForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { result ->
        val ok = result.resultCode == Activity.RESULT_OK
        val uri = deleteAfterConsent
        if (ok && uri != null) {
            reportDeleted(runCatching { contentResolver.delete(uri, null, null) > 0 }.getOrDefault(false))
            return@registerForActivityResult
        }
        AirbridgeService.reportGalleryDelete(photoId, ok, if (ok) null else "declined")
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        photoId = intent.getStringExtra(EXTRA_PHOTO_ID) ?: run { finish(); return }
        val uri = IntentCompat.getParcelableExtra(intent, EXTRA_URI, Uri::class.java) ?: run {
            AirbridgeService.reportGalleryDelete(photoId, false, "not_found")
            finish(); return
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val pending = MediaStore.createDeleteRequest(contentResolver, listOf(uri))
                consent.launch(IntentSenderRequest.Builder(pending.intentSender).build())
            } else {
                reportDeleted(contentResolver.delete(uri, null, null) > 0)
            }
        } catch (e: RecoverableSecurityException) {
            deleteAfterConsent = uri
            consent.launch(IntentSenderRequest.Builder(e.userAction.actionIntent.intentSender).build())
        } catch (e: Exception) {
            Log.e("GalleryDelete", "createDeleteRequest failed", e)
            AirbridgeService.reportGalleryDelete(photoId, false, "delete_failed")
            finish()
        }
    }

    private fun reportDeleted(ok: Boolean) {
        AirbridgeService.reportGalleryDelete(photoId, ok, if (ok) null else "delete_failed")
        finish()
    }

    companion object {
        const val EXTRA_PHOTO_ID = "photo_id"
        const val EXTRA_URI = "uri"
    }
}
