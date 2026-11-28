package com.airbridge.ui.navigation

import android.content.SharedPreferences
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.IntOffset
import androidx.core.content.edit
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.runtime.rememberNavBackStack
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.ui.NavDisplay
import com.airbridge.pairing.QrScannerScreen
import com.airbridge.ui.AboutScreen
import com.airbridge.ui.ClipboardScreen
import com.airbridge.ui.MainViewModel
import com.airbridge.ui.OnboardingScreen
import com.airbridge.ui.PairingSuccessScreen
import com.airbridge.ui.SettingsScreen
import com.airbridge.ui.TabsScreen
import com.airbridge.ui.pageBackground

private const val ONBOARDING_DONE = "onboarding_completed"

/**
 * The app's screen graph. Pushed screens slide in a quarter of the width with a
 * fade on the theme's springs; the back gesture plays the same transition in
 * reverse, following the finger, and can be cancelled.
 */
@Composable
fun AppNavHost(
    viewModel: MainViewModel,
    prefs: SharedPreferences,
    startAtOnboarding: Boolean,
    onThemeChanged: (String) -> Unit,
) {
    val backStack = rememberNavBackStack(if (startAtOnboarding) AppRoute.Onboarding else AppRoute.Tabs)
    val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<IntOffset>()
    val effects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()

    fun finishOnboarding() {
        prefs.edit { putBoolean(ONBOARDING_DONE, true) }
        backStack.replaceAllWith(AppRoute.Tabs)
    }

    NavDisplay(
        backStack = backStack,
        // Entries slide a quarter width while cross-fading, so the host must
        // carry the surface colour itself or the window background shows at the edges.
        modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.pageBackground),
        // NavDisplay only handles back while the stack has more than one entry, so the tabs' own BackHandlers win at the root and the stack never empties.
        onBack = { backStack.removeLastOrNull() },
        entryDecorators = listOf(
            rememberSaveableStateHolderNavEntryDecorator(),
            rememberViewModelStoreNavEntryDecorator(),
        ),
        transitionSpec = {
            (slideInHorizontally(spatial) { it / 4 } + fadeIn(effects)) togetherWith
                (slideOutHorizontally(spatial) { -it / 4 } + fadeOut(effects))
        },
        popTransitionSpec = {
            (slideInHorizontally(spatial) { -it / 4 } + fadeIn(effects)) togetherWith
                (slideOutHorizontally(spatial) { it / 4 } + fadeOut(effects))
        },
        // The back gesture scrubs the same transition the back arrow plays.
        // NavDisplay's own default only shrinks the leaving screen to 70 % and
        // then drops it at that size, with no fade or slide to finish on.
        predictivePopTransitionSpec = {
            (slideInHorizontally(spatial) { -it / 4 } + fadeIn(effects)) togetherWith
                (slideOutHorizontally(spatial) { it / 4 } + fadeOut(effects))
        },
        entryProvider = entryProvider {
            entry<AppRoute.Onboarding> {
                OnboardingScreen(
                    onFinished = { finishOnboarding() },
                    onScanQr = { backStack.pushIfAbsent(AppRoute.QrScanner) },
                    onSkipPairing = { finishOnboarding() },
                )
            }
            entry<AppRoute.Tabs> {
                TabsScreen(
                    viewModel = viewModel,
                    onOpenSettings = { backStack.pushIfAbsent(AppRoute.Settings) },
                    onScanQr = { backStack.pushIfAbsent(AppRoute.QrScanner) },
                    onOpenClipboard = { backStack.pushIfAbsent(AppRoute.Clipboard) },
                )
            }
            entry<AppRoute.Clipboard> {
                ClipboardScreen(onBack = { backStack.popIfTop(AppRoute.Clipboard) })
            }
            entry<AppRoute.Settings> {
                SettingsScreen(
                    prefs = prefs,
                    onThemeChanged = onThemeChanged,
                    onScanQr = { backStack.pushIfAbsent(AppRoute.QrScanner) },
                    onBack = { backStack.popIfTop(AppRoute.Settings) },
                    onOpenAbout = { backStack.pushIfAbsent(AppRoute.About) },
                    onOpenPermissions = { backStack.pushIfAbsent(AppRoute.Permissions) },
                )
            }
            entry<AppRoute.Permissions> {
                com.airbridge.ui.PermissionsScreen(onBack = { backStack.popIfTop(AppRoute.Permissions) })
            }
            entry<AppRoute.About> {
                AboutScreen(onBack = { backStack.popIfTop(AppRoute.About) })
            }
            entry<AppRoute.QrScanner> {
                QrScannerScreen(
                    onScanned = { payload ->
                        viewModel.handlePairingPayload(payload)
                        prefs.edit { putBoolean(ONBOARDING_DONE, true) }
                        backStack.replaceAllWith(AppRoute.Tabs, AppRoute.PairingSuccess("Mac"))
                    },
                    onDismiss = { backStack.popIfTop(AppRoute.QrScanner) },
                )
            }
            entry<AppRoute.PairingSuccess> { key ->
                PairingSuccessScreen(
                    deviceName = key.deviceName,
                    onContinue = { backStack.popIfTop(key) },
                )
            }
        },
    )
}
