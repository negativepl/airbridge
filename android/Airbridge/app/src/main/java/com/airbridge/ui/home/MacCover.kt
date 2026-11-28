package com.airbridge.ui.home

// SPIKE (wariant A „Okładka”): throwaway build to judge the Mac wallpaper as
// Home's cover and as the source of the app's colours. Not production code.

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.DocumentScanner
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.runtime.remember
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.airbridge.R
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.airbridge.device.WallpaperCache
import com.airbridge.protocol.MacInfo
import com.airbridge.security.PairedDeviceStore
import com.airbridge.service.AirbridgeService
import com.airbridge.ui.pageBackground
import com.airbridge.ui.cardContainer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * SPIKE: Home spacing on one 4 dp grid. Margin is the side margin of every
 * section (16 dp, as in About), Section the gap between
 * sections, Heading the gap under a heading, Row the gap between rows.
 */
object CoverSpacing {
    val Margin = 16.dp
    val Section = 24.dp
    val Heading = 12.dp
    val Row = 12.dp
    val Group = 4.dp
    val Card = 16.dp
}

/** The paired Mac's wallpaper at full size, provided by AirbridgeTheme. */
val LocalMacWallpaper = staticCompositionLocalOf<ImageBitmap?> { null }

/** The live wallpaper from the connected Mac, else the last cached one of the first paired Mac. */
@Composable
fun rememberMacWallpaper(): ImageBitmap? {
    val context = LocalContext.current
    val live by AirbridgeService.macWallpaper.collectAsState()
    // The cached wallpaper is decoded on the first frame (a small JPEG), so
    // nothing pops in; a live one replaces it only once decoded, never
    // passing through "no picture" on the way.
    var bitmap by androidx.compose.runtime.remember {
        androidx.compose.runtime.mutableStateOf(
            runCatching {
                PairedDeviceStore(context).getAll().firstOrNull()?.deviceName
                    ?.let { name -> WallpaperCache.load(context, name)?.asImageBitmap() }
            }.getOrNull()
        )
    }
    androidx.compose.runtime.LaunchedEffect(live) {
        val b64 = live ?: return@LaunchedEffect
        val decoded = withContext(Dispatchers.Default) {
            runCatching {
                val bytes = Base64.decode(b64, Base64.NO_WRAP)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
            }.getOrNull()
        }
        if (decoded != null) bitmap = decoded
    }
    return bitmap
}

/**
 * Home's cover: the wallpaper edge to edge under the status bar, fading into
 * the page colour (which is itself derived from the wallpaper), the Mac's
 * name and battery on its lower part.
 */
/** SPIKE: the Mac's wallpaper as a rounded picture under the header, the cards' corners and rim. */
@Composable
fun MacCover(modifier: Modifier = Modifier, height: Dp = 200.dp) {
    val wallpaper = LocalMacWallpaper.current ?: return
    val shape = RoundedCornerShape(com.airbridge.ui.CardCorner)
    Image(
        bitmap = wallpaper,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        alignment = BiasAlignment(0.48f, 0f),
        modifier = modifier
            .fillMaxWidth()
            .height(height)
            .clip(shape)
            .border(com.airbridge.ui.CardRim, shape)
    )
}

/**
 * SPIKE: the paired Mac as the first card, the same in every state: its name,
 * then the battery (connected) or the link state; offline or with a pairing
 * problem the action follows inside the card. Tapping it while connected asks
 * whether to disconnect.
 */
@Composable
fun CoverMacCard(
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
    var confirm by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(state) { if (state != MacLinkState.Connected) confirm = false }
    val colors = MaterialTheme.colorScheme
    CoverCard(
        modifier = modifier.clickable(enabled = state == MacLinkState.Connected) { confirm = true }
    ) {
      androidx.compose.foundation.layout.Row(verticalAlignment = Alignment.CenterVertically) {
        // The Mac's wallpaper in the link shape (Cookie9Sided while connected,
        // a circle otherwise) with the green connection dot on its edge.
        MacPicture(wallpaperBase64 = wallpaperBase64, state = state, size = 64.dp, bitmap = LocalMacWallpaper.current)
        androidx.compose.foundation.layout.Spacer(Modifier.width(16.dp))
        Column(modifier = Modifier.weight(1f)) {
        Text(
            name,
            style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        if (state == MacLinkState.Connected && info != null && info.batteryPercent >= 0) {
            BatteryLine(info)
        } else {
            Text(
                when (state) {
                    MacLinkState.Connecting -> stringResource(R.string.connecting)
                    MacLinkState.Offline -> stringResource(R.string.not_connected)
                    MacLinkState.Issue -> issueMessage ?: stringResource(R.string.not_connected)
                    MacLinkState.Connected -> info?.model ?: ""
                },
                style = MaterialTheme.typography.bodyMedium,
                color = if (state == MacLinkState.Issue) colors.error else colors.onSurfaceVariant,
                modifier = Modifier.padding(top = 6.dp)
            )
        }
        }
      }
        if (state == MacLinkState.Offline || state == MacLinkState.Issue) {
            androidx.compose.material3.Button(
                onClick = if (state == MacLinkState.Issue) onRepair else onReconnect,
                modifier = Modifier.fillMaxWidth().padding(top = CoverSpacing.Row)
            ) {
                Text(stringResource(if (state == MacLinkState.Issue) R.string.repair_action_scan else R.string.reconnect))
            }
        }
    }
    if (confirm) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(stringResource(R.string.disconnect)) },
            text = { Text(stringResource(R.string.home_disconnect_confirm, name)) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { confirm = false; onDisconnect() }) { Text(stringResource(R.string.disconnect)) }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.send_confirm_cancel)) }
            }
        )
    }
}

