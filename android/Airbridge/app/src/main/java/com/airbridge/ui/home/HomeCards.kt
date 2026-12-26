package com.airbridge.ui.home

import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import java.util.Locale
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ButtonGroupScope
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.ButtonGroup
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.expandVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.DocumentScanner
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ButtonShapes
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.airbridge.ui.percentText
import com.airbridge.BuildConfig
import com.airbridge.R
import com.airbridge.ui.isVersionMismatch
import com.airbridge.protocol.MacInfo
import androidx.compose.ui.unit.IntOffset
import com.airbridge.ui.success
import com.airbridge.ui.PageCard
import com.airbridge.ui.cardContainer
import com.airbridge.ui.components.morphClip
import com.airbridge.ui.components.rememberMorph
import com.airbridge.ui.theme.tabular
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt
import androidx.compose.foundation.Canvas
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.material3.ripple
import androidx.compose.ui.semantics.Role

/** The link to the paired Mac as Home shows it. */
enum class MacLinkState { Connecting, Connected, Offline, Issue }

/** Data on screen never overshoots: bars and fills move on the standard (non-bouncy) spring. */
private val dataSpec = MotionScheme.standard().defaultSpatialSpec<Float>()

/** At or below this the battery reads as low (while not charging). */
private const val LOW_BATTERY_PERCENT = 15

// ── Mac ─────────────────────────────────────────────────────────────────────

/**
 * The paired Mac: its wallpaper cut into a shape that is the link itself
 * (Cookie9Sided while connected, a circle otherwise, morphing on change),
 * a status dot, the name, and the Mac's battery as a thick fill pill.
 * Tapping the card asks whether to disconnect.
 */
