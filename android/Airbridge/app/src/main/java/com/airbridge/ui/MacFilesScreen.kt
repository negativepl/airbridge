package com.airbridge.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.airbridge.R
import com.airbridge.protocol.FileEntry
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.animation.Crossfade
import androidx.compose.runtime.produceState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.airbridge.ui.files.MacFileActionsSheet
import com.airbridge.ui.files.MacFileViewer
import com.airbridge.ui.files.isImage
import com.airbridge.ui.files.shareCachedFile
import com.airbridge.util.formatFileSize

/**
 * Browser for the Mac's home directory. Renders as plain content inside the
 * shared [TabsScreen] Scaffold — it does NOT create its own Scaffold (that
 * would double the insets and collide with the global FAB). The upload action
 * lives on the host's contextual FAB. [bottomClearance] keeps the list above
 * that FAB and the dock.
 *
 * Interaction is deliberately minimal: tapping a folder opens it, tapping a file
 * downloads it (a small progress ring shows while it transfers; completion is
 * confirmed by the system "file received" notification). Downloads are
 * serialized one-at-a-time under the hood.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MacFilesScreen(
    viewModel: MainViewModel,
    bottomClearance: Dp = 0.dp,
    topInset: Dp = 0.dp,
    onUploadTo: (String) -> Unit = {},
) {
    val path by viewModel.macFilesPath.collectAsState()
    val entries by viewModel.macFilesEntries.collectAsState()
    val needsPermission by viewModel.macFilesNeedsPermission.collectAsState()
    val loading by viewModel.macFilesLoading.collectAsState()
    val loadedPath by viewModel.macFilesLoadedPath.collectAsState()
    val thumbs by viewModel.macFilesThumbnails.collectAsState()
    val isConnected by viewModel.isConnected.collectAsState()
    val preview by viewModel.macPreview.collectAsState()
    var sheetEntry by remember { mutableStateOf<FileEntry?>(null) }
    // Per-file download progress (filename -> 0..1). A row shows a small progress
    // ring while its name is present here (queued files sit at 0 until their turn).
    val downloadProgress by viewModel.macDownloadProgress.collectAsState()
    // Files whose last download attempt failed (Mac never confirmed the transfer,
    // or the stream broke) — the row shows an error badge; tapping it retries.
    val failedNames by viewModel.macDownloadFailedNames.collectAsState()

    // Load the root listing the first time the tab is shown and we are connected.
    // Guard on path and entries being empty so a reconnect while browsing a subfolder
    // does NOT reset navigation back to root.
    LaunchedEffect(isConnected) {
        if (isConnected && path.isEmpty() && entries.isEmpty()) {
            viewModel.openMacFolder("")
        }
    }

    // Briefly flag a file as "just downloaded" when it leaves the progress map having
    // succeeded — the row's progress ring then pops into a check for ~1.5s before
    // clearing (the lasting confirmation is the system "file received" notification).
    val downloadedNames by viewModel.macDownloadedNames.collectAsState()
    val scope = rememberCoroutineScope()
    val justDone = remember { mutableStateListOf<String>() }
    LaunchedEffect(Unit) {
        var prev = emptySet<String>()
        snapshotFlow { downloadProgress.keys.toSet() }.collect { current ->
            (prev - current).forEach { name ->
                if (name in downloadedNames && name !in justDone) {
                    justDone.add(name)
                    scope.launch { delay(1500); justDone.remove(name) }
                }
            }
            prev = current
        }
    }

    // Cache each folder's last-known listing. Every navigation clears entries and refetches
    // from the Mac, so without this, going back (or re-entering a folder) would slide into an
    // empty pane that then reloads. With the cache we show real content immediately and the
    // background refresh updates it in place — making the back slide a true push.
    val folderCache = remember { mutableStateMapOf<String, List<FileEntry>>() }
    LaunchedEffect(path, entries) {
        if (entries.isNotEmpty()) folderCache[path] = entries
    }
    val effectiveEntries = if (entries.isNotEmpty()) entries else folderCache[path] ?: emptyList()

    // The pane starts right under the bar, so scrolled rows are clipped by
    // the bar's edge; the list's own content padding opens the 16 dp gap.
    Column(modifier = Modifier.fillMaxSize().padding(top = topInset)) {
        // Directional folder navigation: entering a folder pushes the new listing in
        // from the right, going up slides it back from the left (by path depth).
        //
        // Keyed by PATH ONLY — deliberately not by (path, entries). The slide starts
        // the instant a folder is tapped (optimistic navigation), and the listing
        // usually arrives from the Mac while the slide spring is still running; if the
        // entries were part of the key, that mid-flight refresh would retarget the
        // AnimatedContent and cut the slide short (the "animation sometimes doesn't
        // play" bug). With the path as the key, content fills in by plain
        // recomposition of the pane and the slide always completes. The exiting pane
        // reads its listing from the cache so it keeps its content while sliding out.
        val folderSpatial = MaterialTheme.motionScheme.defaultSpatialSpec<IntOffset>()
        val folderEffects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
        AnimatedContent(
            targetState = path,
            modifier = Modifier.fillMaxSize(),
            transitionSpec = {
                val dir = if (folderDepth(targetState) >= folderDepth(initialState))
                    SlideDirection.Left else SlideDirection.Right
                (slideIntoContainer(dir, folderSpatial) + fadeIn(folderEffects)) togetherWith
                    (slideOutOfContainer(dir, folderSpatial) + fadeOut(folderEffects))
            },
            label = "folderNav"
        ) { panePath ->
        // Live state for the current pane; the exiting pane falls back to the cache
        // (its live flows already describe the NEW folder).
        val isCurrentPane = panePath == path
        // A folder never opened before has nothing to show during its slide.
        // Its listing usually lands mid-slide, and composing every row then
        // costs frames exactly while the header and pane move; so a fresh
        // folder fills in once its pane has settled. Cached folders slide in
        // with their content as before.
        val wasCached = remember(panePath) { folderCache[panePath] != null }
        val sliding = transition.isRunning
        val deferList = isCurrentPane && !wasCached && sliding
        val paneEntries = when {
            deferList -> emptyList()
            isCurrentPane -> effectiveEntries
            else -> folderCache[panePath] ?: emptyList()
        }
        val paneNeedsPermission = isCurrentPane && needsPermission
        // Until the Mac has answered for this very folder it is loading, never
        // "empty": a fresh folder's pane shows the loader, not the empty state.
        val paneLoading = isCurrentPane && (deferList || loading || loadedPath != panePath)
        when {
            !isConnected -> {
                // Not connected — show a neutral empty state.
                Box(
                    modifier = Modifier.fillMaxSize(),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = stringResource(R.string.not_connected),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }

            paneNeedsPermission -> {
                Box(
                    modifier = Modifier.fillMaxSize(),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = stringResource(R.string.mac_files_permission_needed),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }

            paneEntries.isEmpty() && paneLoading -> {
                // Listing still arriving. Reveal a spinner only if it is genuinely slow —
                // on a fast load the content lands during the slide and we never flash one.
                var showSpinner by remember { mutableStateOf(false) }
                LaunchedEffect(Unit) { delay(200); showSpinner = true }
                Box(
                    modifier = Modifier.fillMaxSize(),
                    contentAlignment = Alignment.Center
                ) {
                    if (showSpinner) CircularProgressIndicator()
                }
            }

            paneEntries.isEmpty() -> {
                // Folder genuinely has no files or subfolders — say so explicitly,
                // otherwise a blank screen reads like a failure.
                Box(
                    modifier = Modifier.fillMaxSize(),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = stringResource(R.string.mac_files_empty_folder),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }

            else -> {
                val listState = rememberLazyListState()
                ScrollLimitHaptics(listState)
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    // Rows carry 2 dp of their own vertical padding; take it off the
                    // clearance so the last row ends at the same height as the other tabs.
                    // 14 dp plus the row's own 2 dp = the 16 dp opening the other tabs use.
                    contentPadding = PaddingValues(top = 14.dp, bottom = (bottomClearance - 2.dp).coerceAtLeast(0.dp))
                ) {
                    itemsIndexed(paneEntries, key = { _, it -> it.relativePath }) { index, entry ->
                        val thumb = thumbs[entry.relativePath]
                        val downloading = !entry.isDirectory && entry.name in downloadProgress
                        val failed = !entry.isDirectory && entry.name in failedNames
                        // Grouped-list shape: the first/last rows round their outer edges
                        // strongly, rows between are gently rounded. With a small gap the list
                        // reads as one rounded group (M3 Expressive style).
                        val isFirst = index == 0
                        val isLast = index == paneEntries.lastIndex
                        // Corner sizes come from the theme's shape tokens: the group's outer
                        // corners match the page cards (medium); rows between share the extraSmall corner.
                        val outer = MaterialTheme.shapes.medium.topStart
                        val inner = MaterialTheme.shapes.extraSmall.topStart
                        val shape = RoundedCornerShape(
                            topStart = if (isFirst) outer else inner,
                            topEnd = if (isFirst) outer else inner,
                            bottomEnd = if (isLast) outer else inner,
                            bottomStart = if (isLast) outer else inner
                        )

                        // Request a thumbnail for media files on appearance — but only if we
                        // don't already have it cached (thumbnails persist across navigation),
                        // so returning to a folder doesn't re-fetch. Folder stats are
                        // intentionally NOT requested in v1 (not displayed, and the recursive
                        // size walk per folder froze the Mac on large trees).
                        LaunchedEffect(entry.relativePath) {
                            if (thumb == null && !entry.isDirectory &&
                                (entry.mimeType.startsWith("image/") || entry.mimeType.startsWith("video/"))
                            ) {
                                viewModel.requestMacThumb(entry.relativePath)
                            }
                        }

                        ListItem(
                            supportingContent = if (!entry.isDirectory && entry.size > 0) {
                                {
                                    Text(
                                        text = formatFileSize(entry.size),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            } else null,
                            // The download lives in the leading tile: the icon gives
                            // way to a progress ring, the ring to a check (or an error
                            // badge until the row is tapped again), then the icon returns.
                            // The name keeps the row's full width throughout.
                            leadingContent = {
                                val fastEffects = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
                                val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<Float>()
                                AnimatedContent(
                                    targetState = when {
                                        downloading -> DownloadBadge.Progress
                                        failed -> DownloadBadge.Failed
                                        entry.name in justDone -> DownloadBadge.Done
                                        else -> DownloadBadge.Idle
                                    },
                                    contentAlignment = Alignment.Center,
                                    transitionSpec = {
                                        (fadeIn(fastEffects) + scaleIn(initialScale = 0.5f, animationSpec = spatial)) togetherWith
                                            fadeOut(fastEffects) using null
                                    },
                                    label = "downloadLeading"
                                ) { badge ->
                                    when (badge) {
                                        DownloadBadge.Idle -> if (thumb != null) {
                                            ThumbImage(path = "${entry.relativePath}@${entry.modified}", base64 = thumb)
                                        } else {
                                            Icon(
                                                imageVector = if (entry.isDirectory) Icons.Rounded.Folder else Icons.AutoMirrored.Rounded.InsertDriveFile,
                                                contentDescription = null,
                                                tint = if (entry.isDirectory)
                                                    MaterialTheme.colorScheme.primary
                                                else
                                                    MaterialTheme.colorScheme.onSurfaceVariant,
                                                modifier = Modifier.size(40.dp)
                                            )
                                        }
                                        DownloadBadge.Progress -> Box(modifier = Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                                            Icon(
                                                imageVector = Icons.AutoMirrored.Rounded.InsertDriveFile,
                                                contentDescription = null,
                                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                                modifier = Modifier.size(18.dp)
                                            )
                                            CircularProgressIndicator(
                                                progress = { (downloadProgress[entry.name] ?: 0f).coerceIn(0f, 1f) },
                                                modifier = Modifier.size(40.dp)
                                            )
                                        }
                                        DownloadBadge.Done -> Box(
                                            modifier = Modifier.size(40.dp).background(MaterialTheme.colorScheme.primaryContainer, CircleShape),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(Icons.Rounded.Check, contentDescription = null, tint = MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.size(24.dp))
                                        }
                                        DownloadBadge.Failed -> Box(
                                            modifier = Modifier.size(40.dp).background(MaterialTheme.colorScheme.errorContainer, CircleShape),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(Icons.Rounded.ErrorOutline, contentDescription = stringResource(R.string.mac_files_download_failed), tint = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.size(24.dp))
                                        }
                                    }
                                }
                            },
                            // Tap a folder to open it, an image to view it, any other
                            // file to download it; a long press offers the options.
                            // A file already transferring is not re-tappable. The
                            // shape morphs on press (native ListItem shapes).
                            onClick = {
                                when {
                                    entry.isDirectory -> viewModel.openMacFolder(entry.relativePath)
                                    entry.isImage() -> viewModel.previewMacFile(entry.relativePath)
                                    else -> viewModel.downloadMacFile(entry.relativePath)
                                }
                            },
                            onLongClick = { sheetEntry = entry },
                            onLongClickLabel = stringResource(R.string.mac_files_options),
                            enabled = entry.isDirectory || !downloading,
                            shapes = ListItemDefaults.shapes(shape = shape),
                            // Stock ListItem is surface-coloured and would vanish on the surface background; the cards' colour keeps the grouped rows visible.
                            colors = ListItemDefaults.colors(
                                containerColor = MaterialTheme.colorScheme.cardContainer
                            ),
                            modifier = Modifier
                                .padding(horizontal = 16.dp, vertical = 2.dp)
                        ) {
                            Text(
                                text = entry.name,
                                style = MaterialTheme.typography.bodyLarge,
                                maxLines = 1
                            )
                        }
                    }
                }
            }
        }
        }
    }

    sheetEntry?.let { entry ->
        MacFileActionsSheet(
            entry = entry,
            onDismiss = { sheetEntry = null },
            onPreview = { viewModel.previewMacFile(entry.relativePath) },
            onDownload = { viewModel.downloadMacFile(entry.relativePath) },
            onShare = { viewModel.previewMacFile(entry.relativePath, share = true) },
            onOpenFolder = { viewModel.openMacFolder(entry.relativePath) },
            onUploadHere = { onUploadTo(entry.relativePath) }
        )
    }

    // A file fetched for sharing goes straight to the share sheet; one fetched
    // for viewing opens the viewer.
    val context = androidx.compose.ui.platform.LocalContext.current
    val shareFailedMsg = stringResource(R.string.mac_files_share_failed)
    preview?.let { p ->
        if (p.share) {
            LaunchedEffect(p.file, p.failed) {
                when {
                    p.file != null -> { shareCachedFile(context, p.file, p.name); viewModel.closeMacPreview() }
                    p.failed -> {
                        android.widget.Toast.makeText(context, shareFailedMsg, android.widget.Toast.LENGTH_SHORT).show()
                        viewModel.closeMacPreview()
                    }
                }
            }
        } else {
            MacFileViewer(
                preview = p,
                thumbBase64 = thumbs[p.path],
                onClose = { viewModel.closeMacPreview() },
                onSave = { viewModel.saveMacPreview() },
                onRetry = { viewModel.previewMacFile(p.path) }
            )
        }
    }
}

internal fun folderDepth(path: String): Int =
    if (path.isEmpty()) 0 else path.split('/').count { it.isNotEmpty() }


/**
 * Decodes a base64-encoded JPEG/PNG string and renders it as a square thumbnail.
 */
