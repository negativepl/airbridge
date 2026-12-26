package com.airbridge.ui

import android.app.Activity
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.view.Window
import android.view.WindowInsetsController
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.airbridge.ui.theme.AirbridgeTypography
import com.materialkolor.PaletteStyle
import com.materialkolor.dynamicColorScheme

/** The AirBridge seed: cobalt, after Luminous Blue (WGSN x Coloro Colour of the Year 2027, Coloro 125-28-38). Every role comes from it as a TonalSpot scheme. */
private val AirbridgeSeed = Color(0xFF2A52BE)

// ──────────────────────────────────────────────
// Theme: the AirBridge palette, a stock Material 3 TonalSpot scheme generated
// from one cobalt seed (light and dark), Google Sans Flex type, the
// expressive motion scheme. The app keeps its own colours whatever the
// phone's wallpaper palette is.
// ──────────────────────────────────────────────
@Composable
fun AirbridgeTheme(
    themeMode: String = "system",
    content: @Composable () -> Unit
) {
    val darkTheme = isDarkTheme(themeMode, systemDark = isSystemInDarkTheme())

    // SPIKE: black and white by default. With dynamic colour on (Android 12+)
    // the scheme is the phone's own Material You: "System" takes Android's
    // scheme as is; the other styles rebuild it from the phone's seed colour
    // (system_accent1_500) in that palette style.
    val context = androidx.compose.ui.platform.LocalContext.current
    val wallpaper = com.airbridge.ui.home.rememberMacWallpaper()
    val appearance = rememberAppearancePrefs()
    val dynamicAvailable = android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S
    // The wallpaper accent, read through the composition so a new wallpaper
    // (a configuration change) recomposes with the new colour.
    val accent = if (dynamicAvailable) androidx.compose.ui.res.colorResource(android.R.color.system_accent1_500) else Color.Unspecified
    val colorScheme = remember(darkTheme, appearance, dynamicAvailable, accent) {
        if (!appearance.dynamic || !dynamicAvailable) {
            monochromeScheme(darkTheme)
        } else {
            val style = appearance.style.palette
            if (style == null) {
                if (darkTheme) androidx.compose.material3.dynamicDarkColorScheme(context)
                else androidx.compose.material3.dynamicLightColorScheme(context)
            } else {
                dynamicColorScheme(
                    seedColor = accent,
                    isDark = darkTheme,
                    style = style,
                    contrastLevel = 0.0
                )
            }
        }
    }

    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            setSystemBarIcons((view.context as Activity).window, darkTheme)
        }
    }

    MaterialExpressiveTheme(
        colorScheme = colorScheme,
        motionScheme = MotionScheme.expressive(),
        // Stock Material 3 shape tokens and type scale (on Google Sans Flex);
        // emphasis comes from the *Emphasized styles, never from a weight.
        shapes = Shapes(),
        typography = AirbridgeTypography,
        content = { androidx.compose.runtime.CompositionLocalProvider(com.airbridge.ui.home.LocalMacWallpaper provides wallpaper, content = content) }
    )
}

/**
 * Text in neutral graphite instead of the blue-tinted near-black of the
 * tonal scheme, measured off Google One: #303333 for text on light surfaces,
 * a mid grey for secondary text; the dark theme gets the matching light greys.
 */
private fun ColorScheme.withNeutralText(dark: Boolean): ColorScheme =
    if (dark) copy(onSurface = Color(0xFFE3E3E3), onSurfaceVariant = Color(0xFFC4C7C5), onBackground = Color(0xFFE3E3E3))
    else copy(onSurface = Color(0xFF303333), onSurfaceVariant = Color(0xFF5C5F5F), onBackground = Color(0xFF303333))

// Semantyczny kolor "sukcesu" (np. przyznane uprawnienia) — M3 nie ma go w ColorScheme.
val ColorScheme.success: Color
    get() = if (surface.luminance() < 0.5f) Color(0xFF81C784) else Color(0xFF2E7D32)

private val ColorScheme.isLight: Boolean
    get() = surface.luminance() > 0.5f

/**
 * Page colour. Light mode follows Google One: a grey page (surfaceContainer)
 * under white cards. Dark mode keeps the surface itself.
 */
val ColorScheme.pageBackground: Color
    // SPIKE (wariant A): a mid-tone page in the wallpaper's hue, as in Brink.
    get() = if (isLight) surfaceContainer else surfaceContainerHigh

/** Card container: white on the grey page in light mode, one tonal step up in dark mode. */
val ColorScheme.cardContainer: Color
    // SPIKE: light: white cards on the grey page (Google One); dark: one tonal
    // step above the page. Never the tone of secondaryContainer, so tonal
    // buttons inside a card keep their own fill (with dynamic colour the
    // light Highest container and secondaryContainer were the same tone).
    get() = if (isLight) surfaceContainerLowest else surfaceContainerHighest

/** Navigation bar container: one container step off [pageBackground] so the dock reads as its own surface. */
val ColorScheme.dockContainer: Color
    get() = surfaceContainerHighest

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

/** Top bar titles: the neutral onSurface graphite, like the rest of the text. */
val ColorScheme.pageTitleColor: Color
    get() = onSurface

/**
 * SPIKE: the dynamic colour style. [palette] null is Android's own scheme;
 * the others rebuild it from the phone's seed colour in palette styles that
 * keep the wallpaper's hue and only differ in strength (Expressive turned a
 * green wallpaper purple and orange, Neutral nearly grey).
 */
enum class ColorStyle(val key: String, val palette: PaletteStyle?) {
    System("system", null),
    Tonal("tonal", PaletteStyle.TonalSpot),
    Vibrant("vibrant", PaletteStyle.Vibrant),
    Fidelity("fidelity", PaletteStyle.Fidelity);