@Composable
fun MacCard(
    state: MacLinkState,
    name: String,
    info: MacInfo?,
    wallpaperBase64: String?,
    issueMessage: String?,
    onDisconnect: () -> Unit,
    onReconnect: () -> Unit,
    onRepair: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var confirmDisconnect by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state) { if (state != MacLinkState.Connected) confirmDisconnect = false }

    PageCard(
        onClick = { if (state == MacLinkState.Connected) confirmDisconnect = true },
        modifier = modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .animateContentSize(MotionScheme.standard().defaultSpatialSpec())
                .padding(20.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                MacPicture(wallpaperBase64, state)
                Spacer(Modifier.width(20.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        name,
                        style = MaterialTheme.typography.titleLarge,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    val status = when (state) {
                        MacLinkState.Connecting -> stringResource(R.string.connecting)
                        MacLinkState.Offline -> stringResource(R.string.not_connected)
                        MacLinkState.Issue -> issueMessage
                        MacLinkState.Connected -> null
                    }
                    if (state == MacLinkState.Connected && info != null && info.batteryPercent >= 0) {
                        BatteryLine(info)
                    }
                    if (state == MacLinkState.Connected && info != null &&
                        isVersionMismatch(info.appVersion, BuildConfig.VERSION_NAME)
                    ) {
                        Text(
                            stringResource(R.string.update_version_mismatch, info.appVersion),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.tertiary
                        )
                    }
                    if (status != null) {
                        Text(
                            status,
                            style = MaterialTheme.typography.bodyMedium,
                            color = if (state == MacLinkState.Issue) MaterialTheme.colorScheme.error
                            else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }
            when {
                state == MacLinkState.Offline -> {
                    Spacer(Modifier.height(16.dp))
                    Button(onClick = onReconnect, shapes = ButtonDefaults.shapes()) {
                        Text(stringResource(R.string.reconnect))
                    }
                }
                state == MacLinkState.Issue -> {
                    Spacer(Modifier.height(16.dp))
                    Button(onClick = onRepair, shapes = ButtonDefaults.shapes()) {
                        Text(stringResource(R.string.repair_action_scan))
                    }
                }
            }
        }
    }

    if (confirmDisconnect) {
        AlertDialog(
            onDismissRequest = { confirmDisconnect = false },
            title = { Text(stringResource(R.string.disconnect)) },
            text = { Text(stringResource(R.string.home_disconnect_confirm, name)) },
            confirmButton = {
                TextButton(onClick = { confirmDisconnect = false; onDisconnect() }, shapes = ButtonDefaults.shapes()) {
                    Text(stringResource(R.string.disconnect))
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmDisconnect = false }, shapes = ButtonDefaults.shapes()) {
                    Text(stringResource(R.string.send_confirm_cancel))
                }
            }
        )
    }
}

/**
 * Where the status dot sits on Cookie9Sided: the valley nearest the bottom
 * right diagonal, found from the shape's own curves (sampled in the unit
 * square), and the turn that puts that valley exactly on 45 degrees. [radius]
 * is the valley's distance from the square's centre, the point the outline
 * is turned around.
 */
private object CookieValley {
    const val ANGLE = 45.0
    val rotation: Float
    val radius: Float

    init {
        val poly = MaterialShapes.Cookie9Sided
        val cx = poly.centerX; val cy = poly.centerY
        var minR = Float.MAX_VALUE
        val pts = ArrayList<FloatArray>()
        for (c in poly.cubics) {
            for (i in 0..63) {
                val t = i / 63f; val u = 1 - t
                val x = u * u * u * c.anchor0X + 3 * u * u * t * c.control0X + 3 * u * t * t * c.control1X + t * t * t * c.anchor1X
                val y = u * u * u * c.anchor0Y + 3 * u * u * t * c.control0Y + 3 * u * t * t * c.control1Y + t * t * t * c.anchor1Y
                val r = kotlin.math.hypot(x - cx, y - cy)
                if (r < minR) minR = r
                pts += floatArrayOf(x, y, r)
            }
        }
        // Of the valley floors (the smallest radius), the one closest to 45 degrees.
        fun diff(a: Double) = kotlin.math.abs(((a - ANGLE + 540.0) % 360.0) - 180.0)
        val valley = pts.filter { it[2] <= minR * 1.0005f }.minBy {
            diff(Math.toDegrees(kotlin.math.atan2((it[1] - 0.5f).toDouble(), (it[0] - 0.5f).toDouble())))
        }
        val dx = (valley[0] - 0.5f).toDouble(); val dy = (valley[1] - 0.5f).toDouble()
        val angle = Math.toDegrees(kotlin.math.atan2(dy, dx))
        rotation = (((ANGLE - angle + 540.0) % 360.0) - 180.0).toFloat()
        radius = kotlin.math.hypot(dx, dy).toFloat()
    }
}

/**
 * The wallpaper in the link shape with a status dot on its edge. Connecting:
 * the circle with a loading indicator over it. Connected: it morphs into
 * Cookie9Sided on the expressive spring (one elastic squeeze); lost: back to
 * the circle on the standard spring, no bounce.
 */
@Composable
internal fun MacPicture(wallpaperBase64: String?, state: MacLinkState, size: androidx.compose.ui.unit.Dp = 76.dp, bitmap: ImageBitmap? = null) {
    val morph = rememberMorph(MaterialShapes.Circle, MaterialShapes.Cookie9Sided)
    val connected = state == MacLinkState.Connected
    val progress = remember { Animatable(if (connected) 1f else 0f) }
    val expressive = MaterialTheme.motionScheme.fastSpatialSpec<Float>()
    LaunchedEffect(connected) {
        if (connected) progress.animateTo(1f, expressive)
        else progress.animateTo(0f, MotionScheme.standard().defaultSpatialSpec())
    }
    // A bitmap handed in (the theme's wallpaper, from the cache at start) wins,
    // so the picture is there on the first frame instead of after decoding.
    val decoded by produceState<ImageBitmap?>(null, wallpaperBase64, bitmap) {
        value = if (bitmap != null) null else wallpaperBase64?.let { decodeWallpaper(it) }
    }
    val wallpaper = bitmap ?: decoded
    val colors = MaterialTheme.colorScheme
    val dotColor by animateColorAsState(
        when (state) {
            // SPIKE: green means connected, whatever the scheme.
            MacLinkState.Connected -> colors.success
            MacLinkState.Connecting -> colors.tertiary
            MacLinkState.Offline -> colors.outline
            MacLinkState.Issue -> colors.error
        },
        MaterialTheme.motionScheme.defaultEffectsSpec(),
        label = "macDot"
    )
    Box(modifier = Modifier.size(size)) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                // Turned slightly so a valley of the cookie faces the status dot.
                .morphClip(morph, { progress.value }, { CookieValley.rotation })
                .background(colors.primaryContainer),
            contentAlignment = Alignment.Center
        ) {
            Crossfade(wallpaper, animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(), label = "macWallpaper") { image ->
                if (image != null) {
                    Image(image, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                } else {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Laptop, contentDescription = null, tint = colors.onPrimaryContainer, modifier = Modifier.size(36.dp))
                    }
                }
            }
            // No loading indicator over the picture: on the laptop glyph it read
            // as a black blob. Connecting shows in the line under the name.
        }
        // The dot's centre on the outline at 45 degrees: in the cookie's valley
        // when connected, on the circle otherwise, moving with the morph.
        val dot = if (size < 76.dp) 16.dp else 20.dp
        Box(
            modifier = Modifier
                .offset {
                    val r = 0.5f + (CookieValley.radius - 0.5f) * progress.value.coerceIn(0f, 1f)
                    val k = (CookieValley.ANGLE * Math.PI / 180.0)
                    val px = size.toPx(); val half = dot.toPx() / 2
                    IntOffset(
                        (px * (0.5f + r * kotlin.math.cos(k).toFloat()) - half).roundToInt(),
                        (px * (0.5f + r * kotlin.math.sin(k).toFloat()) - half).roundToInt()
                    )
                }
                .size(dot)
                .clip(CircleShape)
                .border(1.5.dp, colors.cardContainer, CircleShape)
                .background(dotColor)
        )
    }
}