/** Decoded thumbnails by Mac path, so a folder opened again never decodes them twice. */
private val thumbCache = android.util.LruCache<String, ImageBitmap>(96)

/**
 * A file's thumbnail, decoded off the main thread: decoding JPEGs in
 * composition cost the first frame of a folder slide over 100 ms (the header
 * and pane stood still, then jumped). Until the picture is ready the plain
 * file glyph holds its place, and the picture fades in.
 */
@Composable
private fun ThumbImage(path: String, base64: String) {
    val image = rememberMacThumb(path, base64)
    Crossfade(image, animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(), label = "thumb") { picture ->
        if (picture != null) {
            Image(
                bitmap = picture,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .size(40.dp)
                    .clip(MaterialTheme.shapes.small)
            )
        } else {
            Icon(
                imageVector = Icons.AutoMirrored.Rounded.InsertDriveFile,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(40.dp)
            )
        }
    }
}

/** The decoded thumbnail of a Mac file: at once when it was shown before, null until it is ready. */
@Composable
internal fun rememberMacThumb(path: String, base64: String?): ImageBitmap? {
    val id = "$path#${base64?.length}"
    // Keyed as a whole: a state kept from another file would show its picture.
    return key(id) {
        produceState(thumbCache.get(id)) {
            if (value == null && base64 != null) {
                value = withContext(Dispatchers.Default) {
                    runCatching {
                        val bytes = Base64.decode(base64, Base64.DEFAULT)
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                    }.getOrNull()
                }?.also { thumbCache.put(id, it) }
            }
        }.value
    }
}

/** State of a file row's leading tile: plain, transfer in progress, just done, or failed. */
private enum class DownloadBadge { Idle, Progress, Done, Failed }