    companion object {
        fun of(key: String?) = entries.firstOrNull { it.key == key } ?: System
    }
}

/** Preference keys of the colour options (in airbridge_prefs). */
const val PREF_DYNAMIC_COLOR = "dynamic_color"

/** Material You is on until the user turns it off, in the System style (the phone's own scheme). */
const val DEFAULT_DYNAMIC_COLOR = true
const val PREF_COLOR_STYLE = "color_style"

data class AppearancePrefs(val dynamic: Boolean, val style: ColorStyle)

/**
 * The theme mode ("light", "dark", "system") from the app's preferences, kept
 * current: Settings is its own activity and writes it there, the screens
 * underneath pick the change up through the listener.
 */
@Composable
fun rememberThemeMode(): String {
    val context = androidx.compose.ui.platform.LocalContext.current
    val prefs = remember { context.getSharedPreferences("airbridge_prefs", android.content.Context.MODE_PRIVATE) }
    fun read() = prefs.getString(PREF_THEME_MODE, DEFAULT_THEME_MODE) ?: DEFAULT_THEME_MODE
    var state by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(read()) }
    androidx.compose.runtime.DisposableEffect(prefs) {
        val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == PREF_THEME_MODE) state = read()
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    return state
}

internal fun isDarkTheme(themeMode: String, systemDark: Boolean): Boolean = when (themeMode) {
    "light" -> false
    "dark" -> true
    else -> systemDark
}

private fun setSystemBarIcons(window: Window, darkTheme: Boolean) {
    WindowCompat.getInsetsController(window, window.decorView).run {
        isAppearanceLightStatusBars = !darkTheme
        isAppearanceLightNavigationBars = !darkTheme
    }
    // Up to Android 14 the line above only sets the legacy flags, which the
    // system ignores once anything has used the newer call, as the splash
    // screen does on Android 12.
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        val light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
            WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
        window.insetsController?.setSystemBarsAppearance(if (darkTheme) 0 else light, light)
    }
}

/** The system bar icons for the theme in use, for code that runs outside the composition. */
internal fun Activity.restoreSystemBarIcons() {
    val mode = getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE)
        .getString(PREF_THEME_MODE, DEFAULT_THEME_MODE) ?: DEFAULT_THEME_MODE
    setSystemBarIcons(window, isDarkTheme(mode, resources.configuration.isNight()))
}

private fun Configuration.isNight(): Boolean =
    uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

const val PREF_THEME_MODE = "theme_mode"
const val DEFAULT_THEME_MODE = "dark"

/** The colour options, live: Settings writes the preferences, every themed screen follows. */
@Composable
private fun rememberAppearancePrefs(): AppearancePrefs {
    val context = androidx.compose.ui.platform.LocalContext.current
    val prefs = remember { context.getSharedPreferences("airbridge_prefs", android.content.Context.MODE_PRIVATE) }
    fun read() = AppearancePrefs(
        dynamic = prefs.getBoolean(PREF_DYNAMIC_COLOR, DEFAULT_DYNAMIC_COLOR),
        style = ColorStyle.of(prefs.getString(PREF_COLOR_STYLE, null))
    )
    var state by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(read()) }
    androidx.compose.runtime.DisposableEffect(prefs) {
        val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == PREF_DYNAMIC_COLOR || key == PREF_COLOR_STYLE) state = read()
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    return state
}

/**
 * SPIKE: black and white. Dark: black page, cards one grey step up, white as
 * the accent; light: the mirror image. No hue anywhere; colour comes only from
 * the wallpaper on the cover.
 */
private fun monochromeScheme(dark: Boolean): ColorScheme {
    val base = dynamicColorScheme(seedColor = Color.Gray, isDark = dark, style = PaletteStyle.Monochrome, contrastLevel = 0.0)
    return if (dark) base.copy(
        primary = Color.White, onPrimary = Color.Black,
        primaryContainer = Color(0xFF2C2C2E), onPrimaryContainer = Color.White,
        secondary = Color(0xFFD1D1D6), onSecondary = Color.Black,
        secondaryContainer = Color(0xFF2C2C2E), onSecondaryContainer = Color.White,
        tertiary = Color(0xFFD1D1D6), onTertiary = Color.Black,
        background = Color.Black, surface = Color.Black,
        surfaceContainerLowest = Color.Black, surfaceContainerLow = Color(0xFF0E0E0F), surfaceContainer = Color(0xFF121213),
        surfaceContainerHigh = Color.Black, surfaceContainerHighest = Color(0xFF1C1C1E),
        onSurface = Color(0xFFF2F2F2), onSurfaceVariant = Color(0xFF9A9AA0), onBackground = Color(0xFFF2F2F2),
        outline = Color(0xFF48484A), outlineVariant = Color(0xFF2C2C2E),
    ) else base.copy(
        primary = Color.Black, onPrimary = Color.White,
        primaryContainer = Color(0xFFE5E5EA), onPrimaryContainer = Color.Black,
        secondary = Color(0xFF3A3A3C), onSecondary = Color.White,
        secondaryContainer = Color(0xFFE5E5EA), onSecondaryContainer = Color.Black,
        tertiary = Color(0xFF3A3A3C), onTertiary = Color.White,
        background = Color(0xFFF2F2F7), surface = Color(0xFFF2F2F7),
        surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFF7F7FA), surfaceContainer = Color(0xFFF2F2F7),
        surfaceContainerHigh = Color(0xFFEAEAEF), surfaceContainerHighest = Color.White,
        onSurface = Color(0xFF111111), onSurfaceVariant = Color(0xFF6C6C70), onBackground = Color(0xFF111111),
        outline = Color(0xFFC7C7CC), outlineVariant = Color(0xFFE5E5EA),
    )
}