private suspend fun decodeWallpaper(base64: String): ImageBitmap? = withContext(Dispatchers.Default) {
    runCatching {
        val bytes = Base64.decode(base64, Base64.NO_WRAP)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        // The picture is shown at 76 dp: about 256 px is plenty.
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 256) sample *= 2
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
            ?.asImageBitmap()
    }.getOrNull()
}

/**
 * The Mac's battery under its name: a horizontal battery glyph filled to the
 * level, then one phrase, "100%, na zasilaczu", the percentage in the
 * stronger colour and weight, the power source in the quieter one.
 * Charging fills the glyph with the primary colour, low battery (not
 * charging) turns glyph and percentage to the error colour.
 */
@Composable
internal fun BatteryLine(info: MacInfo) {
    val colors = MaterialTheme.colorScheme
    val low = info.batteryPercent <= LOW_BATTERY_PERCENT && !info.batteryCharging
    val strong = if (low) colors.error else colors.onSurface
    val fill = when {
        low -> colors.error
        info.batteryCharging -> colors.primary
        else -> colors.onSurface
    }
    val power = stringResource(
        when {
            info.batteryCharging -> R.string.home_power_charging
            info.onACPower -> R.string.home_power_adapter
            else -> R.string.home_power_battery
        }
    )
    // Text boxes trimmed to the glyphs, so centring lines up with the battery.
    val tight = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.Both)
    Row(
        modifier = Modifier.padding(top = 6.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically
    ) {
        BatteryGlyph(level = info.batteryPercent / 100f, outline = colors.onSurfaceVariant, fill = fill)
        Spacer(Modifier.width(8.dp))
        // Tabular figures on the number only: the font's tnum also widens
        // the comma and the space after it.
        val percentStyle = MaterialTheme.typography.labelLargeEmphasized.tabular().toSpanStyle().copy(color = strong)
        val text = buildAnnotatedString {
            withStyle(percentStyle) { append(percentText(info.batteryPercent)) }
            append(stringResource(R.string.home_power_joiner, power))
        }
        Text(
            text,
            style = MaterialTheme.typography.bodyMedium.copy(lineHeightStyle = tight),
            color = colors.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

/** A horizontal battery like the status bar's: outline, terminal nub, fill to [level]. */
@Composable
private fun BatteryGlyph(level: Float, outline: Color, fill: Color) {
    val shown by animateFloatAsState(level.coerceIn(0f, 1f), dataSpec, label = "batteryGlyph")
    Canvas(modifier = Modifier.size(width = 24.dp, height = 12.dp)) {
        val stroke = 1.5.dp.toPx()
        val nub = 2.dp.toPx()
        val bodyW = size.width - nub - 1.dp.toPx()
        val r = 3.dp.toPx()
        drawRoundRect(
            color = outline,
            topLeft = Offset(stroke / 2, stroke / 2),
            size = Size(bodyW - stroke, size.height - stroke),
            cornerRadius = CornerRadius(r),
            style = Stroke(stroke)
        )
        val nubH = size.height * 0.42f
        drawRoundRect(
            color = outline,
            topLeft = Offset(size.width - nub, (size.height - nubH) / 2),
            size = Size(nub, nubH),
            cornerRadius = CornerRadius(nub / 2)
        )
        val inset = stroke + 1.dp.toPx()
        val innerW = (bodyW - 2 * inset) * shown
        if (innerW > 0f) {
            drawRoundRect(
                color = fill,
                topLeft = Offset(inset, inset),
                size = Size(innerW, size.height - 2 * inset),
                cornerRadius = CornerRadius(r - inset / 2)
            )
        }
    }
}

// ── Transfer ────────────────────────────────────────────────────────────────

/**
 * A transfer in progress: direction tile, what and which file, cancel; the
 * wavy bar (it flattens by itself at both ends); percent, bytes and time left.
 */
@Composable
fun TransferCard(
    fileName: String?,
    sending: Boolean,
    progress: Float,
    totalBytes: Long,
    etaSeconds: Int,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val shown by animateFloatAsState(progress.coerceIn(0f, 1f), dataSpec, label = "transfer")
    PageCard(modifier = modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    modifier = Modifier.size(44.dp).clip(RoundedCornerShape(12.dp)).background(colors.primaryContainer),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        if (sending) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward,
                        contentDescription = null,
                        tint = colors.onPrimaryContainer
                    )
                }
                Spacer(Modifier.width(16.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        stringResource(if (sending) R.string.transfer_to_mac else R.string.transfer_from_mac),
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.onSurfaceVariant
                    )
                    if (fileName != null) {
                        Text(fileName, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    }
                }
                Spacer(Modifier.width(8.dp))
                FilledTonalIconButton(
                    onClick = onCancel,
                    shapes = IconButtonDefaults.shapes(),
                    colors = IconButtonDefaults.filledTonalIconButtonColors(containerColor = colors.surfaceContainerHighest)
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.transfer_cancel))
                }
            }
            Spacer(Modifier.height(16.dp))
            LinearWavyProgressIndicator(
                progress = { shown },
                modifier = Modifier.fillMaxWidth(),
                color = colors.primary,
                trackColor = colors.surfaceContainerHighest
            )
            Spacer(Modifier.height(12.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    percentText((progress.coerceIn(0f, 1f) * 100).toInt()),
                    style = MaterialTheme.typography.labelLargeEmphasized.tabular(),
                    color = colors.primary
                )
                if (totalBytes > 0) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        bytesOf((progress * totalBytes).toLong(), totalBytes),
                        style = MaterialTheme.typography.bodyMedium.tabular(),
                        color = colors.onSurfaceVariant
                    )
                }
                Spacer(Modifier.weight(1f))
                if (etaSeconds > 0) {
                    Text(
                        stringResource(R.string.transfer_eta, formatEta(etaSeconds)),
                        style = MaterialTheme.typography.bodyMedium.tabular(),
                        color = colors.onSurfaceVariant
                    )
                }
            }
        }
    }
}

