package com.airbridge.widget

import android.content.Context
import android.os.Build
import androidx.annotation.DrawableRes
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.floatPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.glance.ColorFilter
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.ImageProvider
import androidx.glance.appwidget.cornerRadius
import androidx.glance.background
import androidx.glance.color.ColorProviders
import androidx.glance.layout.Box
import androidx.glance.layout.fillMaxSize
import androidx.glance.material3.ColorProviders
import androidx.glance.unit.ColorProvider
import androidx.graphics.shapes.RoundedPolygon
import com.airbridge.R

/**
 * Whether the Mac is connected, for the widgets: actions and the brand icon
 * are dimmed to Material's disabled emphasis while it is not.
 */
val LocalMacConnected = compositionLocalOf { true }

/** Material's emphasis for disabled content. */
const val DisabledAlpha = 0.38f

/** Where a widget takes its colours from. */
enum class WidgetColors { WALLPAPER, MONOCHROME }

/** Light, dark, or following the system. */
enum class WidgetThemeMode { SYSTEM, LIGHT, DARK }

/**
 * The shape of the widget's action buttons: the Material 3 Expressive shapes
 * that are symmetric with their mass centred, in the library's order. Left out:
 * the tilted or one-sided ones (Slanted, Fan, Oval, Pill, PixelTriangle) and
 * those whose weight sits high or low (Arch, Arrow, SemiCircle, Triangle,
 * Heart); a centred icon looked off-centre in them. [drawable] is the shape as a vector for the widget
 * (generated from the same polygon); [polygon] draws it in the settings.
 */
enum class WidgetShape(@DrawableRes val drawable: Int, val polygon: () -> RoundedPolygon) {
    CIRCLE(R.drawable.widget_shape_circle, { MaterialShapes.Circle }),
    SQUARE(R.drawable.widget_shape_square, { MaterialShapes.Square }),
    DIAMOND(R.drawable.widget_shape_diamond, { MaterialShapes.Diamond }),
    CLAM_SHELL(R.drawable.widget_shape_clam_shell, { MaterialShapes.ClamShell }),
    PENTAGON(R.drawable.widget_shape_pentagon, { MaterialShapes.Pentagon }),
    GEM(R.drawable.widget_shape_gem, { MaterialShapes.Gem }),
    SUNNY(R.drawable.widget_shape_sunny, { MaterialShapes.Sunny }),
    VERY_SUNNY(R.drawable.widget_shape_very_sunny, { MaterialShapes.VerySunny }),
    COOKIE4_SIDED(R.drawable.widget_shape_cookie4_sided, { MaterialShapes.Cookie4Sided }),
    COOKIE6_SIDED(R.drawable.widget_shape_cookie6_sided, { MaterialShapes.Cookie6Sided }),
    COOKIE7_SIDED(R.drawable.widget_shape_cookie7_sided, { MaterialShapes.Cookie7Sided }),
    COOKIE9_SIDED(R.drawable.widget_shape_cookie9_sided, { MaterialShapes.Cookie9Sided }),
    COOKIE12_SIDED(R.drawable.widget_shape_cookie12_sided, { MaterialShapes.Cookie12Sided }),
    GHOSTISH(R.drawable.widget_shape_ghostish, { MaterialShapes.Ghostish }),
    CLOVER4_LEAF(R.drawable.widget_shape_clover4_leaf, { MaterialShapes.Clover4Leaf }),
    CLOVER8_LEAF(R.drawable.widget_shape_clover8_leaf, { MaterialShapes.Clover8Leaf }),
    BURST(R.drawable.widget_shape_burst, { MaterialShapes.Burst }),
    SOFT_BURST(R.drawable.widget_shape_soft_burst, { MaterialShapes.SoftBurst }),
    BOOM(R.drawable.widget_shape_boom, { MaterialShapes.Boom }),
    SOFT_BOOM(R.drawable.widget_shape_soft_boom, { MaterialShapes.SoftBoom }),
    FLOWER(R.drawable.widget_shape_flower, { MaterialShapes.Flower }),
    PUFFY(R.drawable.widget_shape_puffy, { MaterialShapes.Puffy }),
    PUFFY_DIAMOND(R.drawable.widget_shape_puffy_diamond, { MaterialShapes.PuffyDiamond }),
    PIXEL_CIRCLE(R.drawable.widget_shape_pixel_circle, { MaterialShapes.PixelCircle }),
    BUN(R.drawable.widget_shape_bun, { MaterialShapes.Bun });

