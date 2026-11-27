package com.airbridge.ui.home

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
import androidx.compose.material.icons.rounded.Bolt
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
import com.airbridge.BuildConfig
import com.airbridge.R
import com.airbridge.ui.isVersionMismatch
import com.airbridge.protocol.MacInfo
import com.airbridge.ui.PageCard
import com.airbridge.ui.cardContainer
import com.airbridge.ui.components.morphClip
import com.airbridge.ui.components.rememberMorph
import com.airbridge.ui.theme.tabular
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Locale
import kotlin.math.roundToInt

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
                state == MacLinkState.Connected && info != null && info.batteryPercent >= 0 -> {
                    Spacer(Modifier.height(20.dp))
                    BatteryPill(info)
                }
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
 * The wallpaper in the link shape with a status dot on its edge. Connecting:
 * the circle with a loading indicator over it. Connected: it morphs into
 * Cookie9Sided on the expressive spring (one elastic squeeze); lost: back to
 * the circle on the standard spring, no bounce.
 */
@Composable
private fun MacPicture(wallpaperBase64: String?, state: MacLinkState) {
    val morph = rememberMorph(MaterialShapes.Circle, MaterialShapes.Cookie9Sided)
    val connected = state == MacLinkState.Connected
    val progress = remember { Animatable(if (connected) 1f else 0f) }
    val expressive = MaterialTheme.motionScheme.fastSpatialSpec<Float>()
    LaunchedEffect(connected) {
        if (connected) progress.animateTo(1f, expressive)
        else progress.animateTo(0f, MotionScheme.standard().defaultSpatialSpec())
    }
    val wallpaper by produceState<ImageBitmap?>(null, wallpaperBase64) {
        value = wallpaperBase64?.let { decodeWallpaper(it) }
    }
    val colors = MaterialTheme.colorScheme
    val dotColor by animateColorAsState(
        when (state) {
            MacLinkState.Connected -> colors.primary
            MacLinkState.Connecting -> colors.tertiary
            MacLinkState.Offline -> colors.outline
            MacLinkState.Issue -> colors.error
        },
        MaterialTheme.motionScheme.defaultEffectsSpec(),
        label = "macDot"
    )
    Box(modifier = Modifier.size(76.dp)) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .morphClip(morph, { progress.value })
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
            if (state == MacLinkState.Connecting) {
                LoadingIndicator(modifier = Modifier.size(40.dp))
            }
        }
        Box(
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .offset(x = 2.dp, y = 2.dp)
                .size(20.dp)
                .clip(CircleShape)
                .border(3.dp, colors.cardContainer, CircleShape)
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
 * The battery as a thick pill: the track is the full charge, the fill the
 * current one, with the bolt, the percentage and what powers the Mac on it.
 * Low battery while not charging turns the fill to the error container.
 */
@Composable
private fun BatteryPill(info: MacInfo) {
    val colors = MaterialTheme.colorScheme
    val low = info.batteryPercent <= LOW_BATTERY_PERCENT && !info.batteryCharging
    val fill by animateColorAsState(if (low) colors.errorContainer else colors.primaryContainer, MaterialTheme.motionScheme.defaultEffectsSpec(), label = "batteryFill")
    val onFill = if (low) colors.onErrorContainer else colors.onPrimaryContainer
    val fraction by animateFloatAsState(info.batteryPercent.coerceIn(0, 100) / 100f, dataSpec, label = "battery")
    val label = stringResource(
        when {
            info.batteryCharging -> R.string.home_battery_label_charging
            info.onACPower -> R.string.home_battery_adapter
            else -> R.string.home_battery
        }
    )
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(64.dp)
            .clip(CircleShape)
            .background(colors.surfaceContainerHighest)
            .semantics(mergeDescendants = true) {}
    ) {
        Box(
            modifier = Modifier
                .fillMaxHeight()
                .fillMaxWidth(fraction)
                .clip(CircleShape)
                .background(fill)
        )
        Row(
            modifier = Modifier.fillMaxSize().padding(horizontal = 24.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (info.batteryCharging) {
                Icon(Icons.Rounded.Bolt, contentDescription = null, tint = onFill, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
            }
            Text(
                "${info.batteryPercent}%",
                style = MaterialTheme.typography.headlineSmall.tabular(),
                color = onFill
            )
            Spacer(Modifier.width(12.dp))
            Text(label, style = MaterialTheme.typography.bodyMedium, color = onFill, maxLines = 1, overflow = TextOverflow.Ellipsis)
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
                    "${(progress.coerceIn(0f, 1f) * 100).toInt()}%",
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
    val locale = Locale.getDefault()
    val a = String.format(locale, "%.1f", done / div)
    val b = String.format(locale, "%.1f %s", total / div, unit)
    return stringResource(R.string.transfer_bytes_of, a, b)
}

private fun formatEta(seconds: Int): String = when {
    seconds < 60 -> "$seconds s"
    seconds < 3600 -> "${seconds / 60} min ${seconds % 60} s"
    else -> "${seconds / 3600} h ${(seconds % 3600) / 60} min"
}

// ── Send to Mac ─────────────────────────────────────────────────────────────

/**
 * "Send to Mac" as one connected button group: File, the main action, in the
 * primary colour; Photo, Clipboard and Scan tonal. The outer corners of the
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
    Column(modifier = modifier.fillMaxWidth()) {
        Text(
            stringResource(R.string.home_send_title),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.padding(start = 4.dp, top = 24.dp, bottom = 12.dp)
        )
        val outer = 28.dp
        val inner = 8.dp
        val pressed = RoundedCornerShape(outer)
        Row(
            modifier = Modifier.fillMaxWidth().height(88.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            GroupButton(
                icon = Icons.AutoMirrored.Rounded.InsertDriveFile,
                label = stringResource(R.string.quick_file),
                onClick = onSendFile,
                enabled = enabled,
                primary = true,
                shapes = ButtonShapes(RoundedCornerShape(outer, inner, inner, outer), pressed)
            )
            GroupButton(Icons.Rounded.Photo, stringResource(R.string.quick_photo), onSendPhoto, enabled, shapes = ButtonShapes(RoundedCornerShape(inner), pressed))
            GroupButton(Icons.Rounded.ContentPaste, stringResource(R.string.quick_clipboard), onSendClipboard, enabled, shapes = ButtonShapes(RoundedCornerShape(inner), pressed))
            GroupButton(
                Icons.Rounded.DocumentScanner,
                stringResource(R.string.home_send_scan),
                onScan,
                enabled,
                shapes = ButtonShapes(RoundedCornerShape(inner, outer, outer, inner), pressed)
            )
        }
    }
}

@Composable
private fun RowScope.GroupButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    enabled: Boolean,
    shapes: ButtonShapes,
    primary: Boolean = false,
) {
    val content: @Composable RowScope.() -> Unit = {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, contentDescription = null)
            Spacer(Modifier.height(8.dp))
            Text(label, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    val modifier = Modifier.weight(1f).fillMaxHeight()
    val padding = PaddingValues(horizontal = 4.dp)
    if (primary) {
        Button(onClick = onClick, modifier = modifier, enabled = enabled, shapes = shapes, contentPadding = padding, content = content)
    } else {
        FilledTonalButton(onClick = onClick, modifier = modifier, enabled = enabled, shapes = shapes, contentPadding = padding, content = content)
    }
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
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.home_monitor_title), style = MaterialTheme.typography.headlineSmall, modifier = Modifier.weight(1f))
                Text(stringResource(R.string.home_monitor_live), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
            }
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
    Column(modifier = Modifier.clearAndSetSemantics { contentDescription = "$label $percent%" }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            Text("$percent%", style = MaterialTheme.typography.labelLargeEmphasized.tabular(), color = color)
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
