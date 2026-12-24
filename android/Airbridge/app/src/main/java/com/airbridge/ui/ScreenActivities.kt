package com.airbridge.ui

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.Composable
import com.airbridge.pairing.QrScannerScreen

/*
 * Every screen pushed over Home is an activity of its own, so Android runs
 * opening, Back and the predictive back gesture with its own cross-activity
 * animation, the one Google's apps use, instead of an in-app imitation.
 */

/** An activity that shows one screen in the app theme, edge to edge. */
abstract class ScreenActivity : ComponentActivity() {

    @Composable
    protected abstract fun Screen()

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setContent { AirbridgeTheme(themeMode = rememberThemeMode()) { Screen() } }
    }

    protected val prefs get() = getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE)
}

class SettingsActivity : ScreenActivity() {
    @Composable
    override fun Screen() {
        SettingsScreen(
            prefs = prefs,
            // The theme follows the preference Settings writes (rememberThemeMode).
            onThemeChanged = {},
            onScanQr = { startScreen<QrScannerActivity>() },
            onBack = ::finish,
            onOpenAbout = { startScreen<AboutActivity>() },
            onOpenPermissions = { startScreen<PermissionsActivity>() },
        )
    }
}

class AboutActivity : ScreenActivity() {
    @Composable
    override fun Screen() = AboutScreen(onBack = ::finish)
}

class PermissionsActivity : ScreenActivity() {
    @Composable
    override fun Screen() = PermissionsScreen(onBack = ::finish)
}

/**
 * Pairing by QR code. A good scan starts pairing and puts the pairing screen
 * over MainActivity, whichever screen the scanner was opened from (onboarding,
 * Home or Settings): MainActivity is brought back with everything above it
 * cleared. Onboarding counts as done once the Mac has accepted the phone.
 */
class QrScannerActivity : ScreenActivity() {
    private val viewModel: MainViewModel by viewModels()

    @Composable
    override fun Screen() {
        QrScannerScreen(
            onScanned = { payload ->
                viewModel.handlePairingPayload(payload)
                startActivities(
                    arrayOf(
                        Intent(this, MainActivity::class.java)
                            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                        Intent(this, PairingActivity::class.java),
                    )
                )
                finish()
            },
            onDismiss = ::finish,
        )
    }
}

class PairingActivity : ScreenActivity() {
    @Composable
    override fun Screen() = PairingScreen(
        onScanAgain = {
            startScreen<QrScannerActivity>()
            finish()
        },
        onClose = ::finish,
    )
}

const val PREF_ONBOARDING_DONE = "onboarding_completed"

inline fun <reified A : Activity> Context.startScreen() {
    startActivity(Intent(this, A::class.java))
}