    companion object {
        val Default = COOKIE9_SIDED
    }
}

/**
 * The button shapes of the widget being drawn: one shape for all, or, when
 * the settings hold a [WidgetSettings.shapeSeed], a different random shape for
 * each button, the same on every redraw until the user draws again.
 */
class WidgetShapes(private val shape: WidgetShape, seed: Long?) {
    private val shuffled = seed?.let { WidgetShape.entries.shuffled(kotlin.random.Random(it)) }

    /** The shape of the button at [index] (0 = first action). */
    fun at(index: Int): WidgetShape = shuffled?.let { it[index % it.size] } ?: shape
}

val LocalWidgetShapes = compositionLocalOf { WidgetShapes(WidgetShape.Default, null) }

/**
 * One placed widget's settings, kept in its Glance state (per widget) and
 * changed from WidgetSettingsActivity (the launcher's "Widget settings").
 */
data class WidgetSettings(
    val colors: WidgetColors = WidgetColors.WALLPAPER,
    val theme: WidgetThemeMode = WidgetThemeMode.SYSTEM,
    /** Opacity of the widget's background, 0..1; the buttons stay opaque. */
    val backgroundOpacity: Float = 1f,
    val shape: WidgetShape = WidgetShape.Default,
    /** Set when every button takes its own random shape; a new value draws again. */
    val shapeSeed: Long? = null,
) {
    val shapes get() = WidgetShapes(shape, shapeSeed)

    fun writeTo(prefs: androidx.datastore.preferences.core.MutablePreferences) {
        prefs[KEY_COLORS] = colors.name
        prefs[KEY_THEME] = theme.name
        prefs[KEY_OPACITY] = backgroundOpacity
        prefs[KEY_SHAPE] = shape.name
        if (shapeSeed != null) prefs[KEY_SHAPE_SEED] = shapeSeed else prefs.remove(KEY_SHAPE_SEED)
    }

    companion object {
        private val KEY_COLORS = stringPreferencesKey("colors")
        private val KEY_THEME = stringPreferencesKey("theme")
        private val KEY_OPACITY = floatPreferencesKey("background_opacity")
        private val KEY_SHAPE = stringPreferencesKey("button_shape")
        private val KEY_SHAPE_SEED = longPreferencesKey("button_shape_seed")

        fun from(prefs: Preferences?): WidgetSettings = WidgetSettings(
            colors = prefs?.get(KEY_COLORS)?.let { runCatching { WidgetColors.valueOf(it) }.getOrNull() } ?: WidgetColors.WALLPAPER,
            theme = prefs?.get(KEY_THEME)?.let { runCatching { WidgetThemeMode.valueOf(it) }.getOrNull() } ?: WidgetThemeMode.SYSTEM,
            backgroundOpacity = (prefs?.get(KEY_OPACITY) ?: 1f).coerceIn(0f, 1f),
            shape = prefs?.get(KEY_SHAPE)?.let { runCatching { WidgetShape.valueOf(it) }.getOrNull() } ?: WidgetShape.Default,
            shapeSeed = prefs?.get(KEY_SHAPE_SEED),
        )
    }
}

/**
 * The widget's Material colours for [settings]. Wallpaper colours that follow
 * the system theme are Glance's own dynamic colours, read from the system's
 * resources, so they change with the wallpaper by themselves; every other
 * combination is built from a colour scheme.
 */