/** "18,4 z 43,8 MB": both figures in the unit of the total, in the device locale. */
@Composable
private fun bytesOf(done: Long, total: Long): String {
    val (div, unit) = when {
        total >= 1L shl 30 -> (1L shl 30).toDouble() to "GB"
        total >= 1L shl 20 -> (1L shl 20).toDouble() to "MB"
        else -> 1024.0 to "KB"
    }
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    val a = String.format(locale, "%.1f", done / div)
    val b = String.format(locale, "%.1f %s", total / div, unit)
    return stringResource(R.string.transfer_bytes_of, a, b)
}

private fun formatEta(seconds: Int): String {
    val hours = Measure(seconds / 3600, MeasureUnit.HOUR)
    val minutes = Measure(seconds % 3600 / 60, MeasureUnit.MINUTE)
    val rest = Measure(seconds % 60, MeasureUnit.SECOND)
    val parts = when {
        seconds < 60 -> arrayOf(rest)
        seconds < 3600 -> arrayOf(minutes, rest)
        else -> arrayOf(hours, minutes)
    }
    return MeasureFormat.getInstance(Locale.getDefault(), MeasureFormat.FormatWidth.SHORT).formatMeasures(*parts)
}

// ── Send to Mac ─────────────────────────────────────────────────────────────

