package com.airbridge.demo

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Shader
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.PI
import kotlin.math.sin

/** Pictures drawn in code for the demo: the Mac's wallpaper and photo thumbnails. */
internal object DemoImages {

    /** An abstract wallpaper of soft overlapping waves, as a base64 JPEG. */
    fun wallpaperBase64(): String {
        val w = 1600
        val h = 1000
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        paint.shader = LinearGradient(0f, 0f, w.toFloat(), h.toFloat(), 0xFF0B1E4A.toInt(), 0xFF3A1460.toInt(), Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)

        glow(canvas, paint, 0.22f * w, 0.30f * h, 0.55f * w, 0xFF2F7BFF.toInt())
        glow(canvas, paint, 0.82f * w, 0.25f * h, 0.45f * w, 0xFFFF5FA2.toInt())
        glow(canvas, paint, 0.60f * w, 0.95f * h, 0.60f * w, 0xFFFFA64D.toInt())

        val waves = listOf(
            Triple(0.58f, 0xCC5B8CFF.toInt(), 0xCC9B5CFF.toInt()),
            Triple(0.68f, 0xCCB06CFF.toInt(), 0xCCFF7EB6.toInt()),
            Triple(0.78f, 0xDDFF8F70.toInt(), 0xDDFFC46B.toInt()),
        )
        waves.forEachIndexed { i, (level, from, to) ->
            val path = Path()
            path.moveTo(0f, h.toFloat())
            var x = 0f
            while (x <= w) {
                val y = level * h + 70f * sin((x / w) * 2 * PI + i * 1.3).toFloat() + 30f * sin((x / w) * 5 * PI + i).toFloat()
                path.lineTo(x, y)
                x += 8f
            }
            path.lineTo(w.toFloat(), h.toFloat())
            path.close()
            paint.shader = LinearGradient(0f, level * h - 100, w.toFloat(), h.toFloat(), from, to, Shader.TileMode.CLAMP)
            canvas.drawPath(path, paint)
        }
        return encode(bitmap, 90)
    }

    /** A small landscape for a photo, its colours chosen by [name]. */
    fun thumbnailBase64(name: String): String = encode(landscape(name, 256), 85)

    /** The same landscape as a full-size photo. */
    fun writePhoto(name: String, file: File) {
        val bitmap = landscape(name, 3072)
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        bitmap.recycle()
    }

    private fun landscape(name: String, s: Int): Bitmap {
        val unit = s / 256f
        val keyword = KEYWORDS.indexOfFirst { name.contains(it, ignoreCase = true) }
        val palette = PALETTES[if (keyword >= 0) keyword else Math.floorMod(name.hashCode(), PALETTES.size)]
        val bitmap = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        paint.shader = LinearGradient(0f, 0f, 0f, s * 0.7f, palette.skyTop, palette.skyBottom, Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, s.toFloat(), s.toFloat(), paint)
        glow(canvas, paint, s * 0.68f, s * 0.42f, s * 0.35f, palette.sun)
        paint.shader = null
        paint.color = palette.sun
        canvas.drawCircle(s * 0.68f, s * 0.42f, s * 0.09f, paint)

        palette.hills.forEachIndexed { i, color ->
            val base = s * (0.58f + i * 0.13f)
            val path = Path()
            path.moveTo(0f, s.toFloat())
            var x = 0f
            while (x <= s) {
                val y = base + 18f * unit * sin((x / s) * 2 * PI * (1 + i * 0.5) + name.length + i).toFloat()
                path.lineTo(x, y)
                x += 4f * unit
            }
            path.lineTo(s.toFloat(), s.toFloat())
            path.close()
            paint.color = color
            canvas.drawPath(path, paint)
        }
        return bitmap
    }

    private fun glow(canvas: Canvas, paint: Paint, cx: Float, cy: Float, r: Float, color: Int) {
        paint.shader = RadialGradient(cx, cy, r, color, color and 0x00FFFFFF, Shader.TileMode.CLAMP)
        canvas.drawCircle(cx, cy, r, paint)
        paint.shader = null
    }

    private fun encode(bitmap: Bitmap, quality: Int): String {
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
        bitmap.recycle()
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

    private class Palette(val skyTop: Int, val skyBottom: Int, val sun: Int, val hills: List<Int>)

    /** The palette for a name with one of these words, by index: dusk, lake, lavender, dunes, aurora, ocean, autumn, night. */
    private val KEYWORDS = listOf("Sunset", "Lake", "Lavender", "Dunes", "Northern", "Ocean", "Autumn", "Night")

    private val PALETTES = listOf(
        Palette(0xFF1D2B64.toInt(), 0xFFF8A170.toInt(), 0xFFFFE3A3.toInt(), listOf(0xFF6B3A5B.toInt(), 0xFF3D2645.toInt(), 0xFF1E1530.toInt())),
        Palette(0xFF6EC6FF.toInt(), 0xFFD9F1FF.toInt(), 0xFFFFFFFF.toInt(), listOf(0xFF6FA8A0.toInt(), 0xFF3F7F6E.toInt(), 0xFF24544A.toInt())),
        Palette(0xFF8E7CC3.toInt(), 0xFFF3C6E8.toInt(), 0xFFFFF1F8.toInt(), listOf(0xFF9B6BB8.toInt(), 0xFF6E4A93.toInt(), 0xFF46306A.toInt())),
        Palette(0xFFF6B26B.toInt(), 0xFFFFE6B0.toInt(), 0xFFFFF7E0.toInt(), listOf(0xFFD9925B.toInt(), 0xFFB36B3C.toInt(), 0xFF7A4626.toInt())),
        Palette(0xFF061A2E.toInt(), 0xFF1F6F6B.toInt(), 0xFF8CFFC8.toInt(), listOf(0xFF123A44.toInt(), 0xFF0B2830.toInt(), 0xFF05161C.toInt())),
        Palette(0xFF2E86DE.toInt(), 0xFF9AD0F5.toInt(), 0xFFFFFFFF.toInt(), listOf(0xFF2F6FA8.toInt(), 0xFF1E4F80.toInt(), 0xFF12355A.toInt())),
        Palette(0xFFF4A259.toInt(), 0xFFFFD58A.toInt(), 0xFFFFF3C4.toInt(), listOf(0xFFBC4B26.toInt(), 0xFF8E3A1E.toInt(), 0xFF5C2614.toInt())),
        Palette(0xFF141E30.toInt(), 0xFF35577D.toInt(), 0xFFFFE9A8.toInt(), listOf(0xFF2B3F5C.toInt(), 0xFF1C2B40.toInt(), 0xFF0E1726.toInt())),
    )
}
