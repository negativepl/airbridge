package com.airbridge.ui

import androidx.compose.ui.unit.em
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.airbridge.R
import com.airbridge.service.ActivityItem
import com.airbridge.stats.Stats
import com.airbridge.stats.formatBytes

private const val FEED_LIMIT = 8

/**
 * One "Activity" card: sent and received totals on top (size as the number,
 * file count as the caption), then the recent transfers underneath. Clipboard
 * syncs fire on every copy and would bury the list, so they are not shown.
 */
@Composable
/**
 * [activeDownloads] are Mac files still arriving (name to 0..1): they head
 * the feed with a progress ring, since the download keeps going when the
 * user leaves the Files tab.
 */
fun ActivityCard(stats: Stats, items: List<ActivityItem>, activeDownloads: Map<String, Float> = emptyMap(), modifier: Modifier = Modifier) {
    val c = stats.total
    val transfers = remember(items) {
        items.filter { it.type == "file_sent" || it.type == "file_received" }.take(FEED_LIMIT)
    }
    Column(modifier = modifier.fillMaxWidth().padding(top = 12.dp)) {
        PageCard(modifier = Modifier.fillMaxWidth()) {
            // Same header as the other Home cards (Send to Mac, Mac monitor).
            Text(
                stringResource(R.string.home_section_activity),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp)
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                StatColumn(
                    icon = Icons.Rounded.ArrowUpward,
                    value = formatBytes(c.bytesSent),
                    label = stringResource(R.string.stats_sent_row),
                    caption = pluralStringResource(R.plurals.activity_file_count, c.filesSent, c.filesSent),
                    modifier = Modifier.weight(1f)
                )
                StatColumn(
                    icon = Icons.Rounded.ArrowDownward,
                    value = formatBytes(c.bytesReceived),
                    label = stringResource(R.string.stats_received_row),
                    caption = pluralStringResource(R.plurals.activity_file_count, c.filesReceived, c.filesReceived),
                    modifier = Modifier.weight(1f)
                )
            }
            CardDivider(modifier = Modifier.padding(horizontal = 20.dp))
            // One line under the totals; the rows below go without, as in About.
            activeDownloads.entries.forEach { (name, progress) ->
                ActiveDownloadRow(name = name, progress = progress)
            }
            if (transfers.isEmpty() && activeDownloads.isEmpty()) {
                Text(
                    stringResource(R.string.no_activity),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 16.dp)
                )
            } else {
                transfers.forEach { item -> TransferRow(item) }
            }
        }
    }
}

@Composable
private fun StatColumn(icon: ImageVector, value: String, label: String, caption: String, modifier: Modifier = Modifier) {
    Column(modifier = modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text(
                withSmallUnit(value),
                style = MaterialTheme.typography.headlineSmallEmphasized,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        Spacer(Modifier.height(4.dp))
        Column(modifier = Modifier.padding(start = 22.dp)) {
            Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(caption, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** A Mac file still downloading: the progress ring sits where the finished row's tile will be. */
@Composable
private fun ActiveDownloadRow(name: String, progress: Float) {
    ListItem(
        // ListItem's own 16 dp inset plus 4 dp: rows line up with the card's 20 dp content edge.
        modifier = Modifier.padding(horizontal = 4.dp),
        content = { Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Text(stringResource(R.string.activity_downloading, (progress.coerceIn(0f, 1f) * 100).toInt()))
        },
        leadingContent = {
            Box(modifier = Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                Icon(
                    Icons.Rounded.Download,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(18.dp)
                )
                CircularProgressIndicator(
                    progress = { progress.coerceIn(0f, 1f) },
                    modifier = Modifier.size(40.dp)
                )
            }
        },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent)
    )
}

@Composable
private fun TransferRow(item: ActivityItem) {
    val sent = item.type == "file_sent"
    ListItem(
        // ListItem's own 16 dp inset plus 4 dp: rows line up with the card's 20 dp content edge.
        modifier = Modifier.padding(horizontal = 4.dp),
        content = {
            Text(item.description.ifBlank { item.type }, maxLines = 1, overflow = TextOverflow.Ellipsis)
        },
        supportingContent = {
            Text(stringResource(if (sent) R.string.activity_sent else R.string.activity_received))
        },
        leadingContent = {
            // One tonal family across Home; the arrow alone tells the direction.
            val container = MaterialTheme.colorScheme.secondaryContainer
            val onContainer = MaterialTheme.colorScheme.onSecondaryContainer
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(container),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    if (sent) Icons.Rounded.Upload else Icons.Rounded.Download,
                    contentDescription = null,
                    tint = onContainer,
                    modifier = Modifier.size(22.dp)
                )
            }
        },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent)
    )
}

/**
 * "671,7 KB" with the unit at 60 % of the number's size, as Google One sets
 * its figures ("0%", "6 GB"): the number reads first, the unit follows quietly.
 */
private fun withSmallUnit(value: String): AnnotatedString {
    val split = value.lastIndexOf(' ')
    if (split < 0) return AnnotatedString(value)
    return buildAnnotatedString {
        append(value.substring(0, split + 1))
        withStyle(SpanStyle(fontSize = 0.6.em)) { append(value.substring(split + 1)) }
    }
}
