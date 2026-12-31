package com.airbridge.ui.files

import android.content.Context
import android.content.Intent
import android.webkit.MimeTypeMap
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ContainedLoadingIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.material3.SheetValue
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import coil3.compose.AsyncImage
import com.airbridge.R
import com.airbridge.protocol.FileEntry
import com.airbridge.service.AirbridgeService.Companion.MacPreview
import com.airbridge.ui.rememberMacThumb
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

private val imageExtensions = setOf("jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp")

/** Whether a Mac file opens in the viewer (an image) rather than downloading. */
fun FileEntry.isImage(): Boolean =
    mimeType.startsWith("image/") || name.substringAfterLast('.', "").lowercase() in imageExtensions

/** Hands a cached Mac file to the system share sheet. */
fun shareCachedFile(context: Context, path: String, name: String) {
    val file = File(path)
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val mime = MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "*/*"
    val send = Intent(Intent.ACTION_SEND).apply {
        type = mime
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(send, name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

/**
 * Options for one Mac file or folder, under a long press. A file: preview
 * (images), download, share. A folder: open, upload a file into it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MacFileActionsSheet(
    entry: FileEntry,
    onDismiss: () -> Unit,
    onPreview: () -> Unit,
    onDownload: () -> Unit,
    onShare: () -> Unit,
    onOpenFolder: () -> Unit,
    onUploadHere: () -> Unit,
) {
    // Hidden or fully expanded only: the action list is short, a half state adds nothing.
    val sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    // Each action closes the sheet first, then runs, so pickers and the
    // viewer open over the list rather than under a closing sheet.
    fun act(action: () -> Unit) {
        scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss(); action() }
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(modifier = Modifier.padding(start = 24.dp, end = 24.dp, bottom = 8.dp)) {
            Text(entry.name, style = MaterialTheme.typography.titleLarge, maxLines = 2, overflow = TextOverflow.MiddleEllipsis)
        }
        val rows = buildList {
            if (entry.isDirectory) {
                add(Triple(Icons.Rounded.FolderOpen, R.string.mac_files_action_open, onOpenFolder))
                add(Triple(Icons.Rounded.Upload, R.string.mac_files_action_upload_here, onUploadHere))
            } else {
                if (entry.isImage()) add(Triple(Icons.Rounded.Visibility, R.string.mac_files_action_preview, onPreview))
                add(Triple(Icons.Rounded.Download, R.string.mac_files_action_download, onDownload))
                add(Triple(Icons.Rounded.Share, R.string.mac_files_action_share, onShare))
            }
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .windowInsetsPadding(WindowInsets.navigationBars)
                .padding(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)
        ) {
            rows.forEachIndexed { index, (icon, label, action) ->
                ListItem(
                    onClick = { act(action) },
                    leadingContent = {
                        Box(
                            modifier = Modifier
                                .size(40.dp)
                                .clip(MaterialTheme.shapes.medium)
                                .background(MaterialTheme.colorScheme.secondaryContainer),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSecondaryContainer)
                        }
                    },
                    shapes = ListItemDefaults.segmentedShapes(index, rows.size),
                    colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceContainerHigh)
                ) {
                    Text(stringResource(label), style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
    }
}

/** What was tapped in the viewer before the file had arrived. */
private enum class ViewerAction { Save, Share }

/** A picture that takes longer than this to arrive gets a loading indicator. */
private const val VIEWER_LOADER_DELAY_MS = 500L

/**
 * Full-screen viewer for a Mac image fetched into the cache. The row's
 * thumbnail fills the screen from the first frame and stays there until the
 * full picture has been decoded and has faded in over it, so opening a photo
 * only ever makes it sharper. The loading indicator is for slow transfers
 * alone. Pinch or double-tap to zoom. Save puts a copy in the download folder;
 * share hands it to the share sheet; tapped early, both wait for the file.
 */
@Composable
fun MacFileViewer(
    preview: MacPreview,
    thumbBase64: String?,
    onClose: () -> Unit,
    onSave: () -> Unit,
    onRetry: () -> Unit,
) {
    val context = LocalContext.current
    BackHandler(onBack = onClose)
    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    ) {
        Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
            // The full picture is on screen, or cannot be shown at all.
            var settled by remember(preview.path) { mutableStateOf(false) }
            var waiting by remember(preview.path) { mutableStateOf<ViewerAction?>(null) }
            LaunchedEffect(preview.file, preview.failed, waiting) {
                // Nothing is carried over to a retry: the tap may be long forgotten.
                if (preview.failed) waiting = null
                val file = preview.file ?: return@LaunchedEffect
                when (waiting) {
                    ViewerAction.Save -> onSave()
                    ViewerAction.Share -> shareCachedFile(context, file, preview.name)
                    null -> return@LaunchedEffect
                }
                waiting = null
            }

            ZoomableImage(
                file = preview.file,
                thumb = rememberMacThumb(preview.path, thumbBase64),
                onSettled = { settled = true }
            )

            val loading = !settled && !preview.failed
            var slow by remember(preview.path) { mutableStateOf(false) }
            LaunchedEffect(loading) {
                slow = false
                if (loading) {
                    delay(VIEWER_LOADER_DELAY_MS)
                    slow = true
                }
            }
            AnimatedVisibility(
                visible = loading && (slow || waiting != null),
                enter = fadeIn(MaterialTheme.motionScheme.defaultEffectsSpec()),
                exit = fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
                modifier = Modifier.align(Alignment.Center)
            ) {
                ContainedLoadingIndicator(modifier = Modifier.size(64.dp))
            }
            if (preview.failed) {
                Column(modifier = Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(stringResource(R.string.mac_files_share_failed), color = Color.White, style = MaterialTheme.typography.bodyLarge)
                    Spacer(Modifier.height(12.dp))
                    Button(onClick = onRetry, shapes = ButtonDefaults.shapes()) {
                        Text(stringResource(R.string.mac_files_retry))
                    }
                }
            }

            // Top: close and the file name.
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .windowInsetsPadding(WindowInsets.statusBars)
                    .padding(horizontal = 8.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                FilledTonalIconButton(
                    onClick = onClose,
                    shapes = IconButtonDefaults.shapes(),
                    colors = IconButtonDefaults.filledTonalIconButtonColors(
                        containerColor = Color.Black.copy(alpha = 0.55f),
                        contentColor = Color.White
                    )
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.mac_files_viewer_close))
                }
                Spacer(Modifier.width(8.dp))
                Text(
                    preview.name,
                    color = Color.White,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
            }

            // Bottom: save and share, there from the start: a tap before the
            // file has arrived is carried out when it does.
            if (!preview.failed) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .windowInsetsPadding(WindowInsets.navigationBars)
                        .padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    FilledTonalButton(onClick = { waiting = ViewerAction.Save }, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Rounded.Download, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text(stringResource(R.string.mac_files_action_save))
                    }
                    Button(onClick = { waiting = ViewerAction.Share }, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text(stringResource(R.string.mac_files_action_share))
                    }
                }
            }
        }
    }
}

