package com.airbridge.ui

import android.app.Activity
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.CardColors
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.TopAppBarColors
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.Shapes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.airbridge.ui.theme.AirbridgeTypography
import com.materialkolor.PaletteStyle
import com.materialkolor.dynamicColorScheme

/** The AirBridge seed: sea green. Every role comes from it as a TonalSpot scheme. */
private val AirbridgeSeed = Color(0xFF3B6B5C)

// ──────────────────────────────────────────────
// Theme: the AirBridge palette, a stock Material 3 TonalSpot scheme generated
// from one sea-green seed (light and dark), Google Sans Flex type, the
// expressive motion scheme. The app keeps its own colours whatever the
// phone's wallpaper palette is.
// ──────────────────────────────────────────────
@Composable
fun AirbridgeTheme(
    themeMode: String = "system",
    content: @Composable () -> Unit
) {
    val darkTheme = when (themeMode) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }

    val colorScheme = remember(darkTheme) {
        dynamicColorScheme(seedColor = AirbridgeSeed, isDark = darkTheme, style = PaletteStyle.TonalSpot, contrastLevel = 0.0)
    }

    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val window = (view.context as Activity).window
            WindowCompat.getInsetsController(window, view).isAppearanceLightStatusBars = !darkTheme
            WindowCompat.getInsetsController(window, view).isAppearanceLightNavigationBars = !darkTheme
        }
    }

    MaterialExpressiveTheme(
        colorScheme = colorScheme,
        motionScheme = MotionScheme.expressive(),
        // Stock Material 3 shape tokens and type scale (on Google Sans Flex);
        // emphasis comes from the *Emphasized styles, never from a weight.
        shapes = Shapes(),
        typography = AirbridgeTypography,
        content = content
    )
}

// Semantyczny kolor "sukcesu" (np. przyznane uprawnienia) — M3 nie ma go w ColorScheme.
val ColorScheme.success: Color
    get() = if (surface.luminance() < 0.5f) Color(0xFF81C784) else Color(0xFF2E7D32)

/** Page colour: the surface itself, in both modes. */
val ColorScheme.pageBackground: Color
    get() = surface

/** Card container, one tonal step off [pageBackground] in both modes. */
val ColorScheme.cardContainer: Color
    get() = surfaceContainer

/** Navigation bar container: one container step off [pageBackground] so the dock reads as its own surface. */
val ColorScheme.dockContainer: Color
    get() = surfaceContainerHigh

/** Stock card colours with [cardContainer] as the container. */
@Composable
fun pageCardColors(): CardColors =
    CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.cardContainer)

/**
 * Top app bar colours that sit on [pageBackground], so the bar and the page
 * are one colour at rest and the bar steps up one container level once
 * content scrolls under it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun pageTopAppBarColors(tintWhenScrolled: Boolean = true): TopAppBarColors = TopAppBarDefaults.topAppBarColors(
    containerColor = MaterialTheme.colorScheme.pageBackground,
    scrolledContainerColor = if (tintWhenScrolled) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.pageBackground,
)

/**
 * Pure black or white for top bar titles: the tonal onSurface reads as
 * slightly coloured next to the page tint, which Marcin did not want there.
 */
val ColorScheme.pageTitleColor: Color
    get() = if (surface.luminance() < 0.5f) Color.White else Color.Black