// ── SPIKE (wariant A): Home sections exactly as in the HTML mockup ─────────

/**
 * SPIKE: a section card: one tonal step above the page, 24 dp corners, 16 dp
 * in from the sides and 12 dp from top and bottom, and the same light-catching rim as the glass button, fainter.
 */
@Composable
fun CoverCard(modifier: Modifier = Modifier, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(com.airbridge.ui.CardCorner)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(MaterialTheme.colorScheme.cardContainer)
            .border(com.airbridge.ui.CardRim, shape)
            .padding(horizontal = CoverSpacing.Card, vertical = CoverSpacing.Row),
        content = content
    )
}

/** Small muted section heading (15 sp, onSurfaceVariant), as in the mockup. */
@Composable
fun CoverHeading(text: String) {
    androidx.compose.material3.Text(
        text,
        style = MaterialTheme.typography.titleMedium.copy(fontSize = 17.sp, lineHeight = 24.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
        color = MaterialTheme.colorScheme.onSurface,
        modifier = Modifier.padding(bottom = CoverSpacing.Heading)
    )
}

/** Four equal icon segments, 4 dp apart, 64 dp tall: Scan in primary (the main action), the rest tonal; outer corners 28 dp, inner 8 dp. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun CoverSendGroup(
    enabled: Boolean,
    onSendFile: () -> Unit,
    onSendPhoto: () -> Unit,
    onSendClipboard: () -> Unit,
    onScan: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val outer = 24.dp
    val inner = 8.dp
    val pressed = RoundedCornerShape(outer)
    CoverCard(modifier = modifier) {
        CoverHeading(stringResource(R.string.home_send_title))
        // The stock Expressive button group, as Appearance in Settings: the
        // pressed button widens and its neighbours give way.
        val items = listOf(
            Triple(Icons.AutoMirrored.Rounded.InsertDriveFile, stringResource(R.string.quick_file), onSendFile),
            Triple(Icons.Rounded.Photo, stringResource(R.string.quick_photo), onSendPhoto),
            Triple(Icons.Rounded.ContentPaste, stringResource(R.string.quick_clipboard), onSendClipboard),
            Triple(Icons.Rounded.DocumentScanner, stringResource(R.string.home_send_scan), onScan),
        )
        androidx.compose.material3.ButtonGroup(
            overflowIndicator = { androidx.compose.material3.ButtonGroupDefaults.OverflowIndicator(it) },
            modifier = Modifier.fillMaxWidth().height(64.dp),
            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(androidx.compose.material3.ButtonGroupDefaults.ConnectedSpaceBetween)
        ) {
            items.forEachIndexed { index, (icon, label, onClick) ->
                val shape = when (index) {
                    0 -> RoundedCornerShape(outer, inner, inner, outer)
                    items.lastIndex -> RoundedCornerShape(inner, outer, outer, inner)
                    else -> RoundedCornerShape(inner)
                }
                customItem(
                    buttonGroupContent = {
                        val interaction = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
                        val seg = Modifier.weight(1f).fillMaxHeight().animateWidth(interaction)
                        val shapes = androidx.compose.material3.ButtonShapes(shape, pressed)
                        if (index == items.lastIndex) {
                            // Scan, the main action, in the primary colour.
                            androidx.compose.material3.Button(
                                onClick = onClick, enabled = enabled, modifier = seg, shapes = shapes,
                                interactionSource = interaction, contentPadding = PaddingValues(0.dp)
                            ) { SegContent(icon, label) }
                        } else {
                            androidx.compose.material3.FilledTonalButton(
                                onClick = onClick, enabled = enabled, modifier = seg, shapes = shapes,
                                interactionSource = interaction, contentPadding = PaddingValues(0.dp)
                            ) { SegContent(icon, label) }
                        }
                    },
                    menuContent = { menu ->
                        androidx.compose.material3.DropdownMenuItem(
                            text = { Text(label) },
                            leadingIcon = { androidx.compose.material3.Icon(icon, contentDescription = null) },
                            enabled = enabled,
                            onClick = { menu.dismiss(); onClick() }
                        )
                    }
                )
            }
        }
    }
}

/** One segment: the icon alone; the label is only its accessibility name. */
@Composable
private fun SegContent(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String) {
    androidx.compose.material3.Icon(icon, contentDescription = label)
}

/** Processor, memory, disk: label left, value right, a thin 6 dp bar in onSurface under each. */
@Composable
fun CoverMonitor(info: MacInfo?, modifier: Modifier = Modifier) {
    fun frac(used: Long, total: Long) = if (total > 0) used.toFloat() / total else 0f
    CoverCard(modifier = modifier) {
        CoverHeading(stringResource(R.string.home_monitor_title))
        Column(verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(CoverSpacing.Row)) {
        CoverBar(stringResource(R.string.home_monitor_cpu_long), info?.let { it.cpuLoadPercent / 100f })
        CoverBar(stringResource(R.string.home_monitor_ram_long), info?.let { frac(it.usedRamBytes, it.totalRamBytes) })
        CoverBar(stringResource(R.string.home_monitor_disk), info?.let { frac(it.totalStorageBytes - it.freeStorageBytes, it.totalStorageBytes) })
        }
    }
}

@Composable
private fun CoverBar(label: String, fraction: Float?) {
    val f = (fraction ?: 0f).coerceIn(0f, 1f)
    val shown by androidx.compose.animation.core.animateFloatAsState(f, label = "coverBar:$label")
    val colors = MaterialTheme.colorScheme
    Column {
        androidx.compose.foundation.layout.Row {
            Text(label, style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp), modifier = Modifier.weight(1f))
            Text(if (fraction == null) "–" else "${(f * 100).toInt()}%", style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp, fontFeatureSettings = "tnum"), color = colors.onSurfaceVariant)
        }
        androidx.compose.foundation.layout.Spacer(Modifier.height(8.dp))
        // The stock Material 3 progress bar: rounded ends, the gap before the
        // track and the stop dot at its end, 8 dp thick.
        androidx.compose.material3.LinearProgressIndicator(
            progress = { shown },
            modifier = Modifier.fillMaxWidth().height(8.dp)
        )
    }
}

