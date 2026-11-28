package com.airbridge.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.text.format.DateFormat
import android.text.format.DateUtils
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.airbridge.R
import com.airbridge.clipboard.ClipboardEntry
import com.airbridge.clipboard.ClipboardHistory
import com.airbridge.clipboard.ClipboardSource
import com.airbridge.protocol.ContentType
import com.airbridge.service.AirbridgeService
import kotlinx.coroutines.delay

/**
 * The texts sent to and received from the Mac in this session, newest first.
 * Tapping an entry copies it to the phone's clipboard; the trailing button
 * sends it to the Mac again, which moves it to the top.
 */
@Composable
fun ClipboardScreen(onBack: () -> Unit) {
    TopBarScreen(
        title = stringResource(R.string.home_section_clipboard),
        navigationIcon = { BackButton(onBack) }
    ) { topInset ->
        ClipboardContent(topInset = topInset)
    }
}

@Composable
private fun ClipboardContent(topInset: Dp) {
    val context = LocalContext.current
    val entries by ClipboardHistory.entries.collectAsState()
    val isConnected by AirbridgeService.isConnected.collectAsState()
    val now = rememberNow()
    val copiedMessage = stringResource(R.string.clipboard_copied)
    val navInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()

    val listState = rememberLazyListState()
    ScrollLimitHaptics(listState)
    LazyColumn(
        state = listState,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = topInset + 16.dp, bottom = navInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)
    ) {
        if (entries.isEmpty()) {
            item(key = "empty") {
                PageCard(modifier = Modifier.fillMaxWidth()) {
                    Text(
                        stringResource(R.string.clipboard_history_empty),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 32.dp)
                    )
                }
            }
        }
        itemsIndexed(entries, key = { _, entry -> entry.text }) { index, entry ->
            ClipboardRow(
                entry = entry,
                now = now,
                index = index,
                count = entries.size,
                sendEnabled = isConnected,
                onCopy = { copyToPhoneClipboard(context, entry.text, copiedMessage) },
                onSend = { AirbridgeService.sendClipboardToMac(ContentType.PLAIN_TEXT, entry.text) },
                modifier = Modifier.animateItem()
            )
        }
        item(key = "hint") {
            Text(
                stringResource(R.string.clipboard_history_hint),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp)
            )
        }
        if (entries.isNotEmpty()) {
            item(key = "clear") {
                Box(Modifier.fillMaxWidth().padding(top = 16.dp), contentAlignment = Alignment.Center) {
                    OutlinedButton(onClick = { ClipboardHistory.clear() }) {
                        Text(stringResource(R.string.clipboard_clear_history))
                    }
                }
            }
        }
    }
}

@Composable
private fun ClipboardRow(
    entry: ClipboardEntry,
    now: Long,
    index: Int,
    count: Int,
    sendEnabled: Boolean,
    onCopy: () -> Unit,
    onSend: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    ListItem(
        onClick = onCopy,
        leadingContent = { ClipboardSourceIcon(entry.source) },
        supportingContent = {
            Text(
                clipboardCaption(entry, now),
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant
            )
        },
        trailingContent = {
            IconButton(onClick = onSend, enabled = sendEnabled, shapes = IconButtonDefaults.shapes()) {
                Icon(Icons.AutoMirrored.Rounded.Send, contentDescription = stringResource(R.string.clipboard_send_to_mac))
            }
        },
        shapes = ListItemDefaults.segmentedShapes(index, count),
        // White rows on the grey page, as the other grouped lists.
        colors = ListItemDefaults.colors(containerColor = colors.cardContainer),
        modifier = modifier
    ) {
        Text(entry.text, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/** The source in a 40 dp tonal circle: a laptop for the Mac, a phone for this phone. */
@Composable
internal fun ClipboardSourceIcon(source: ClipboardSource) {
    val colors = MaterialTheme.colorScheme
    Box(
        modifier = Modifier.size(40.dp).background(colors.secondaryContainer, CircleShape),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            if (source == ClipboardSource.MAC) Icons.Rounded.LaptopMac else Icons.Rounded.Smartphone,
            contentDescription = null,
            tint = colors.onSecondaryContainer
        )
    }
}

/** "From Mac, 12:41" or "Sent to Mac, 2 min ago": the source, then when. */
@Composable
internal fun clipboardCaption(entry: ClipboardEntry, now: Long): String {
    val context = LocalContext.current
    val diff = (now - entry.timestamp).coerceAtLeast(0)
    val minutes = (diff / DateUtils.MINUTE_IN_MILLIS).toInt()
    val time = when {
        minutes < 1 -> stringResource(R.string.time_ago_now)
        minutes < 60 -> stringResource(R.string.clipboard_minutes_ago, minutes)
        DateUtils.isToday(entry.timestamp) -> DateFormat.getTimeFormat(context).format(entry.timestamp)
        else -> DateUtils.formatDateTime(
            context, entry.timestamp,
            DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_MONTH or DateUtils.FORMAT_SHOW_TIME
        )
    }
    return stringResource(
        if (entry.source == ClipboardSource.MAC) R.string.clipboard_from_mac else R.string.clipboard_sent_to_mac,
        time
    )
}

/** The current time, refreshed every 30 s so relative captions stay current. */
@Composable
internal fun rememberNow(): Long {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000)
            now = System.currentTimeMillis()
        }
    }
    return now
}

/**
 * Puts [text] on the phone's clipboard (the app is in the foreground here).
 * Android 13 and later confirm the copy with their own clipboard preview, so
 * the toast is only shown on older versions.
 */
private fun copyToPhoneClipboard(context: Context, text: String, copiedMessage: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("AirBridge", text))
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
        Toast.makeText(context, copiedMessage, Toast.LENGTH_SHORT).show()
    }
}
