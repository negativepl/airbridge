package com.airbridge.ui

import android.content.Context
import android.content.SharedPreferences
import android.os.Bundle
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.animation.Crossfade
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import com.airbridge.service.AirbridgeService

private const val STARTUP_HOLD_MS = 4_000L

/** Whether this process has already held the splash for the first connection. */
@Volatile private var startupHoldDone = false

class MainActivity : ComponentActivity() {

    private val viewModel: MainViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        // Hold the system splash until the Mac is connected and has reported
        // its info (wallpaper, stats), so Home composes straight into its final
        // layout. Bounded: if nothing arrives within STARTUP_HOLD_MS, or there is
        // nothing to connect to, the splash goes away anyway.
        val splash = installSplashScreen()
        val startedAt = SystemClock.uptimeMillis()
        // Once per process, not per fresh activity: after an update or a kill
        // Android restores the last screen with saved state, which is a cold
        // start all the same. Rotation or a theme change in a live process
        // does not hold again.
        val expectsConnection = !startupHoldDone &&
            getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE).getBoolean("auto_connect", true) &&
            com.airbridge.security.PairedDeviceStore(this).getAll().isNotEmpty()
        splash.setKeepOnScreenCondition {
            val hold = expectsConnection &&
                !(AirbridgeService.isConnected.value && AirbridgeService.macInfo.value != null) &&
                SystemClock.uptimeMillis() - startedAt < STARTUP_HOLD_MS
            if (!hold) startupHoldDone = true
            hold
        }
        // Exit: the icon grows and fades, uncovering the home screen underneath.
        // Android 12 and 12L: the library resets the system bar icons to the
        // window theme's, white, both before this call and in remove().
        splash.setOnExitAnimationListener { view ->
            restoreSystemBarIcons()
            val icon = view.iconView
            val duration = 380L
            icon.animate()
                .scaleX(6f).scaleY(6f).alpha(0f)
                .setInterpolator(android.view.animation.PathInterpolator(0.2f, 0f, 0f, 1f))
                .setDuration(duration)
                .start()
            view.view.animate()
                .alpha(0f)
                .setStartDelay(duration / 3)
                .setDuration(duration * 2 / 3)
                .withEndAction {
                    view.remove()
                    restoreSystemBarIcons()
                }
                .start()
        }
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)

        // SPIKE: the activity log straight from storage, so Home's first frame
        // has it; the service would load it only once it has started.
        if (com.airbridge.service.AirbridgeService.recentActivity.value.isEmpty()) {
            com.airbridge.service.AirbridgeService.loadActivityLog(applicationContext)
        }
        viewModel.startService()

        setContent {
            AirbridgeTheme(themeMode = rememberThemeMode()) {
                val prefs = remember { getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE) }
                val onboardingDone = rememberOnboardingDone(prefs)
                val finishOnboarding = { prefs.edit { putBoolean(PREF_ONBOARDING_DONE, true) } }
                // Home and onboarding are the app's two roots; every other
                // screen is an activity of its own (ScreenActivities.kt), so
                // the system animates opening and Back.
                Crossfade(targetState = onboardingDone, label = "root") { done ->
                    if (done) {
                        TabsScreen(
                            viewModel = viewModel,
                            onOpenSettings = { startScreen<SettingsActivity>() },
                            onScanQr = { startScreen<QrScannerActivity>() },
                        )
                    } else {
                        OnboardingScreen(
                            onFinished = finishOnboarding,
                            onScanQr = { startScreen<QrScannerActivity>() },
                            onSkipPairing = finishOnboarding,
                        )
                    }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        // Returning to the app is the user's cue that they expect a connection.
        // If a background discovery had gone stale (network switched while we
        // were away), this recovers it at once; the service ignores it when
        // already connected.
        viewModel.rediscover()
    }
}

/** Whether onboarding is done, kept current: pairing by QR code, which runs outside this activity, sets it. */
@Composable
private fun rememberOnboardingDone(prefs: SharedPreferences): Boolean {
    var done by remember { mutableStateOf(prefs.getBoolean(PREF_ONBOARDING_DONE, false)) }
    DisposableEffect(prefs) {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == PREF_ONBOARDING_DONE) done = prefs.getBoolean(PREF_ONBOARDING_DONE, false)
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    return done
}