/**
 * "Send to Mac" as a card like the Mac monitor: File, Photo and Clipboard as
 * one tonal connected button group, then Scan, the main action, apart from it
 * as a Cookie4Sided in the primary colour. The outer corners of the
 * group are large, the inner ones small; a pressed button rounds off fully.
 */
@Composable
fun SendToMacGroup(
    enabled: Boolean,
    onSendFile: () -> Unit,
    onSendPhoto: () -> Unit,
    onSendClipboard: () -> Unit,
    onScan: () -> Unit,
    modifier: Modifier = Modifier,
) {
    // A card like the Mac monitor: the same header and padding, the group inside.
    PageCard(modifier = modifier.fillMaxWidth().padding(top = 12.dp)) {
      Column(modifier = Modifier.padding(20.dp)) {
        Text(
            stringResource(R.string.home_send_title),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.padding(bottom = 16.dp)
        )
        val outer = 28.dp
        val inner = 8.dp
        val pressed = RoundedCornerShape(outer)
        val fileLabel = stringResource(R.string.quick_file)
        val photoLabel = stringResource(R.string.quick_photo)
        val clipboardLabel = stringResource(R.string.quick_clipboard)
        val scanLabel = stringResource(R.string.home_send_scan)
        Row(
            modifier = Modifier.fillMaxWidth().height(88.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            // Stock Expressive button group: the pressed button widens and its
            // neighbours give way, on top of each button's own shape morph.
            // Scan stays outside it: a fixed cookie cannot give way, so inside
            // the group Clipboard, its neighbour, had nowhere to grow.
            ButtonGroup(
                overflowIndicator = { ButtonGroupDefaults.OverflowIndicator(it) },
                modifier = Modifier.weight(1f).fillMaxHeight(),
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                groupButton(
                    Icons.AutoMirrored.Rounded.InsertDriveFile,
                    label = fileLabel,
                    onClick = onSendFile,
                    enabled = enabled,
                    shapes = ButtonShapes(RoundedCornerShape(outer, inner, inner, outer), pressed)
                )
                groupButton(Icons.Rounded.Photo, photoLabel, onSendPhoto, enabled, ButtonShapes(RoundedCornerShape(inner), pressed))
                groupButton(
                    Icons.Rounded.ContentPaste,
                    clipboardLabel,
                    onSendClipboard,
                    enabled,
                    ButtonShapes(RoundedCornerShape(inner, outer, outer, inner), pressed)
                )
            }
            Spacer(Modifier.width(8.dp))
            ScanShapeButton(label = scanLabel, onClick = onScan, enabled = enabled)
        }
      }
    }
}

/**
 * Scan as a shape, not a button box: Cookie4Sided turned 20 degrees (a lobe
 * towards the top left, as the Files FAB looks while pressed) in the primary colour, bursting into the
 * Cookie9Sided star with a slight further turn while pressed, back on release.
 */
@Composable
private fun ScanShapeButton(label: String, onClick: () -> Unit, enabled: Boolean, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val motion = MaterialTheme.motionScheme
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val morph = rememberMorph(MaterialShapes.Cookie4Sided, MaterialShapes.Cookie9Sided)
    val progress = remember { Animatable(0f) }
    val press = motion.fastSpatialSpec<Float>()
    val release = motion.defaultSpatialSpec<Float>()
    LaunchedEffect(pressed) { progress.animateTo(if (pressed) 1f else 0f, if (pressed) press else release) }
    val container = if (enabled) colors.primary else colors.onSurface.copy(alpha = 0.12f)
    val content = if (enabled) colors.onPrimary else colors.onSurface.copy(alpha = 0.38f)
    Box(
        modifier = modifier
            .size(88.dp)
            .morphClip(morph, { progress.value }, { 20f + progress.value * 20f })
            .background(container)
            .clickable(
                interactionSource = interaction,
                indication = ripple(),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick
            ),
        contentAlignment = Alignment.Center
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Rounded.DocumentScanner, contentDescription = null, tint = content)
            Spacer(Modifier.height(6.dp))
            Text(label, style = MaterialTheme.typography.labelLarge, color = content, maxLines = 1)
        }
    }
}

