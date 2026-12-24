package com.airbridge.files

import android.Manifest
import android.annotation.SuppressLint
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import java.io.File
import java.io.IOException

/**
 * What the app may do with the phone's photos and files. Three generations:
 * - Android 13+: READ_MEDIA_IMAGES and "All files access"
 * - Android 11-12: READ_EXTERNAL_STORAGE and "All files access"
 * - Android 10: READ/WRITE_EXTERNAL_STORAGE for both ("All files access" does
 *   not exist); requestLegacyExternalStorage in the manifest makes them cover
 *   plain file paths.
 */
object StorageAccess {

    /** Asked for by the photos row, and on Android 10 by the files row too. One system dialog. */
    @SuppressLint("InlinedApi") // READ_MEDIA_IMAGES is only used where it exists
    val photoPermissions: Array<String> = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE)
    }

    fun canReadPhotos(context: Context): Boolean = context.holds(photoPermissions.first())

    /** Browse, save and delete anywhere in the shared storage. */
    fun hasAllFiles(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            Environment.isExternalStorageLegacy() && photoPermissions.all { context.holds(it) }
        }

    /** Android 11+ lets any app add files to Download by path; Android 10 only with the storage permission. */
    fun canSaveByPath(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R || hasAllFiles(context)

    /** Saves [source] as Download/AirBridge/[name] through MediaStore, which needs no permission. */
    fun saveToDownloads(resolver: ContentResolver, source: File, name: String, mimeType: String): Uri {
        val uri = resolver.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/AirBridge")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        ) ?: throw IOException("MediaStore refused $name")
        try {
            val out = resolver.openOutputStream(uri) ?: throw IOException("No stream for $uri")
            out.use { source.inputStream().use { input -> input.copyTo(it) } }
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        return uri
    }

    /** The path of a folder picked on the phone or its memory card; null for one in another app's cloud. */
    fun folderPath(tree: Uri): String? {
        if (tree.authority != "com.android.externalstorage.documents") return null
        val (volume, folder) = DocumentsContract.getTreeDocumentId(tree).split(':', limit = 2)
            .takeIf { it.size == 2 } ?: return null
        val root = when {
            volume == "primary" -> "/storage/emulated/0"
            volume.matches(Regex("[0-9A-F]{4}-[0-9A-F]{4}")) -> "/storage/$volume"
            else -> return null
        }
        return "$root/$folder"
    }

    private fun Context.holds(permission: String): Boolean =
        checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
}
