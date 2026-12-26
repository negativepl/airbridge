package com.airbridge.mirror

import android.animation.ValueAnimator
import android.content.res.Configuration
import android.graphics.Color
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.GestureDetector
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.animation.AnimationUtils
import android.view.animation.DecelerateInterpolator
import android.view.animation.Interpolator
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.OverScroller
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Keyboard
import androidx.compose.material.icons.filled.Mouse
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.unit.dp
import androidx.core.graphics.drawable.toDrawable
import androidx.core.view.ViewCompat
import androidx.core.view.isVisible
import androidx.window.layout.WindowMetricsCalculator
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.airbridge.R
import com.airbridge.ui.AirbridgeTheme
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Reverse mirror viewer: shows the Mac's screen on the phone. Connects to the
 * Mac mirror server, sends ReverseHello, decodes the incoming stream onto a
 * [SurfaceView] that is sized and placed (letterboxed to the Mac's aspect ratio,
 * kept at full size and panned above the keyboard/trackpad panel) by layout.
 * The video view does not control the Mac: it can be zoomed and panned locally
 * (pinch, double tap, drag while zoomed), and the trackpad panel carries the input.
 */
class ReverseMirrorActivity : ComponentActivity(), SurfaceHolder.Callback {

    private var client: ReverseMirrorClient? = null
    /**
     * Keeps the Wi-Fi radio out of power save while the stream runs. Measured
     * 2026-10-09: without it inbound frames arrive in bursts separated by ~107 ms
     * (one beacon interval) although the Mac hands them to the network every 16 ms.
     */
    private var wifiLock: WifiManager.WifiLock? = null
    private var decoder: ScreenDecoder? = null

    private lateinit var container: FrameLayout
    // SurfaceView: SurfaceFlinger composes it directly (no app-side redraw), so each
    // decoded frame is presented on the vsync its presentation timestamp asks for.
    // Zoom changes only the view's scale/translation, which the platform applies to
    // the surface's layer in the same frame as the window (no extra composition pass).
    private lateinit var surfaceView: SurfaceView
    private var videoSurface: Surface? = null
    private lateinit var fadeOverlay: View

    private var host: String = ""
    private var port: Int = 0
    private var token: ByteArray = ByteArray(0)
    private var mode: Int = 0
    private var certFingerprint: String = ""

    private var videoW = 0
    private var videoH = 0
    /// Soft-keyboard height on screen right now (follows the IME animation frame by frame).
    private var imeHeight = 0
    /// Keyboard state the latest insets dispatch is heading to. During an IME
    /// animation the platform dispatches the end state up front, so these are the
    /// target while [imeHeight] is the current position.
    private var imeTarget = 0
    private var imeTargetVisible = false
    /// Identifies the live stream so a superseded client's disconnect (during a
    /// rotation restart) doesn't close the activity.
    private var streamGen = 0
    private var restartOnClose = false

    private lateinit var keyboardInput: EditText
    private var updatingText = false
    private val kbSentinel = "​"   // zero-width sentinel so backspace is always detectable

    // MARK: - Trackpad (relative pointer) panel
    /// When true, the bottom trackpad panel is open (or opening): finger deltas move
    /// a virtual cursor, like a Mac trackpad. Mutually exclusive with the soft keyboard.
    private var trackpadMode = false
        set(value) { field = value; trackpadActive.value = value }
    /// Virtual cursor position in normalized 0..1, driven relatively.
    private var cursorX = 0.5f
    private var cursorY = 0.5f
    private lateinit var trackpadPad: FrameLayout          // the trackpad panel surface
    private var toggleRow: View? = null
    private val trackpadActive = androidx.compose.runtime.mutableStateOf(false)
    private val keyboardActive = androidx.compose.runtime.mutableStateOf(false)

    // MARK: - Video placement
    private var panTop = 0f             // video top while a panel hides part of it (0 = not panned)
    private var videoReveal: ValueAnimator? = null
    private var videoRevealed = false   // reveal animation runs once per stream, not per frame
    private var revealScale = 1f        // scale of the reveal animation, applied while not zoomed
    // Base video rect as last placed by layout, and the visible height above the panel.
    private var baseLeft = 0
    private var baseTop = 0
    private var baseW = 0
    private var baseH = 0
    private var visibleH = 0
    /// Trackpad panel height. Derived from the window size only (never from the
    /// keyboard), so it is the same in every cycle and follows rotation/unfold.
    private var padH = 0
    private val trackpadPanelFraction = 0.45f              // share of the window height
    /// Bottom inset while the IME animation swaps the keyboard and the trackpad.
    /// Follows the IME's own interpolated fraction, so both panels move on one curve.
    /// [startFraction] lets a swap be retargeted mid-animation without a jump.
    private class Swap(val from: Float, val to: Float, val startFraction: Float = 0f) {
        var fraction = startFraction
        fun current(): Float {
            if (fraction >= 1f) return to
            val p = ((fraction - startFraction) / (1f - startFraction)).coerceIn(0f, 1f)
            return from + (to - from) * p
        }
    }
    private var swap: Swap? = null
    private var imeAnimating = false                       // keyboard is mid-slide; onProgress owns the fit
    private var imeFraction = 0f                           // latest interpolated fraction of that slide
    private val shortAnimMs by lazy { resources.getInteger(android.R.integer.config_shortAnimTime).toLong() }
    private val standardInterpolator: Interpolator by lazy {
        AnimationUtils.loadInterpolator(this, android.R.interpolator.fast_out_slow_in)
    }
    // Relative-motion feel: base gain plus a speed-based acceleration multiplier so
    // slow drags are precise (~1:1) while fast flicks travel farther.
    private val trackpadGain = 1.6f
    private val trackpadAccelK = 0.08f
    private val trackpadAccelMax = 3.0f
    private val trackpadScrollGain = 2.6f   // two-finger scroll felt too slow at 1:1

