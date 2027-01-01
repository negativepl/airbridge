package com.airbridge.files

import android.graphics.Bitmap
import android.graphics.ImageDecoder

/**
 * Decodes a picture no larger than [maxSide], the way it is meant to be seen.
 * A camera keeps a portrait photo lying on its side with a note to turn it:
 * BitmapFactory ignores that note, ImageDecoder follows it.
 */
internal fun decodeUpright(source: ImageDecoder.Source, maxSide: Int): Bitmap =
    ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
        val (width, height) = fitWithin(info.size.width, info.size.height, maxSide)
        decoder.setTargetSize(width, height)
        // Read back to be compressed, which a hardware bitmap is slow at.
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        // A file cut short still shows what there is of it.
        decoder.setOnPartialImageListener { true }
    }

/** Scales down to [maxSide] on the longer side, never up, never to nothing. */
internal fun fitWithin(width: Int, height: Int, maxSide: Int): Pair<Int, Int> {
    val longer = maxOf(width, height)
    if (longer <= maxSide) return width to height
    val scale = maxSide.toFloat() / longer
    return (width * scale).toInt().coerceAtLeast(1) to (height * scale).toInt().coerceAtLeast(1)
}
