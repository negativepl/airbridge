package com.airbridge.demo

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Paint
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import com.airbridge.mirror.ReverseMirrorActivity
import java.io.File

/**
 * The Mac's screen on the phone without a Mac: a still picture drawn on the
 * video surface of the real screen, which keeps its own layout, trackpad and
 * keyboard. The connection attempt fails; its result is ignored as that of an
 * older stream, so the screen stays open.
 */
internal object DemoMacScreen {

    fun showIn(activity: Activity) {
        val file = File(activity.filesDir, "mac-screen.png")
        val picture = BitmapFactory.decodeFile(file.path) ?: return
        val handler = Handler(Looper.getMainLooper())
        // Posted: the screen's own onCreate has run by then, its surface not yet.
        handler.post {
            (field(activity, "surfaceView").get(activity) as SurfaceView).holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) = set(activity, "streamGen", Int.MAX_VALUE)
                override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
                override fun surfaceDestroyed(holder: SurfaceHolder) = Unit
            })
        }
        // Again after the panels open, as the video view changes its frame then.
        for (delay in listOf(600L, 1500L, 2500L, 3500L, 4500L, 5500L)) {
            handler.postDelayed({ if (!activity.isFinishing) draw(activity, picture) }, delay)
        }
    }

    private fun draw(activity: Activity, picture: Bitmap) {
        set(activity, "videoW", picture.width)
        set(activity, "videoH", picture.height)
        ReverseMirrorActivity::class.java.declaredMethods.first { it.name == "applyAspect" }
            .apply { isAccessible = true }.invoke(activity)
        val surface = field(activity, "surfaceView").get(activity) as SurfaceView
        surface.post {
            val canvas = surface.holder.lockHardwareCanvas() ?: return@post
            canvas.drawBitmap(picture, null, Rect(0, 0, canvas.width, canvas.height), Paint(Paint.FILTER_BITMAP_FLAG))
            surface.holder.unlockCanvasAndPost(canvas)
            (field(activity, "fadeOverlay").get(activity) as View).alpha = 0f
        }
    }

    private fun field(activity: Activity, name: String) =
        ReverseMirrorActivity::class.java.getDeclaredField(name).apply { isAccessible = true }

    private fun set(activity: Activity, name: String, value: Int) = field(activity, name).setInt(activity, value)
}
