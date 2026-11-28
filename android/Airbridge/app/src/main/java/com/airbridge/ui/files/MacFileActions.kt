package com.airbridge.ui.files

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.util.Base64
import android.webkit.MimeTypeMap
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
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

/**
 * Full-screen viewer for a Mac image fetched into the cache. While it
 * arrives, the row's thumbnail fills the screen under a contained loading
 * indicator; the picture then cross-fades in. Pinch or double-tap to zoom.
 * Save puts a copy in the download folder; share hands it to the share sheet.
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
            val thumb by produceState<ImageBitmap?>(null, thumbBase64) {
                value = thumbBase64?.let {
                    withContext(Dispatchers.Default) {
                        runCatching {
                            val bytes = Base64.decode(it, Base64.DEFAULT)
                            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                        }.getOrNull()
                    }
                }
            }
            val enter = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
            val exit = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
            AnimatedContent(
                targetState = preview.file,
                transitionSpec = { fadeIn(enter) togetherWith fadeOut(exit) },
                modifier = Modifier.fillMaxSize(),
                label = "viewer"
            ) { file ->
                if (file != null) {
                    ZoomableImage(file)
                } else {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        thumb?.let {
                            Image(it, contentDescription = null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
                        }
                        if (preview.failed) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(stringResource(R.string.mac_files_share_failed), color = Color.White, style = MaterialTheme.typography.bodyLarge)
                                Spacer(Modifier.height(12.dp))
                                Button(onClick = onRetry, shapes = ButtonDefaults.shapes()) {
                                    Text(stringResource(R.string.mac_files_retry))
                                }
                            }
                        } else {
                            ContainedLoadingIndicator(modifier = Modifier.size(64.dp))
                        }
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

            // Bottom: save and share, once the file is here.
            if (preview.file != null) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .windowInsetsPadding(WindowInsets.navigationBars)
                        .padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    FilledTonalButton(onClick = onSave, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Rounded.Download, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text(stringResource(R.string.mac_files_action_save))
                    }
                    Button(onClick = { shareCachedFile(context, preview.file, preview.name) }, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                        Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                        Text(stringResource(R.string.mac_files_action_share))
                    }
                }
            }
        }
    }
}

/** The picture, fitted; pinch to zoom and pan, double-tap to toggle 2.5x (on the expressive spring). */
@Composable
private fun ZoomableImage(file: String) {
    val scale = remember { Animatable(1f) }
    val offset = remember { Animatable(Offset.Zero, Offset.VectorConverter) }
    val scope = rememberCoroutineScope()
    val spring = MaterialTheme.motionScheme.defaultSpatialSpec<Float>()
    val springOffset = MaterialTheme.motionScheme.defaultSpatialSpec<Offset>()
    AsyncImage(
        model = File(file),
        contentDescription = null,
        contentScale = ContentScale.Fit,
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
    )
}
