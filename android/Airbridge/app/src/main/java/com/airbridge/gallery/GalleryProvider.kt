package com.airbridge.gallery

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import androidx.core.graphics.scale
import android.util.Base64
import android.util.Log
import com.airbridge.protocol.PhotoMeta
import java.io.ByteArrayOutputStream

private const val TAG = "GalleryProvider"

class GalleryProvider(private val contentResolver: ContentResolver) {

    /** Stuck rows are repaired once per process, before the first listing. */
    private var repairedPending = false

    /**
     * Files AirBridge wrote into shared storage (received from the Mac) can
     * keep a MediaStore row stuck at IS_PENDING=1 with no size, dimensions or
     * date, although the file on disk is complete. Pending rows are visible
     * only to their owner, so the gallery listed them with empty metadata.
     * Publishing a row makes MediaProvider scan the file and fill it in; a row
     * whose file is missing or empty is removed. Not on Android 10: it does not
     * know QUERY_ARG_MATCH_PENDING and would answer with the whole gallery.
     */
    private fun repairOwnPendingRows() {
        if (repairedPending || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        repairedPending = true
        val query = Bundle().apply {
            putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_ONLY)
        }
        try {
            contentResolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                @Suppress("DEPRECATION") arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.DATA),
                query, null
            )?.use { c ->
                val idCol = c.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
                @Suppress("DEPRECATION")
                val dataCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DATA)
                while (c.moveToNext()) {
                    val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, c.getLong(idCol))
                    val path = c.getString(dataCol)
                    val complete = path != null && java.io.File(path).length() > 0
                    if (complete) {
                        contentResolver.update(uri, ContentValues().apply {
                            put(MediaStore.MediaColumns.IS_PENDING, 0)
                        }, null, null)
                    } else {
                        contentResolver.delete(uri, null, null)
                    }
                    Log.i(TAG, "Repaired stuck pending row ${uri.lastPathSegment}: ${if (complete) "published" else "removed"}")
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not repair pending rows", e)
        }
    }

    fun getPhotos(page: Int, pageSize: Int): Pair<List<PhotoMeta>, Int> {
        repairOwnPendingRows()
        val photos = mutableListOf<PhotoMeta>()

        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATE_TAKEN,
            MediaStore.Images.Media.DATE_MODIFIED,
            MediaStore.Images.Media.WIDTH,
            MediaStore.Images.Media.HEIGHT,
            MediaStore.Images.Media.SIZE,
            MediaStore.Images.Media.MIME_TYPE
        )

        // Get total count first. Rows still being written (pending) have no
        // metadata yet and are left out of the count and the listing.
        val countCursor = contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.Images.Media._ID),
            Bundle().apply { putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_EXCLUDE) },
            null
        )
        val totalCount = countCursor?.count ?: 0
        countCursor?.close()

        // Android 10 ignores the limit and offset and returns every photo, so
        // the page is cut out of the cursor there.
        val offset = page * pageSize
        val pagedByProvider = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        val queryBundle = Bundle().apply {
            putStringArray(ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(MediaStore.Images.Media.DATE_TAKEN))
            putInt(ContentResolver.QUERY_ARG_SORT_DIRECTION, ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
            if (pagedByProvider) {
                putInt(ContentResolver.QUERY_ARG_LIMIT, pageSize)
                putInt(ContentResolver.QUERY_ARG_OFFSET, offset)
            }
            putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_EXCLUDE)
        }
        val cursor = contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            projection,
            queryBundle,
            null
        )

        cursor?.use {
            val idCol = it.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val nameCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
            val dateTakenCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_TAKEN)
            val dateModCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_MODIFIED)
            val widthCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.WIDTH)
            val heightCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.HEIGHT)
            val sizeCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
            val mimeCol = it.getColumnIndexOrThrow(MediaStore.Images.Media.MIME_TYPE)

            // A fresh cursor sits before the first row, where page 0 starts.
            if (!pagedByProvider && offset > 0 && !it.moveToPosition(offset - 1)) return@use
            while (photos.size < pageSize && it.moveToNext()) {
                // DATE_TAKEN is millis, DATE_MODIFIED is seconds — normalize to millis
                val dateTaken = it.getLong(dateTakenCol)
                val dateMod = it.getLong(dateModCol) * 1000
                val date = if (dateTaken > 0) dateTaken else dateMod

                photos.add(
                    PhotoMeta(
                        id = it.getLong(idCol).toString(),
                        filename = it.getString(nameCol) ?: "unknown",
                        dateTaken = date,
                        width = it.getInt(widthCol),
                        height = it.getInt(heightCol),
                        size = it.getLong(sizeCol),
                        mimeType = it.getString(mimeCol) ?: "image/jpeg"
                    )
                )
            }
        }

        return Pair(photos, totalCount)
    }

    // Grid thumbnails are displayed near full window height in the macOS
    // gallery, so 400px @ 75 looked soft. Send a much larger, higher-quality
    // JPEG — crisp at typical tile sizes (incl. Retina). Bandwidth is fine on
    // local Wi-Fi.
    fun getThumbnail(photoId: String): String? = decodeScaled(photoId, targetSize = 1280, quality = 90)

    fun getPreview(photoId: String, maxSize: Int): String? {
        val clamped = maxSize.coerceIn(800, 3200)
        return decodeScaled(photoId, targetSize = clamped, quality = 90)
    }

    private fun decodeScaled(photoId: String, targetSize: Int, quality: Int): String? {
        val id = photoId.toLongOrNull() ?: return null
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)

        return try {
            // First pass: get dimensions only
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            val tempStream = contentResolver.openInputStream(uri) ?: return null
            BitmapFactory.decodeStream(tempStream, null, options)
            tempStream.close()

            val width = options.outWidth
            val height = options.outHeight
            var sampleSize = 1
            while (width / sampleSize > targetSize * 2 || height / sampleSize > targetSize * 2) {
                sampleSize *= 2
            }

            // Second pass: decode with sample size
            val decodeOptions = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val stream2 = contentResolver.openInputStream(uri) ?: return null
            val bitmap = BitmapFactory.decodeStream(stream2, null, decodeOptions)
            stream2.close()

            if (bitmap == null) return null

            // Scale to exact target if still too large
            val scaledBitmap = if (bitmap.width > targetSize || bitmap.height > targetSize) {
                val scale = targetSize.toFloat() / maxOf(bitmap.width, bitmap.height)
                val newW = (bitmap.width * scale).toInt()
                val newH = (bitmap.height * scale).toInt()
                val scaled = bitmap.scale(newW, newH)
                if (scaled !== bitmap) bitmap.recycle()
                scaled
            } else {
                bitmap
            }

            val out = ByteArrayOutputStream()
            scaledBitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
            scaledBitmap.recycle()

            Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        } catch (e: Exception) {
            Log.e(TAG, "decodeScaled($targetSize) failed for $photoId", e)
            null
        }
    }

    fun getPhotoUri(photoId: String): android.net.Uri? {
        val id = photoId.toLongOrNull() ?: return null
        return ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
    }
}