    // MARK: - Zoom (local; nothing is sent to the Mac)
    private var zoom = 1f
    private var zoomLeft = 0f           // top-left of the zoomed video, container pixels
    private var zoomTop = 0f
    private var zoomGesture = false     // a pinch or quick scale ran during the current touch
    private var zoomAnimator: ValueAnimator? = null
    private lateinit var scaleDetector: ScaleGestureDetector
    private lateinit var gestureDetector: GestureDetector
    private lateinit var flinger: OverScroller
    private val flingStep = object : Runnable {
        override fun run() {
            if (!flinger.computeScrollOffset() || zoom <= 1f) return
            zoomLeft = flinger.currX.toFloat(); zoomTop = flinger.currY.toFloat()
            clampZoom(); applyVideoTransform()
            container.postOnAnimation(this)
        }
    }
    /// Back while zoomed returns to the fitted view first.
    private val zoomBack = object : OnBackPressedCallback(false) {
        override fun handleOnBackPressed() {
            animateZoomTo(1f, container.width / 2f, visibleH / 2f)
        }
    }

    private fun dp(v: Int) =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()


    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        host = intent.getStringExtra(EXTRA_HOST) ?: return finish()
        port = intent.getIntExtra(EXTRA_PORT, 0)
        token = intent.getByteArrayExtra(EXTRA_TOKEN) ?: return finish()
        mode = intent.getIntExtra(EXTRA_MODE, 0)
        certFingerprint = intent.getStringExtra(EXTRA_CERT_FINGERPRINT) ?: ""
        if (port == 0) return finish()

        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // The container is black (letterbox bars); the SurfaceView renders the video.
        container = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        surfaceView = SurfaceView(this).apply {
            holder.addCallback(this@ReverseMirrorActivity)
        }
        container.addView(
            surfaceView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.CENTER
            )
        )
        // Black overlay above the video — fades in over the brief reconnect when
        // the virtual display is rebuilt on rotation, so the switch doesn't blink.
        // Carries the M3 Expressive morphing loader (native, on-brand) so the
        // user sees a deliberate transition rather than a glitch.
        fadeOverlay = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            alpha = 1f   // mask the connect with the loader until the first frame lands
            addView(
                ComposeView(this@ReverseMirrorActivity).apply {
                    setContent {
                        AirbridgeTheme(themeMode = "dark") {
                            LoadingIndicator(modifier = Modifier.size(64.dp))
                        }
                    }
                },
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    Gravity.CENTER
                )
            )
        }
        container.addView(
            fadeOverlay,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )

        // Trackpad panel: a large surface docked at the bottom, like the soft
        // keyboard and mutually exclusive with it. Whole surface behaves as a Mac
        // trackpad (one finger = left, two fingers = right, two-finger drag =
        // scroll). Touches on the video above only zoom and pan it. Hidden until ▭.
        trackpadPad = FrameLayout(this).apply {
            background = trackpadPanelBackground()
            visibility = View.GONE
        }
        attachTrackpadControl(trackpadPad)
        addTrackpadMarkings(trackpadPad)
        container.addView(
            trackpadPad,
            FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, 0, Gravity.BOTTOM)
        )
        // Touches the children leave unhandled (video and letterbox bars) zoom the video.
        // One gesture stays with the view it started on: with split dispatch a pinch
        // that starts on the video would lose its second finger to the pad (a click or
        // cursor move on the Mac) and the zoom would stop receiving events.
        container.isMotionEventSplittingEnabled = false
        attachZoomControl(container)
        onBackPressedDispatcher.addCallback(this, zoomBack)

        setContentView(container)
        // Re-fit the video whenever the container's size actually changes (rotation,
        // window resize). Doing it here — not in onConfigurationChanged — guarantees
        // we read the NEW dimensions; posting after a config change races the relayout
        // and re-fits against the stale (pre-rotation) size, leaving the image cropped.
        lastOrientation = resources.configuration.orientation
        container.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            val w = right - left; val h = bottom - top
            val ow = oldRight - oldLeft; val oh = oldBottom - oldTop
            android.util.Log.d("ReverseMirror", "container layout ${ow}x$oh -> ${w}x$h (container.width=${container.width} video=${videoW}x$videoH)")
            if (w == ow && h == oh) return@addOnLayoutChangeListener   // no size change
            // A new screen shape: the zoom no longer refers to the same picture.
            resetZoom()
            // Inside the container's own layout pass a layoutParams change on a
            // child can be dropped, so the pad height is applied after this pass.
            padH = trackpadHeight(h)
            container.post { applyTrackpadHeight() }
            // Mode 1 rebuilds the virtual display when the screen's aspect ratio
            // changes meaningfully (rotation OR fold/unfold); mode 0 and minor
            // resizes just re-fit the existing video. ow/oh == 0 on first layout.
            if (mode == 1 && ow > 0 && oh > 0 &&
                abs(w.toFloat() / h - ow.toFloat() / oh) > 0.1f) {
                pendingRotationFade = false   // the new stream lifts the overlay
                restartStreamForRotation()
            } else {
                // Inside the container's own layout pass a layoutParams change
                // on the child can be dropped (the fit was computed, the view
                // kept its old frame after rotation), so apply it once this
                // pass has finished and force the frame to follow.
                container.post { updateVideoOffset(force = true) }
                if (pendingRotationFade) {
                    // Mode 0 keeps its stream: the video is only re-fitted, so lift
                    // the overlay once the next frames have landed in the new place.
                    pendingRotationFade = false
                    fadeOverlay.animate().alpha(0f).setStartDelay(200).setDuration(280).start()
                }
            }
        }
        // Track the soft keyboard. While the IME is animating this listener reports
        // the END state up front; the video is NOT re-fitted from here then (it would
        // snap to the end position for one frame). onProgress below drives the fit.
        ViewCompat.setOnApplyWindowInsetsListener(container) { _, insets ->
            val visible = insets.isVisible(WindowInsetsCompat.Type.ime())
            val visibilityChanged = visible != imeTargetVisible
            imeTarget = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            imeTargetVisible = visible
            keyboardActive.value = visible
            // The keyboard appearing (from the toggle or from the system) closes the trackpad.
            if (visible && visibilityChanged) trackpadMode = false
            if (!imeAnimating) {
                imeHeight = imeTarget
                // A visibility change without an animation (animations off): settle at once.
                if (visibilityChanged) settlePanels(animate = false) else refit()
            }
            insets
        }
        // Follow the keyboard frame by frame as it slides. When the trackpad panel is
        // part of the change (one replaces the other), the bottom inset moves from the
        // old panel's height to the new one on the IME's own curve, and the pad's top
        // edge stays on that line while the keyboard covers the rest of it.
        ViewCompat.setWindowInsetsAnimationCallback(container,
            object : WindowInsetsAnimationCompat.Callback(DISPATCH_MODE_STOP) {
                override fun onPrepare(animation: WindowInsetsAnimationCompat) {
                    if (animation.isIme()) { imeAnimating = true; imeFraction = 0f }
                }
                override fun onStart(
                    animation: WindowInsetsAnimationCompat,
                    bounds: WindowInsetsAnimationCompat.BoundsCompat
                ): WindowInsetsAnimationCompat.BoundsCompat {
                    if (!animation.isIme()) return bounds
                    val padInvolved = trackpadPad.isVisible || trackpadMode
                    if (padInvolved) {
                        trackpadPad.animate().cancel()
                        val from = currentInset()   // where things are now, even mid-animation
                        if (!trackpadPad.isVisible) {
                            trackpadPad.isVisible = true
                            trackpadPad.translationY = padH - from
                        }
                        swap = Swap(from = from, to = targetInset().toFloat())
                    }
                    return bounds
                }
                override fun onProgress(
                    insets: WindowInsetsCompat,
                    running: MutableList<WindowInsetsAnimationCompat>
                ): WindowInsetsCompat {
                    val ime = running.firstOrNull { it.isIme() } ?: return insets
                    imeHeight = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                    imeFraction = ime.interpolatedFraction
                    swap?.let { s ->
                        s.fraction = ime.interpolatedFraction
                        trackpadPad.translationY = padH - s.current()
                    }
                    refit()
                    return insets
                }
                override fun onEnd(animation: WindowInsetsAnimationCompat) {
                    if (!animation.isIme()) return
                    imeAnimating = false
                    // Hand over from the swap to the pad's own position (identical at
                    // this point), then bring the pad to rest for the settled state.
                    swap = null
                    settlePanels(animate = true)
                }
            })
        setupKeyboard()
        // Immersive fullscreen via the modern API (the legacy SYSTEM_UI_FLAG_*
        // bitmask is deprecated since API 30). Bars stay hidden, swipe reveals
        // them transiently.
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, container).apply {
            hide(WindowInsetsCompat.Type.systemBars())
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    private fun WindowInsetsAnimationCompat.isIme() =
        typeMask and WindowInsetsCompat.Type.ime() != 0

    override fun surfaceCreated(holder: SurfaceHolder) {
        videoSurface = holder.surface.also { surface ->
            // The Mac sends 60 fps; let the panel settle on a matching refresh
            // rate so each frame lands on a whole number of vsyncs.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                surface.setFrameRate(60f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
            }
        }
        startStream()
    }

    private fun startStream() {
        val gen = ++streamGen
        videoRevealed = false   // a fresh stream (incl. rotation restart) re-reveals
        videoReveal?.cancel()
        revealScale = 1f
        resetZoom()
        val dec = ScreenDecoder(
            surface = videoSurface ?: return,
            onVideoSize = { w, h ->
                runOnUiThread {
                    val changed = (w != videoW || h != videoH)
                    videoW = w; videoH = h
                    if (changed) { resetZoom(); applyAspect() }
                    // Reveal from the centre ONCE per stream (onVideoSize may fire again
                    // on format changes — re-running the scale would flicker). The start
                    // delay lets the first frame land first. View scale pivots on the
                    // view's centre, i.e. the centre of the placed video.
                    if (!videoRevealed) {
                        videoRevealed = true
                        videoReveal?.cancel()
                        revealScale = 0.92f; applyVideoTransform()
                        videoReveal = ValueAnimator.ofFloat(0.92f, 1f).apply {
                            startDelay = 90; duration = 320; interpolator = DecelerateInterpolator()
                            addUpdateListener {
                                revealScale = it.animatedValue as Float
                                applyVideoTransform()
                            }
                            start()
                        }
                        fadeOverlay.animate().alpha(0f).setStartDelay(90).setDuration(280).start()
                    }
                }
            },
            onFailure = { hevc -> runOnUiThread { onDecoderFailed(gen, hevc) } }
        )
        decoder = dec
        val (sw, sh) = realDisplaySize()
        client = ReverseMirrorClient(
            host = host, port = port, certFingerprint = certFingerprint, pairingToken = token,
            screenWidth = sw.toUInt(), screenHeight = sh.toUInt(), mode = mode.toUByte(),
            onConfig = { sps, pps -> dec.onConfig(sps, pps) },
            onConfigHEVC = { vps, sps, pps -> dec.onConfigHEVC(vps, sps, pps) },
            onFrame = { annexB, pts -> dec.onFrame(annexB, pts) },
            onDisconnect = { runOnUiThread { onClientGone(gen) } }
        ).also { it.connect() }
    }

    /**
     * Rotation: cover the video at once. The last decoded frame would otherwise
     * sit stretched across the rotated surface until the layout re-fits it, which
     * read as a glitch. Mode 0 lifts the cover after the re-fit (layout listener),
     * mode 1 when the rebuilt stream delivers its first frame.
     */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (newConfig.orientation != lastOrientation) {
            lastOrientation = newConfig.orientation
            fadeOverlay.animate().cancel()
            fadeOverlay.alpha = 1f
            pendingRotationFade = true
        }
    }
    private var lastOrientation = Configuration.ORIENTATION_UNDEFINED
    private var pendingRotationFade = false

    /** The phone cannot show this stream: say so instead of loading forever. */
    private fun onDecoderFailed(gen: Int, hevc: Boolean) {
        if (gen != streamGen || isFinishing) return
        val text = if (hevc) R.string.mac_screen_hevc_unsupported else R.string.mac_screen_video_unsupported
        Toast.makeText(applicationContext, text, Toast.LENGTH_LONG).show()
        finish()
    }

    private fun onClientGone(gen: Int) {
        if (gen != streamGen) return            // superseded client (rotation restart) — ignore
        if (restartOnClose) {
            restartOnClose = false
            decoder?.stop(); decoder = null
            startStream()                        // reconnect with the new dimensions
        } else {
            finish()
        }
    }

    /**
     * Mode 1 (virtual second display): on rotation the Mac must rebuild the
     * virtual screen in the new orientation (it can't resize in place).
     * Reconnect with the new dimensions — but only AFTER the old connection is
     * fully closed, because the Mac ignores a new hello while a pipeline still
     * exists, and tears the old display down on disconnect.
     */
    private fun restartStreamForRotation() {
        val c = client ?: return
        // Fade to black to hide the reconnect; the new stream fades it back in.
        fadeOverlay.animate().alpha(1f).setStartDelay(0).setDuration(140).start()
        client = null
        restartOnClose = true
        c.close()   // → onClientGone(currentGen) → startStream()
    }

    /** Full physical size of the current screen, in pixels (the Fold reports the open panel once unfolded). */
    private fun realDisplaySize(): Pair<Int, Int> {
        val bounds = WindowMetricsCalculator.getOrCreate().computeMaximumWindowMetrics(this).bounds
        return bounds.width() to bounds.height()
    }

    /** Bottom space currently taken by the keyboard or the trackpad panel. The
     *  single source for the video fit and the toggle position: during a
     *  keyboard/trackpad swap it is the swap's value, otherwise the higher of the
     *  keyboard and the part of the pad that is on screen. */
    private fun currentInset(): Float =
        swap?.current() ?: maxOf(imeHeight.toFloat(), padShown())

    private fun bottomInset(): Int = currentInset().roundToInt()

    /** Height of the trackpad panel that is on screen, measured from its own position. */
    private fun padShown(): Float =
        if (trackpadPad.isVisible) (padH - trackpadPad.translationY).coerceAtLeast(0f) else 0f

    /** Bottom inset the current keyboard and trackpad state is heading to. */
    private fun targetInset(): Int = when {
        imeTargetVisible -> imeTarget
        trackpadMode -> padH
        else -> 0
    }

    /** Re-fit the video and the toggle row to the current bottom inset. */
    private fun refit() { updateVideoOffset(); updateControlsOffset() }

    /** The video is placed by layout: [updateVideoOffset] sizes and positions the
     *  SurfaceView to the letterboxed, keyboard-fitted video rect. */
    private fun applyAspect() { updateVideoOffset() }

    /** Size and place the video view: aspect letterbox at full size, centred
     *  horizontally and on the vertical centre of the area above the panel.
     *  A video taller than that area is never shrunk (it read as a postage
     *  stamp on the folded Fold): it pans up instead, just far enough to keep
     *  the trackpad cursor in view. While zoomed the zoom keeps the cursor in
     *  view instead and the pan is frozen. [followCursor] false keeps the current
     *  pan (only clamped), for a hand-over that must not move the picture. The
     *  zoom transform is re-clamped to the new rect on every call. No-op until
     *  both the container and the video size are known. */
    private fun updateVideoOffset(force: Boolean = false, followCursor: Boolean = true) {
        val w = container.width; val h = container.height
        if (w <= 0 || h <= 0 || videoW <= 0 || videoH <= 0) return
        val usableH = (h - bottomInset()).coerceAtLeast(1)
        val base = minOf(w.toFloat() / videoW, h.toFloat() / videoH)
        val vw = Math.round(videoW * base)
        val vh = Math.round(videoH * base)
        val left = Math.round((w - vw) / 2f)
        val top = if (vh <= usableH) {
            panTop = 0f
            Math.round(usableCenterY() - vh / 2f)
        } else {
            var t = panTop
            if (zoom <= 1f && followCursor) {
                // Keep the cursor inside the visible band, moving the video no more
                // than needed so typing doesn't make the picture jump around.
                val margin = cursorMargin()
                val cy = cursorY * vh
                if (cy + t < margin) t = margin - cy
                if (cy + t > usableH - margin) t = usableH - margin - cy
            }
            panTop = t.coerceIn((usableH - vh).toFloat(), 0f)
            Math.round(panTop)
        }
        baseLeft = left; baseTop = top; baseW = vw; baseH = vh; visibleH = usableH
        placeVideo(vw, vh, left, top, force)
        clampZoom(); applyVideoTransform()
    }

    /** Apply the video rect as layout params (the SurfaceView is placed by layout). */
    private fun placeVideo(vw: Int, vh: Int, left: Int, top: Int, force: Boolean) {
        val lp = surfaceView.layoutParams as FrameLayout.LayoutParams
        val unchanged = lp.width == vw && lp.height == vh && lp.leftMargin == left && lp.topMargin == top &&
            lp.gravity == (Gravity.TOP or Gravity.START)
        if (unchanged) {
            // Params already right but the frame may not be: lay the view out again.
            if (force && (surfaceView.width != vw || surfaceView.height != vh)) surfaceView.requestLayout()
            return
        }
        lp.width = vw; lp.height = vh
        lp.leftMargin = left; lp.topMargin = top
        lp.gravity = Gravity.TOP or Gravity.START
        android.util.Log.d("ReverseMirror", "video fit ${vw}x$vh at $left,$top in ${container.width}x${container.height} (panTop=$panTop inset=${bottomInset()})")
        surfaceView.layoutParams = lp
    }

    /** Vertical centre of the visible area — the screen ABOVE the keyboard/trackpad. */
    private fun usableCenterY() = (container.height - bottomInset()) / 2f

    /** Distance the cursor is kept from the edges of the visible area. */
    private fun cursorMargin() = dp(48).toFloat()

    /** Keep the toggle cluster just above whichever bottom panel is open. */
    private fun updateControlsOffset() {
        toggleRow?.translationY = -bottomInset().toFloat()
    }

    // MARK: - Zoom

    /** Keep the zoomed video covering the visible area (or centred on an axis where
     *  it is smaller than that area). At zoom 1 it is exactly the base rect. */
    private fun clampZoom() {
        if (zoom <= 1f) { zoomLeft = baseLeft.toFloat(); zoomTop = baseTop.toFloat(); return }
        val dw = baseW * zoom; val dh = baseH * zoom
        val w = container.width.toFloat(); val vh = visibleH.toFloat()
        zoomLeft = if (dw <= w) (w - dw) / 2f else zoomLeft.coerceIn(w - dw, 0f)
        zoomTop = if (dh <= vh) (vh - dh) / 2f else zoomTop.coerceIn(vh - dh, 0f)
    }

    /** The only place that sets the SurfaceView's transform: zoom relative to the
     *  base rect placed by layout, or the reveal scale about the centre when fitted. */
    private fun applyVideoTransform() {
        if (zoom <= 1f) {
            surfaceView.resetPivot()
            surfaceView.scaleX = revealScale; surfaceView.scaleY = revealScale
            surfaceView.translationX = 0f; surfaceView.translationY = 0f
        } else {
            surfaceView.pivotX = 0f; surfaceView.pivotY = 0f
            surfaceView.scaleX = zoom; surfaceView.scaleY = zoom
            surfaceView.translationX = zoomLeft - baseLeft
            surfaceView.translationY = zoomTop - baseTop
        }
        zoomBack.isEnabled = zoom > 1f
    }

    /** Stream pixels per screen pixel at the fitted size: zooming to this shows the stream 1:1. */
    private fun nativeRatio() = if (baseW > 0) videoW.toFloat() / baseW else 1f

    /** Pinch ceiling: 4x, or twice the 1:1 ratio when the stream is sharper than that. */
    private fun maxZoom() = maxOf(ZOOM_MAX, 2f * nativeRatio())

    /** Back to the fitted view without animation. */
    private fun resetZoom() {
        zoomAnimator?.cancel(); zoomAnimator = null
        stopFling()
        zoom = 1f
        applyVideoTransform()
    }

    /** The zoom has reached 1: hand the vertical position back to the panel pan so
     *  the picture stays where it is, then place it by layout again (without the
     *  cursor-follow, which would move it away from that position). */
    private fun finishZoomOut() {
        val top = zoomTop
        zoom = 1f
        if (baseH > visibleH) panTop = top.coerceIn((visibleH - baseH).toFloat(), 0f)
        updateVideoOffset(followCursor = false)
    }

    private fun stopFling() {
        if (::flinger.isInitialized) flinger.forceFinished(true)
        if (::container.isInitialized) container.removeCallbacks(flingStep)
    }

    /** Animate the zoom to [target], keeping the point ([fx], [fy]) under the finger. */
    private fun animateZoomTo(target: Float, fx: Float, fy: Float) {
        zoomAnimator?.cancel()
        stopFling()
        clampZoom()   // start from the rect on screen (the base rect when fitted)
        val z0 = zoom; val l0 = zoomLeft; val t0 = zoomTop
        zoomAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = shortAnimMs
            interpolator = standardInterpolator
            addUpdateListener {
                val t = it.animatedValue as Float
                val z = if (t >= 1f) target else z0 + (target - z0) * t
                zoomLeft = fx - (fx - l0) * (z / z0)
                zoomTop = fy - (fy - t0) * (z / z0)
                if (z <= 1f) {
                    finishZoomOut()
                } else {
                    zoom = z
                    clampZoom(); applyVideoTransform()
                }
            }
            start()
        }
    }

    /** The trackpad moved the cursor: keep it in view, through the zoom when zoomed,
     *  else by panning a partly hidden video. The pad takes the position over from a
     *  running fling (stopped) or zoom animation (finished at its target), which
     *  would otherwise overwrite the follow on their next frame. */
    private fun followCursor() {
        stopFling()
        zoomAnimator?.takeIf { it.isRunning }?.end()
        if (zoom > 1f) followCursorZoomed() else updateVideoOffset()
    }

    /** Keep the trackpad cursor in view while zoomed, moving the picture no more than needed. */
    private fun followCursorZoomed() {
        val margin = cursorMargin()
        val w = container.width.toFloat(); val vh = visibleH.toFloat()
        val sx = zoomLeft + cursorX * baseW * zoom
        val sy = zoomTop + cursorY * baseH * zoom
        if (sx < margin) zoomLeft += margin - sx else if (sx > w - margin) zoomLeft -= sx - (w - margin)
        if (sy < margin) zoomTop += margin - sy else if (sy > vh - margin) zoomTop -= sy - (vh - margin)
        clampZoom(); applyVideoTransform()
    }

    /**
     * Local zoom on the video area: pinch (with two-finger drag), the system's
     * double-tap-and-drag quick scale, one-finger drag and fling while zoomed,
     * double tap to zoom to a point or back to the fitted view. Nothing is sent
     * to the Mac: the trackpad panel consumes its own touches, so this listener
     * only sees touches on the video and the letterbox bars.
     */
    private fun attachZoomControl(view: View) {
        flinger = OverScroller(this)
        var prevFocusX = 0f; var prevFocusY = 0f
        var tapped = false
        var secondTapX = 0f; var secondTapY = 0f   // where the second tap of a double tap went down
        var secondTapMoved = false                 // that finger travelled beyond the touch slop
        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop.toFloat()
        scaleDetector = ScaleGestureDetector(this, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScaleBegin(d: ScaleGestureDetector): Boolean {
                zoomGesture = true
                zoomAnimator?.cancel(); stopFling()
                prevFocusX = d.focusX; prevFocusY = d.focusY
                return true
            }
            override fun onScale(d: ScaleGestureDetector): Boolean {
                val s0 = zoom
                val s1 = (s0 * d.scaleFactor).coerceIn(1f, maxZoom())
                if (s0 <= 1f) {
                    // Still fitted: nothing moves, and the zoom starts from the base rect.
                    prevFocusX = d.focusX; prevFocusY = d.focusY
                    if (s1 <= 1f) return true
                    clampZoom()
                }
                // Anchor the zoom at the pinch centre, plus the centre's own movement
                // so two fingers also drag the picture.
                zoomLeft = d.focusX - (d.focusX - zoomLeft) * (s1 / s0) + (d.focusX - prevFocusX)
                zoomTop = d.focusY - (d.focusY - zoomTop) * (s1 / s0) + (d.focusY - prevFocusY)
                prevFocusX = d.focusX; prevFocusY = d.focusY
                if (s1 <= 1f) {
                    finishZoomOut()
                } else {
                    zoom = s1
                    clampZoom(); applyVideoTransform()
                }
                return true
            }
        })
        gestureDetector = GestureDetector(this, object : GestureDetector.SimpleOnGestureListener() {
            override fun onSingleTapUp(e: MotionEvent): Boolean { tapped = true; return true }
            override fun onScroll(e1: MotionEvent?, e2: MotionEvent, distanceX: Float, distanceY: Float): Boolean {
                if (zoom <= 1f || scaleDetector.isInProgress || e2.pointerCount > 1) return false
                zoomLeft -= distanceX; zoomTop -= distanceY   // 1:1 with the finger
                clampZoom(); applyVideoTransform()
                return true
            }
            override fun onFling(e1: MotionEvent?, e2: MotionEvent, velocityX: Float, velocityY: Float): Boolean {
                if (zoom <= 1f || zoomGesture) return false
                val dw = baseW * zoom; val dh = baseH * zoom
                val w = container.width.toFloat(); val vh = visibleH.toFloat()
                val x = zoomLeft.roundToInt(); val y = zoomTop.roundToInt()
                flinger.fling(
                    x, y, velocityX.roundToInt(), velocityY.roundToInt(),
                    if (dw > w) (w - dw).roundToInt() else x, if (dw > w) 0 else x,
                    if (dh > vh) (vh - dh).roundToInt() else y, if (dh > vh) 0 else y
                )
                container.postOnAnimation(flingStep)
                return true
            }
            override fun onDoubleTapEvent(e: MotionEvent): Boolean {
                // Act on the second tap's release, only when that finger stayed put:
                // a double-tap-and-drag is a quick scale (scale detector) or, sideways,
                // an attempted pan, and neither should toggle the zoom.
                when (e.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        secondTapX = e.x; secondTapY = e.y; secondTapMoved = false
                        return false
                    }
                    MotionEvent.ACTION_MOVE -> {
                        if (kotlin.math.hypot(e.x - secondTapX, e.y - secondTapY) > touchSlop) secondTapMoved = true
                        return false
                    }
                    MotionEvent.ACTION_UP -> if (zoomGesture || secondTapMoved) return false
                    else -> return false
                }
                if (zoom > 1f) {
                    animateZoomTo(1f, e.x, e.y)
                } else {
                    animateZoomTo(maxOf(ZOOM_DOUBLE_TAP, nativeRatio()).coerceAtMost(maxZoom()), e.x, e.y)
                }
                return true
            }
        }).apply { setIsLongpressEnabled(false) }   // a held finger must still pan
        view.setOnTouchListener { v, e ->
            if (e.actionMasked == MotionEvent.ACTION_DOWN) {
                zoomGesture = false
                zoomAnimator?.cancel()   // a new touch takes over from a running zoom or fling
                stopFling()
            }
            scaleDetector.onTouchEvent(e)
            gestureDetector.onTouchEvent(e)
            if (tapped) {
                tapped = false
                v.performClick()   // accessibility; a tap on the video does nothing on the Mac
            }
            true
        }
    }

    // MARK: - Keyboard

    private fun setupKeyboard() {
        // Hidden field that captures soft-keyboard input and forwards it. Visible-
        // password input type disables autocorrect/composing so keys commit one
        // at a time. A zero-width kbSentinel makes backspace-on-empty detectable.
        keyboardInput = EditText(this).apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
            setText(kbSentinel); setSelection(text.length)
            alpha = 0f
            isCursorVisible = false
        }
        container.addView(keyboardInput, FrameLayout.LayoutParams(1, 1, Gravity.TOP or Gravity.START))

        keyboardInput.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) {
                if (updatingText) return
                val cur = keyboardInput.text?.toString() ?: ""
                client?.let { c ->
                    if (cur.length > kbSentinel.length) {
                        val inserted = cur.substring(kbSentinel.length)
                        if (inserted == "\n") c.sendKey(2u) else c.sendText(inserted)
                    } else if (cur.isEmpty()) {
                        c.sendKey(1u)   // backspace
                    }
                }
                updatingText = true
                keyboardInput.setText(kbSentinel)
                keyboardInput.setSelection(kbSentinel.length)
                updatingText = false
            }
        })

        keyboardInput.setOnKeyListener { _, keyCode, event ->
            if (event.action != KeyEvent.ACTION_DOWN) return@setOnKeyListener false
            val c = client ?: return@setOnKeyListener false
            when (keyCode) {
                KeyEvent.KEYCODE_ENTER -> { c.sendKey(2u); true }
                KeyEvent.KEYCODE_TAB -> { c.sendKey(3u); true }
                KeyEvent.KEYCODE_ESCAPE -> { c.sendKey(4u); true }
                KeyEvent.KEYCODE_DPAD_LEFT -> { c.sendKey(5u); true }
                KeyEvent.KEYCODE_DPAD_RIGHT -> { c.sendKey(6u); true }
                KeyEvent.KEYCODE_DPAD_UP -> { c.sendKey(7u); true }
                KeyEvent.KEYCODE_DPAD_DOWN -> { c.sendKey(8u); true }
                else -> false   // DEL falls through to the TextWatcher
            }
        }

        // Control cluster (bottom-end): trackpad + keyboard toggles as native M3
        // Expressive icon buttons (Compose), lifted above whichever panel is open.
        val row = ComposeView(this).apply {
            setContent {
                AirbridgeTheme(themeMode = "dark") {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        if (trackpadActive.value) {
                            FilledIconButton(onClick = { showTrackpad(false) }) {
                                Icon(Icons.Filled.Mouse, contentDescription = getString(R.string.screen_sharing_trackpad))
                            }
                        } else {
                            FilledTonalIconButton(onClick = { showTrackpad(true) }) {
                                Icon(Icons.Filled.Mouse, contentDescription = getString(R.string.screen_sharing_trackpad))
                            }
                        }
                        if (keyboardActive.value) {
                            FilledIconButton(onClick = { toggleKeyboard() }) {
                                Icon(Icons.Filled.Keyboard, contentDescription = getString(R.string.screen_sharing_keyboard))
                            }
                        } else {
                            FilledTonalIconButton(onClick = { toggleKeyboard() }) {
                                Icon(Icons.Filled.Keyboard, contentDescription = getString(R.string.screen_sharing_keyboard))
                            }
                        }
                    }
                }
            }
        }
        toggleRow = row
        container.addView(row, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM or Gravity.END
        ).apply { rightMargin = dp(16); bottomMargin = dp(16) })
        updateControlsOffset()
    }

    /** Trackpad panel height for a window [h] pixels tall. */
    private fun trackpadHeight(h: Int): Int =
        (h * trackpadPanelFraction).roundToInt().coerceAtLeast(dp(240))

    /** Give the pad its current height (after a window size change) and put it back at
     *  rest. While the keyboard is sliding the pad stays with the IME animation instead:
     *  a running swap is rebuilt against the new height and onEnd brings the pad to rest. */
    private fun applyTrackpadHeight() {
        val lp = trackpadPad.layoutParams as FrameLayout.LayoutParams
        if (lp.height != padH) {
            lp.height = padH
            trackpadPad.layoutParams = lp
        }
        if (!imeAnimating) { settlePanels(animate = false); return }
        swap?.let { s ->
            val next = Swap(from = s.current(), to = targetInset().toFloat(), startFraction = s.fraction)
            swap = next
            trackpadPad.translationY = padH - next.current()
        }
        refit()
    }

    /**
     * Bring the trackpad panel to rest for the current state: open when the
     * trackpad is on and the keyboard is down, otherwise below the screen (or
     * behind the keyboard) and GONE. Animates from wherever the pad is now, so an
     * interrupted open/close continues smoothly. A cancelled animation never runs
     * its end action, so a quick off/on cannot leave the pad hidden.
     */
    private fun settlePanels(animate: Boolean) {
        val pad = trackpadPad
        pad.animate().cancel()
        val keep = trackpadMode
        if (!pad.isVisible) {
            if (!keep) { refit(); return }
            pad.isVisible = true
            pad.translationY = padH.toFloat()   // enters from below the screen
        }
        val target = when {
            imeTargetVisible -> (padH - imeTarget).toFloat()   // top edge on the keyboard's, covered by it
            keep -> 0f
            else -> padH.toFloat()
        }
        if (!animate || abs(pad.translationY - target) < 1f) {
            pad.translationY = target
            if (!keep) pad.isVisible = false
            refit()
            return
        }
        pad.animate()
            .translationY(target)
            .setDuration(shortAnimMs)
            .setInterpolator(standardInterpolator)
            .setUpdateListener { refit() }
            .withEndAction {
                if (!trackpadMode) pad.isVisible = false
                refit()
            }
            .start()
    }

    /** Show/hide the bottom trackpad panel. Mutually exclusive with the keyboard:
     *  opening it while the keyboard is up hides the keyboard, and the IME
     *  animation then moves both panels together (see onStart/onProgress). */
    private fun showTrackpad(enabled: Boolean) {
        trackpadMode = enabled
        if (enabled) resetCursor()
        if (imeAnimating) {
            // The keyboard is sliding: the pad moves on the rest of the IME's curve,
            // starting from where the panels are now. A running swap is retargeted;
            // without one (keyboard-only slide) the pad joins at the keyboard's
            // current top edge, so nothing jumps to the keyboard's end position.
            val from = currentInset()
            val pad = trackpadPad
            pad.animate().cancel()
            if (!pad.isVisible) {
                pad.isVisible = true
                pad.translationY = padH - from
            }
            swap = Swap(from = from, to = targetInset().toFloat(), startFraction = swap?.fraction ?: imeFraction)
        } else {
            // With the keyboard up the pad waits behind it, so there is nothing to animate yet.
            settlePanels(animate = !imeTargetVisible)
        }
        if (enabled && imeTargetVisible) hideKeyboard()
    }

    /** Where the trackpad cursor starts when the pad opens: the centre of the Mac
     *  screen, or while zoomed the centre of the magnified part that stays visible
     *  above the open pad, so the first move does not pan away from it. */
    private fun resetCursor() {
        if (zoom > 1f && baseW > 0 && baseH > 0) {
            val bandH = (container.height - padH).coerceAtLeast(0)
            cursorX = ((container.width / 2f - zoomLeft) / (baseW * zoom)).coerceIn(0f, 1f)
            cursorY = ((bandH / 2f - zoomTop) / (baseH * zoom)).coerceIn(0f, 1f)
        } else {
            cursorX = 0.5f; cursorY = 0.5f
        }
    }

    /**
     * Like the Pixel keyboard: a flat, square surface running to the very edges
     * of the screen, with no rounding and no outline (a drawn edge fought the
     * screen's own rounded corners).
     */
    private fun trackpadPanelBackground(): android.graphics.drawable.ColorDrawable =
        0xF21C1B1F.toInt().toDrawable()

    /** Faint markings inside the pad: a centre hairline hinting the click zones. */
    private fun addTrackpadMarkings(pad: FrameLayout) {
        val line = View(this).apply { setBackgroundColor(0x22FFFFFF) }
        pad.addView(line, FrameLayout.LayoutParams(dp(1), dp(72), Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
            bottomMargin = dp(16)
        })
    }

    private fun toggleKeyboard() {
        if (imeTargetVisible) hideKeyboard() else showKeyboard()
    }

    /** Request the keyboard. The state follows the insets the system reports, so a
     *  refused request changes nothing; when it shows, the trackpad closes (insets
     *  listener) and the IME animation replaces one panel with the other. */
    private fun showKeyboard() {
        keyboardInput.requestFocus()
        WindowInsetsControllerCompat(window, keyboardInput).show(WindowInsetsCompat.Type.ime())
    }

    private fun hideKeyboard() {
        WindowInsetsControllerCompat(window, keyboardInput).hide(WindowInsetsCompat.Type.ime())
    }

    /**
     * Relative trackpad control. One finger moves a virtual cursor by finger
     * deltas (with acceleration) via `move` — never drags. A one-finger tap
     * left-clicks; a two-finger tap right-clicks; a two-finger move scrolls.
     * Absolute finger position is irrelevant — only motion matters.
     */
    private fun attachTrackpadControl(view: View) {
        var lastX = 0f; var lastY = 0f      // last position of the tracked finger
        var downX = 0f; var downY = 0f      // press point (tap vs move discrimination)
        var downTime = 0L
        var moved = false                   // finger travelled beyond tap slop
        var scrolling = false               // two-finger scroll in progress
        var twoFinger = false               // a second finger touched during this gesture
        var didScroll = false               // two-finger midpoint actually moved
        var consumed = false                // a click already fired; suppress the tap on UP
        var foreign = false                 // a finger of this gesture landed outside the pad
        var anchorX = 0f; var anchorY = 0f  // two-finger scroll anchor
        val tapSlop = ViewConfiguration.get(this).scaledTouchSlop.toFloat()
        val tapTimeoutMs = 250L

        view.setOnTouchListener { v, e ->
            val c = client ?: return@setOnTouchListener true
            val w = v.width.toFloat(); val h = v.height.toFloat()
            if (w <= 0f || h <= 0f) return@setOnTouchListener true
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    lastX = e.x; lastY = e.y; downX = e.x; downY = e.y
                    downTime = e.eventTime
                    moved = false; scrolling = false; twoFinger = false
                    didScroll = false; consumed = false; foreign = false
                }
                MotionEvent.ACTION_POINTER_DOWN -> {
                    // A finger outside the pad (the container does not split gestures,
                    // so it still arrives here) means a pinch on the video that began
                    // just inside the pad: send nothing to the Mac for this gesture.
                    val px = e.getX(e.actionIndex); val py = e.getY(e.actionIndex)
                    if (px !in 0f..w || py !in 0f..h) {
                        foreign = true; scrolling = false
                    } else if (!foreign && e.pointerCount >= 2) {
                        twoFinger = true
                        scrolling = true; didScroll = false
                        anchorX = (e.getX(0) + e.getX(1)) / 2
                        anchorY = (e.getY(0) + e.getY(1)) / 2
                    }
                }
                MotionEvent.ACTION_MOVE -> {
                    if (foreign) {
                        // Ignored until the gesture ends.
                    } else if (scrolling && e.pointerCount >= 2) {
                        val cx = (e.getX(0) + e.getX(1)) / 2
                        val cy = (e.getY(0) + e.getY(1)) / 2
                        val dsx = cx - anchorX; val dsy = cy - anchorY
                        if (kotlin.math.hypot(dsx, dsy) > tapSlop) didScroll = true
                        c.sendScroll(dsx * trackpadScrollGain, dsy * trackpadScrollGain)
                        anchorX = cx; anchorY = cy
                    } else if (!twoFinger && !consumed) {
                        val dx = e.x - lastX; val dy = e.y - lastY
                        lastX = e.x; lastY = e.y
                        if (kotlin.math.hypot(e.x - downX, e.y - downY) > tapSlop) moved = true
                        val speed = kotlin.math.hypot(dx, dy)
                        val accel = (1f + speed * trackpadAccelK).coerceAtMost(trackpadAccelMax)
                        // Zoomed in, the same finger travel moves the cursor less, so
                        // pointing gets finer in step with the magnification.
                        val step = trackpadGain * accel / zoom
                        cursorX = (cursorX + (dx / w) * step).coerceIn(0f, 1f)
                        cursorY = (cursorY + (dy / h) * step).coerceIn(0f, 1f)
                        c.sendInput(0u, cursorX, cursorY)   // bare move — never a drag
                        followCursor()
                    }
                }
                MotionEvent.ACTION_POINTER_UP -> {
                    // Dropping from two fingers to one: a quick, still two-finger
                    // touch is a right-click. Suppress the trailing single-finger tap.
                    if (!foreign && twoFinger && e.pointerCount == 2 && !didScroll &&
                        (e.eventTime - downTime) < tapTimeoutMs) {
                        c.sendInput(4u, cursorX, cursorY)   // right click
                        consumed = true
                    }
                    scrolling = false
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (e.actionMasked == MotionEvent.ACTION_UP && !foreign && !twoFinger && !consumed &&
                        !moved && (e.eventTime - downTime) < tapTimeoutMs) {
                        c.sendInput(1u, cursorX, cursorY); c.sendInput(2u, cursorX, cursorY)  // tap = left click
                        v.performClick()
                    }
                    scrolling = false; twoFinger = false; consumed = false; foreign = false
                }
            }
            true
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) { updateVideoOffset() }
    override fun surfaceDestroyed(holder: SurfaceHolder) { teardown() }

    override fun onStart() {
        super.onStart()
        if (wifiLock == null) {
            val wifi = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
            wifiLock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "AirBridge:mirror")
        }
        wifiLock?.takeIf { !it.isHeld }?.acquire()
    }

    override fun onStop() {
        wifiLock?.takeIf { it.isHeld }?.release()
        super.onStop()
    }

    override fun onDestroy() { teardown(); super.onDestroy() }

    private fun teardown() {
        client?.close(); client = null
        decoder?.stop(); decoder = null
        videoSurface = null   // the holder's surface is owned by the SurfaceView; never release it here
    }

    companion object {
        const val EXTRA_HOST = "host"
        const val EXTRA_PORT = "port"
        const val EXTRA_TOKEN = "token"
        const val EXTRA_MODE = "mode"
        const val EXTRA_CERT_FINGERPRINT = "certFingerprint"
        /** Default pinch ceiling, as in the earlier magnifier. */
        private const val ZOOM_MAX = 4f
        /** Smallest double-tap zoom; raised to the 1:1 pixel ratio when that is larger. */
        private const val ZOOM_DOUBLE_TAP = 2f
    }
}