/** One tonal button of the Send to Mac group; it widens while pressed and squeezes its neighbours. */
private fun ButtonGroupScope.groupButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    enabled: Boolean,
    shapes: ButtonShapes,
) {
    customItem(
        buttonGroupContent = {
            val interaction = remember { MutableInteractionSource() }
            FilledTonalButton(
                onClick = onClick,
                modifier = Modifier.weight(1f).fillMaxHeight().animateWidth(interaction),
                enabled = enabled,
                shapes = shapes,
                interactionSource = interaction,
                contentPadding = PaddingValues(horizontal = 4.dp)
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(icon, contentDescription = null)
                    Spacer(Modifier.height(8.dp))
                    Text(label, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        },
        menuContent = { menu ->
            DropdownMenuItem(
                text = { Text(label) },
                leadingIcon = { Icon(icon, contentDescription = null) },
                enabled = enabled,
                onClick = { menu.dismiss(); onClick() }
            )
        }
    )
}

// ── Mac monitor ─────────────────────────────────────────────────────────────

/** Processor, memory and disk of the connected Mac as three thick bars in the scheme's three accent colours. */
@Composable
fun MacMonitorCard(info: MacInfo, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val ram = frac(info.usedRamBytes, info.totalRamBytes)
    val disk = frac(info.totalStorageBytes - info.freeStorageBytes, info.totalStorageBytes)
    PageCard(modifier = modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(stringResource(R.string.home_monitor_title), style = MaterialTheme.typography.headlineSmall)
            MonitorBar(stringResource(R.string.home_monitor_cpu_long), info.cpuLoadPercent / 100f, colors.primary)
            MonitorBar(stringResource(R.string.home_monitor_ram_long), ram, colors.secondary)
            MonitorBar(stringResource(R.string.home_monitor_disk), disk, colors.tertiary)
        }
    }
}

@Composable
private fun MonitorBar(label: String, fraction: Float, color: Color) {
    val shown by animateFloatAsState(fraction.coerceIn(0f, 1f), dataSpec, label = "monitor:$label")
    val percent = (fraction.coerceIn(0f, 1f) * 100).roundToInt()
    Column(modifier = Modifier.clearAndSetSemantics { contentDescription = "$label ${percentText(percent)}" }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            Text(percentText(percent), style = MaterialTheme.typography.labelLargeEmphasized.tabular(), color = color)
        }
        Spacer(Modifier.height(8.dp))
        LinearProgressIndicator(
            progress = { shown },
            modifier = Modifier.fillMaxWidth().height(14.dp),
            color = color,
            trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
            strokeCap = StrokeCap.Round,
            gapSize = 4.dp,
            drawStopIndicator = {}
        )
    }
}

private fun frac(used: Long, total: Long): Float = if (total > 0) used.toFloat() / total else 0f

/** Shown/hidden on the standard spring with a fade, for cards that come and go on Home. */
@Composable
fun HomeCardVisibility(visible: Boolean, content: @Composable () -> Unit) {
    AnimatedVisibility(
        visible = visible,
        enter = expandVertically(MotionScheme.standard().defaultSpatialSpec()) + fadeIn(MaterialTheme.motionScheme.defaultEffectsSpec()),
        exit = shrinkVertically(MotionScheme.standard().defaultSpatialSpec()) + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec())
    ) {
        Column {
            Spacer(Modifier.height(12.dp))
            content()
        }
    }
}