/** Recent transfers as plain rows: a 44 dp tonal squircle with the arrow, name, direction, time on the right. */
@Composable
fun CoverActivity(items: List<com.airbridge.service.ActivityItem>, modifier: Modifier = Modifier) {
    val transfers = remember(items) { items.filter { it.type == "file_sent" || it.type == "file_received" }.take(5) }
    val colors = MaterialTheme.colorScheme
    CoverCard(modifier = modifier) {
      CoverHeading(stringResource(R.string.home_section_activity))
      Column(verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(CoverSpacing.Row)) {
        if (transfers.isEmpty()) {
            Text(stringResource(R.string.no_activity), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, modifier = Modifier)
        }
        transfers.forEach { item ->
            val sent = item.type == "file_sent"
            androidx.compose.foundation.layout.Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(colors.secondaryContainer),
                    contentAlignment = Alignment.Center
                ) {
                    androidx.compose.material3.Icon(
                        if (sent) Icons.Rounded.Upload else Icons.Rounded.Download,
                        contentDescription = null, tint = colors.onSecondaryContainer
                    )
                }
                androidx.compose.foundation.layout.Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    // When it happened, as an overline above the file name.
                    Text(
                        android.text.format.DateUtils.getRelativeTimeSpanString(item.timestamp, System.currentTimeMillis(), android.text.format.DateUtils.MINUTE_IN_MILLIS).toString(),
                        style = MaterialTheme.typography.labelSmall.copy(fontSize = 12.sp), color = colors.onSurfaceVariant,
                        modifier = Modifier.padding(bottom = 2.dp)
                    )
                    Text(item.description.ifBlank { item.type }, style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        stringResource(if (sent) R.string.activity_sent else R.string.activity_received),
                        style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp), color = colors.onSurfaceVariant,
                        modifier = Modifier.padding(top = 2.dp)
                    )
                }
            }
        }
      }
    }
}

/**
 * The clipboard history's entry on Home: the latest text sent to or received
 * from the Mac with its source and time; the whole card opens the history.
 */
@Composable
fun CoverClipboard(onOpen: () -> Unit, modifier: Modifier = Modifier) {
    val entries by com.airbridge.clipboard.ClipboardHistory.entries.collectAsState()
    val latest = entries.firstOrNull()
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(com.airbridge.ui.CardCorner)
    CoverCard(
        modifier = modifier
            .clip(shape)
            .clickable(onClickLabel = stringResource(R.string.clipboard_open_history), onClick = onOpen)
    ) {
        androidx.compose.foundation.layout.Row(verticalAlignment = Alignment.Top) {
            Box(Modifier.weight(1f)) { CoverHeading(stringResource(R.string.home_section_clipboard)) }
            androidx.compose.material3.Icon(
                Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                contentDescription = null,
                tint = colors.onSurfaceVariant
            )
        }
        if (latest == null) {
            Text(stringResource(R.string.clipboard_never), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        } else {
            androidx.compose.foundation.layout.Row(verticalAlignment = Alignment.CenterVertically) {
                com.airbridge.ui.ClipboardSourceIcon(latest.source)
                androidx.compose.foundation.layout.Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(latest.text, style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(
                        com.airbridge.ui.clipboardCaption(latest, com.airbridge.ui.rememberNow()),
                        style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp), color = colors.onSurfaceVariant,
                        modifier = Modifier.padding(top = 2.dp)
                    )
                }
            }
        }
    }
}