@Composable
fun WidgetTheme(context: Context, settings: WidgetSettings, content: @Composable () -> Unit) {
    val live = settings.colors == WidgetColors.WALLPAPER &&
        settings.theme == WidgetThemeMode.SYSTEM &&
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    if (live) {
        GlanceTheme(content = content)
        return
    }
    val (light, dark) = schemes(context, settings.colors)
    val colors: ColorProviders = when (settings.theme) {
        WidgetThemeMode.SYSTEM -> ColorProviders(light = light, dark = dark)
        WidgetThemeMode.LIGHT -> ColorProviders(light = light, dark = light)
        WidgetThemeMode.DARK -> ColorProviders(light = dark, dark = dark)
    }
    GlanceTheme(colors = colors, content = content)
}

/**
 * The widget's background in [color] at [opacity], in the launcher's rounded
 * shape. The colour is applied as a tint, so a dynamic colour stays dynamic.
 */
@Composable
fun WidgetBackground(color: ColorProvider, opacity: Float, content: @Composable () -> Unit) {
    val shape = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        GlanceModifier.cornerRadius(android.R.dimen.system_app_widget_background_radius)
    } else {
        GlanceModifier
    }
    Box(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(
                imageProvider = ImageProvider(R.drawable.widget_background),
                alpha = opacity,
                colorFilter = ColorFilter.tint(color),
            )
            .then(shape),
    ) {
        content()
    }
}

private fun schemes(context: Context, colors: WidgetColors): Pair<ColorScheme, ColorScheme> = when {
    colors == WidgetColors.MONOCHROME -> MonochromeLight to MonochromeDark
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> dynamicLightColorScheme(context) to dynamicDarkColorScheme(context)
    else -> lightColorScheme() to darkColorScheme()
}

/**
 * Greys only, like the black-and-white app icon and the system's monochrome
 * wallpaper style; the roles the widget uses follow M3's neutral tones.
 */
private val MonochromeLight = lightColorScheme(
    primary = Color(0xFF1F1F1F), onPrimary = Color.White,
    primaryContainer = Color(0xFFE3E3E3), onPrimaryContainer = Color(0xFF1F1F1F),
    secondary = Color(0xFF474747), onSecondary = Color.White,
    secondaryContainer = Color(0xFFE3E3E3), onSecondaryContainer = Color(0xFF1F1F1F),
    tertiary = Color(0xFF1F1F1F), onTertiary = Color.White,
    tertiaryContainer = Color(0xFFE3E3E3), onTertiaryContainer = Color(0xFF1F1F1F),
    background = Color(0xFFF9F9F9), onBackground = Color(0xFF1F1F1F),
    surface = Color(0xFFF9F9F9), onSurface = Color(0xFF1F1F1F),
    surfaceVariant = Color(0xFFE3E3E3), onSurfaceVariant = Color(0xFF474747),
    outline = Color(0xFF757575),
)

private val MonochromeDark = darkColorScheme(
    primary = Color(0xFFE3E3E3), onPrimary = Color(0xFF1F1F1F),
    primaryContainer = Color(0xFF474747), onPrimaryContainer = Color(0xFFE3E3E3),
    secondary = Color(0xFFC6C6C6), onSecondary = Color(0xFF1F1F1F),
    secondaryContainer = Color(0xFF474747), onSecondaryContainer = Color(0xFFE3E3E3),
    tertiary = Color(0xFFE3E3E3), onTertiary = Color(0xFF1F1F1F),
    tertiaryContainer = Color(0xFF474747), onTertiaryContainer = Color(0xFFE3E3E3),
    background = Color(0xFF131313), onBackground = Color(0xFFE3E3E3),
    surface = Color(0xFF131313), onSurface = Color(0xFFE3E3E3),
    surfaceVariant = Color(0xFF474747), onSurfaceVariant = Color(0xFFC6C6C6),
    outline = Color(0xFF919191),
)