/**
 * The picture, fitted: [thumb] until [file] has been decoded, then [file] fades
 * in over it. Pinch to zoom and pan, double-tap to toggle 2.5x (on the
 * expressive spring), from the first frame on: both share one transformation.
 */
@Composable
private fun ZoomableImage(file: String?, thumb: ImageBitmap?, onSettled: () -> Unit) {
    val scale = remember { Animatable(1f) }
    val offset = remember { Animatable(Offset.Zero, Offset.VectorConverter) }
    val scope = rememberCoroutineScope()
    val spring = MaterialTheme.motionScheme.defaultSpatialSpec<Float>()
    val springOffset = MaterialTheme.motionScheme.defaultSpatialSpec<Offset>()
    var decoded by remember(file) { mutableStateOf(false) }
    val sharpness = remember(file) { Animatable(0f) }
    val fade = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
    LaunchedEffect(decoded) { if (decoded) sharpness.animateTo(1f, fade) }
    // Gone once covered: it would show through a picture with transparency.
    val covered by remember(file) { derivedStateOf { sharpness.value == 1f } }
    Box(
        modifier = Modifier
            .fillMaxSize()
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = { tap ->
                    scope.launch {
                        if (scale.value > 1.05f) {
                            launch { scale.animateTo(1f, spring) }
                            offset.animateTo(Offset.Zero, springOffset)
                        } else {
                            val target = 2.5f
                            val center = Offset(size.width / 2f, size.height / 2f)
                            launch { scale.animateTo(target, spring) }
                            offset.animateTo((center - tap) * (target - 1f), springOffset)
                        }
                    }
                })
            }
            .pointerInput(Unit) {
                detectTransformGestures { _, pan, zoom, _ ->
                    scope.launch {
                        val next = (scale.value * zoom).coerceIn(1f, 5f)
                        scale.snapTo(next)
                        offset.snapTo(if (next == 1f) Offset.Zero else offset.value + pan)
                    }
                }
            }
            .graphicsLayer {
                scaleX = scale.value
                scaleY = scale.value
                translationX = offset.value.x
                translationY = offset.value.y
            }
    ) {
        if (thumb != null && !covered) {
            Image(thumb, contentDescription = null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
        }
        if (file != null) {
            AsyncImage(
                model = File(file),
                contentDescription = null,
                contentScale = ContentScale.Fit,
                onSuccess = { decoded = true; onSettled() },
                onError = { onSettled() },
                modifier = Modifier.fillMaxSize().graphicsLayer { alpha = sharpness.value }
            )
        }
    }
}
