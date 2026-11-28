package com.airbridge.ui

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.material3.LocalRippleConfiguration
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.material3.MotionScheme
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.material3.animateFloatingActionButton
import androidx.compose.animation.core.snap
import androidx.compose.animation.ExitTransition
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.rounded.Add
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.material3.ToggleFloatingActionButtonDefaults.animateIcon
import androidx.compose.material3.ToggleFloatingActionButton
import androidx.compose.material3.FloatingActionButtonMenuItem
import androidx.compose.material3.FloatingActionButtonMenu
import androidx.compose.foundation.indication
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.border
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.automirrored.rounded.ScreenShare
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.FileUpload
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.material3.rememberTopAppBarState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.airbridge.R
import java.util.Locale
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.ripple
import com.airbridge.ui.components.morphClip
import com.airbridge.ui.components.rememberMorph
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.ui.platform.LocalDensity

/**
 * The main tabs: Home, Screen sharing and Mac Files, switched with a fade-through under one shared
 * top bar, with the bottom navigation bar, the send FAB menu and the send
 * confirmation sheet. Settings and the QR scanner are pushed by the caller.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TabsScreen(viewModel: MainViewModel, onOpenSettings: () -> Unit, onScanQr: () -> Unit, onOpenClipboard: () -> Unit) {
    data class NavItem(
        val labelRes: Int,
        val icon: ImageVector
    )

    // Dolny pasek: tylko miejsca główne. Ustawienia i O aplikacji
    // przeniesione do górnego paska.
    val navItems = listOf(
        NavItem(R.string.nav_home, Icons.Rounded.Home),
        NavItem(R.string.nav_screen_sharing, Icons.AutoMirrored.Rounded.ScreenShare),
        NavItem(R.string.nav_mac_files, Icons.Rounded.Folder)
    )
    // Tytuł w górnym pasku: pełna nazwa miejsca, dok ma krótsze etykiety.
    val pageTitles = listOf(
        R.string.app_name,
        R.string.page_screen_sharing,
        R.string.page_mac_files
    )

    var selectedTab by rememberSaveable { mutableIntStateOf(0) }
    val tabStateHolder = rememberSaveableStateHolder()
    // One top bar state per tab: the bar shows the scrolled
    // colour for the tab on screen, not for whatever tab scrolled last.
    val topBarStates = listOf(
        rememberTopAppBarState(),
        rememberTopAppBarState(),
        rememberTopAppBarState(),
    )
    val topBarBehaviors = listOf(
        TopAppBarDefaults.pinnedScrollBehavior(topBarStates[0]),
        TopAppBarDefaults.pinnedScrollBehavior(topBarStates[1]),
        TopAppBarDefaults.pinnedScrollBehavior(topBarStates[2]),
    )
    val context = LocalContext.current
    val pairedDeviceStore = remember { com.airbridge.security.PairedDeviceStore(context) }
    val pairedDevicesRevision by com.airbridge.security.PairedDeviceStore.revision.collectAsState()
    val hasPairedDevices = remember(pairedDevicesRevision) {
        pairedDeviceStore.getAll().isNotEmpty()
    }
    var fabMenuExpanded by remember { mutableStateOf(false) }
    var pendingFileUri by remember { mutableStateOf<Uri?>(null) }
    var pendingIsPhoto by remember { mutableStateOf(false) }
    val haptic = LocalHapticFeedback.current
    // Resolved in composition so they follow locale changes; the Toasts
    // below fire from click callbacks where stringResource() can't be called.
    val sentToMacMsg = stringResource(R.string.sent_to_mac)
    val clipboardEmptyMsg = stringResource(R.string.clipboard_empty)


    val macFilesPath by viewModel.macFilesPath.collectAsState()
    // Each folder pane in Mac Files starts a fresh list at the top, so
    // the tab's top bar state must forget the previous folder's offset.
    LaunchedEffect(macFilesPath) { topBarStates[2].contentOffset = 0f }
    // Pickers. On the Files tab a chosen file/photo uploads straight into the
    // folder currently open on the Mac; elsewhere it goes through the
    // confirmation flow (pendingFileUri) to the Mac's default location. Same
    // FAB on every tab — only the destination differs, decided here.
    // A folder chosen from its long-press options ("Upload a file here");
    // otherwise uploads from Files go to the folder open on screen.
    var uploadTarget by remember { mutableStateOf<String?>(null) }
    val filePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        uri?.let {
            if (selectedTab == 2) {
                viewModel.uploadToMac(it, uploadTarget ?: macFilesPath)
            } else {
                pendingFileUri = it
                pendingIsPhoto = false
            }
        }
        uploadTarget = null
    }
    val photoPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia()
    ) { uri: Uri? ->
        uri?.let {
            if (selectedTab == 2) {
                viewModel.uploadToMac(it, macFilesPath)
            } else {
                pendingFileUri = it
                pendingIsPhoto = true
            }
        }
    }
    // On the Files tab, Back walks up the Mac folder tree instead of
    // leaving the app. Gated on the tab being current AND being in a
    // subfolder, so it never hijacks Back on other screens or at root.
    BackHandler(enabled = selectedTab == 2 && macFilesPath.isNotEmpty()) {
        viewModel.openMacFolder(macFilesPath.substringBeforeLast('/', ""))
    }

    // FAB menu action bodies, extracted so the menu items stay thin.
    val sendFileAction = { filePickerLauncher.launch(arrayOf("*/*")) }
    val sendPhotoAction = {
        photoPickerLauncher.launch(
            androidx.activity.result.PickVisualMediaRequest(
                ActivityResultContracts.PickVisualMedia.ImageAndVideo
            )
        )
    }
    val sendClipboardAction = {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboard.primaryClip
        val text = if (clip != null && clip.itemCount > 0)
            clip.getItemAt(0).coerceToText(context).toString() else ""
        if (text.isNotEmpty()) {
            viewModel.sendClipboard(text)
            Toast.makeText(context, sentToMacMsg, Toast.LENGTH_SHORT).show()
        } else {
            Toast.makeText(context, clipboardEmptyMsg, Toast.LENGTH_SHORT).show()
        }
    }

    // One shared top bar above the tabs; each tab owns the scroll state that colours it.
    Scaffold(
        containerColor = MaterialTheme.colorScheme.pageBackground,
    ) { innerPadding ->
        // The bar sits above the tabs (not in the Scaffold) so the tabs can
        // reserve its height themselves and report their scroll to their own
        // top bar state.
        // Tabs run under both bars (no Scaffold padding); each tab
        // reserves the top bar height and the dock height plus the FAB
        // clearance itself, and the bars are opaque.
        LaunchedEffect(selectedTab) { if (selectedTab != 2) fabMenuExpanded = false }
        val navInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
        // The dock floats over the tabs (not in the Scaffold): content clears
        // the dock (68 dp), its 12 dp lift and a 16 dp gap.
        // SPIKE (wariant A): a flat 80 dp bar replaces the floating dock.
        val navClearance = navInset + CoverBarHeight + 16.dp
        val topInset = BarHeight +
            WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
        Box(modifier = Modifier.fillMaxSize()) {
            val tabEnterFade = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
            val tabEnterScale = MaterialTheme.motionScheme.defaultSpatialSpec<Float>()
            val tabExitFade = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
            AnimatedContent(
                targetState = selectedTab,
                transitionSpec = {
                    // Fade through: the old tab fades out, the new one fades in while
                    // settling from 92 % to full size.
                    // Same clock as the header: out in 90 ms, in over 200 ms from 90 ms.
                    (fadeIn(tween(durationMillis = 200, delayMillis = 90, easing = LinearOutSlowInEasing)) +
                        scaleIn(initialScale = 0.92f, animationSpec = tabEnterScale)) togetherWith
                        fadeOut(tween(durationMillis = 90, easing = LinearEasing))
                },
                contentAlignment = Alignment.Center,
                label = "tab"
            ) { tab ->
                // Saves each tab's scroll position while it is off screen so it matches the tab's top bar state on return.
                tabStateHolder.SaveableStateProvider(tab) {
                    // Each tab reports its scroll to its own top bar state.
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .nestedScroll(topBarBehaviors[tab].nestedScrollConnection)
                            .then(if (tab == 0) Modifier.background(MaterialTheme.colorScheme.pageBackground) else Modifier)
                    ) {
                        when (tab) {
                            0 -> MainScreen(
                                viewModel = viewModel,
                                onScanQr = onScanQr,
                                bottomClearance = navClearance,
                                topInset = topInset,
                                onSendFile = sendFileAction,
                                onSendPhoto = sendPhotoAction,
                                onSendClipboard = sendClipboardAction,
                                onOpenClipboard = onOpenClipboard
                            )
                            1 -> ScreenShareScreen(bottomClearance = navClearance, topInset = topInset)
                            2 -> MacFilesScreen(
                                viewModel = viewModel,
                                bottomClearance = navClearance,
                                topInset = topInset,
                                onUploadTo = { folder ->
                                    uploadTarget = folder
                                    sendFileAction()
                                }
                            )
                        }
                        // The page colour behind the shared top bar, part of the tab.
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopCenter)
                                .fillMaxWidth()
                                .height(topInset)
                                .background(MaterialTheme.colorScheme.pageBackground)
                        )
                    }
                }
            }
            // One fixed bar over the tabs, title centred. Inside a Mac folder the
            // bar takes the folder's name as its title, the path above it as the
            // subtitle and an up arrow, the way Google's file browsers do. The
            // settings action shows on Home only, so it takes no header space
            // on Screen and Files.
            val folderSegments = remember(macFilesPath) { macFilesPath.split('/').filter { it.isNotEmpty() } }
            val inFolder = selectedTab == 2 && folderSegments.isNotEmpty()
            val header = BarHeader(
                tab = selectedTab,
                path = if (selectedTab == 2) macFilesPath else "",
                title = if (inFolder) folderSegments.last() else stringResource(pageTitles[selectedTab]),
                subtitle = if (inFolder) {
                    (listOf(stringResource(R.string.mac_files_root)) + folderSegments.dropLast(1)).joinToString(" / ")
                } else null
            )
            // The header moves with the page under it: another tab fades through
            // like the tab content; another Mac folder moves on the folder pane's
            // axis and spring (deeper from the right, up from the left).
            TopAppBar(
                title = {
                    // Choreography (see the timeline in the session notes):
                    // the header is one group with its page. A tab switch fades the
                    // whole group out in 90 ms (arrow, title, path, settings at
                    // once), then the new group fades in over 200 ms from 90 ms on,
                    // the title (the lead) settling from 92 % at its start edge;
                    // arrow and settings only fade, with it. No element of the old
                    // header moves on its own while it leaves. Inside Files the
                    // group stays and folder changes are choreographed per element
                    // in FolderHeaderText; the arrow grows only between the root
                    // and a folder.
                    AnimatedContent(
                        targetState = header,
                        contentKey = { it.tab },
                        transitionSpec = {
                            fadeIn(tween(durationMillis = 200, delayMillis = 90, easing = LinearOutSlowInEasing)) togetherWith
                                fadeOut(tween(durationMillis = 90, easing = LinearEasing)) using SizeTransform(clip = false)
                        },
                        contentAlignment = Alignment.CenterStart,
                        label = "pageHeader"
                    ) { h ->
                        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            if (h.tab == 2) {
                                AnimatedVisibility(
                                    visible = h.path.isNotEmpty(),
                                    // The arrow takes or frees its place at the 80 ms hand-off,
                                    // when the old title is gone: growing earlier pushed the
                                    // fading title aside. It fades in with the new title and
                                    // out with the old one.
                                    enter = expandHorizontally(snap(delayMillis = 80), expandFrom = Alignment.Start) +
                                        fadeIn(tween(durationMillis = 200, delayMillis = 80, easing = LinearOutSlowInEasing)),
                                    exit = shrinkHorizontally(snap(delayMillis = 80), shrinkTowards = Alignment.Start) +
                                        fadeOut(tween(durationMillis = 80, easing = LinearEasing))
                                ) {
                                    // The stock back button, its 48 dp target pulled 12 dp into
                                    // the bar's start inset (where the navigation slot puts it),
                                    // raised with the title so the two share a line.
                                    Box(
                                        modifier = Modifier
                                            .layout { measurable, constraints ->
                                                val pull = 12.dp.roundToPx()
                                                val p = measurable.measure(constraints)
                                                layout(p.width - pull, p.height) { p.place(-pull, 0) }
                                            }
                                            .offset(y = -PathLine / 2)
                                    ) {
                                        BackButton(onBack = { viewModel.openMacFolder(macFilesPath.substringBeforeLast('/', "")) })
                                    }
                                }
                            }
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .animateEnterExit(
                                        enter = scaleIn(initialScale = 0.92f, transformOrigin = TransformOrigin(0f, 0.5f), animationSpec = tabEnterScale),
                                        exit = ExitTransition.None
                                    )
                            ) { FolderHeaderText(h) }
                            if (h.tab == 0) {
                                // A round button in the card colour with the cards' rim.
                                Box(
                                    modifier = Modifier
                                        .size(40.dp)
                                        .clip(CircleShape)
                                        .background(MaterialTheme.colorScheme.cardContainer)
                                        .border(CardRim, CircleShape)
                                        .clickable(role = Role.Button, onClick = onOpenSettings),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Rounded.Settings, contentDescription = stringResource(R.string.nav_settings), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                },
                // The path is part of the title block above; the overload that takes
                // titleHorizontalAlignment also requires this slot.
                subtitle = {},
                titleHorizontalAlignment = Alignment.Start,
                expandedHeight = BarHeight,
                // The bar stays the page colour under scrolled content, as in Google One.
                // SPIKE: the bar has no surface of its own; each tab draws the band
                // under it (see the tab content), so the band changes with the tab
                // in one cross-fade and never lingers as a separate layer.
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, scrolledContainerColor = Color.Transparent),
                scrollBehavior = topBarBehaviors[selectedTab],
                modifier = Modifier.align(Alignment.TopCenter)
            )

            // Dock and FAB as one centred group. On Files the upload FAB grows in
            // beside the navigation pill on the expressive spring, so the pill
            // slides left; the group keeps equal margins on both sides. The FAB
            // does not open a menu over the list: the dock itself swaps its
            // navigation for the two upload actions while the FAB shows a close
            // mark (the floating toolbar + FAB pattern of M3 Expressive).
            val fabVisible = hasPairedDevices && selectedTab == 2
            BackHandler(fabMenuExpanded) { fabMenuExpanded = false }
            CoverNavBar(
                labels = navItems.map { stringResource(it.labelRes) },
                icons = navItems.map { it.icon },
                selected = selectedTab,
                bottomInset = navInset,
                onSelect = { index ->
                    if (index != selectedTab) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                    selectedTab = index
                },
                modifier = Modifier.align(Alignment.BottomCenter)
            )
            // Files: the stock M3 Expressive FAB menu above the bar at the end
            // edge: the toggle FAB turns into a close mark and the upload actions
            // unfold above it.
            // The stock show/hide of M3 Expressive FABs (animateFloatingActionButton):
            // it scales the button itself, so its shadow stays round. Fading a
            // wrapper layer cut the shadow to a square.
            FloatingActionButtonMenu(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(bottom = navInset + CoverBarHeight),
                    expanded = fabMenuExpanded,
                    button = {
                        ToggleFloatingActionButton(
                            modifier = Modifier.animateFloatingActionButton(visible = fabVisible, alignment = Alignment.BottomEnd),
                            checked = fabMenuExpanded,
                            onCheckedChange = {
                                haptic.performHapticFeedback(if (it) HapticFeedbackType.ToggleOn else HapticFeedbackType.ToggleOff)
                                fabMenuExpanded = it
                            }
                        ) {
                            val icon by remember { derivedStateOf { if (checkedProgress > 0.5f) Icons.Rounded.Close else Icons.Rounded.Add } }
                            Icon(
                                painter = rememberVectorPainter(icon),
                                contentDescription = null,
                                modifier = Modifier.animateIcon({ checkedProgress })
                            )
                        }
                    }
                ) {
                    listOf(
                        Icons.AutoMirrored.Rounded.InsertDriveFile to stringResource(R.string.quick_file),
                        Icons.Rounded.Photo to stringResource(R.string.quick_photo),
                    ).forEachIndexed { index, (icon, label) ->
                        FloatingActionButtonMenuItem(
                            onClick = {
                                haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                                fabMenuExpanded = false
                                if (index == 0) sendFileAction() else sendPhotoAction()
                            },
                            icon = { Icon(icon, contentDescription = null) },
                            text = { Text(label) }
                        )
                    }
                }
        }
    }

    // File/photo confirmation sheet
    if (pendingFileUri != null) {
        val sheetState = rememberBottomSheetState(
            SheetValue.Hidden,
            setOf(SheetValue.Hidden, SheetValue.Expanded)
        )
        ModalBottomSheet(
            onDismissRequest = { pendingFileUri = null },
            sheetState = sheetState
        ) {
            SendConfirmationSheet(
                uri = pendingFileUri!!,
                isPhoto = pendingIsPhoto,
                onConfirm = {
                    viewModel.sendFile(pendingFileUri!!)
                    Toast.makeText(context, sentToMacMsg, Toast.LENGTH_SHORT).show()
                    pendingFileUri = null
                },
                onCancel = { pendingFileUri = null }
            )
        }
    }
}

@Composable
private fun SendConfirmationSheet(
    uri: Uri,
    isPhoto: Boolean,
    onConfirm: () -> Unit,
    onCancel: () -> Unit
) {
    val context = LocalContext.current

    // Get file info
    val (fileName, fileSize) = remember(uri) {
        var name = "file"
        var size = 0L
        context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIdx >= 0) name = cursor.getString(nameIdx) ?: "file"
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIdx >= 0) size = cursor.getLong(sizeIdx)
            }
        }
        name to size
    }

    val sizeText = remember(fileSize) {
        when {
            fileSize < 1024 -> "$fileSize B"
            fileSize < 1024 * 1024 -> "${fileSize / 1024} KB"
            else -> String.format(Locale.getDefault(), "%.1f MB", fileSize / (1024.0 * 1024.0))
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 24.dp, vertical = 8.dp)
    ) {
        Text(
            text = stringResource(R.string.send_confirm_title),
            style = MaterialTheme.typography.titleLargeEmphasized,
            color = MaterialTheme.colorScheme.onSurface
        )

        Spacer(modifier = Modifier.height(20.dp))

        // Photo preview or file icon
        if (isPhoto) {
            AsyncImage(
                model = uri,
                contentDescription = null,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(200.dp)
                    .clip(MaterialTheme.shapes.large),
                contentScale = ContentScale.Crop
            )
            Spacer(modifier = Modifier.height(16.dp))
        } else {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(MaterialTheme.shapes.large)
                    .background(MaterialTheme.colorScheme.surfaceContainer)
                    .padding(16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.primaryContainer),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Rounded.InsertDriveFile,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onPrimaryContainer,
                        modifier = Modifier.size(24.dp)
                    )
                }
                Spacer(modifier = Modifier.width(16.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = fileName,
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = stringResource(R.string.send_confirm_size, sizeText),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            Spacer(modifier = Modifier.height(16.dp))
        }

        // File name + size for photos too
        if (isPhoto) {
            Text(
                text = fileName,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = stringResource(R.string.send_confirm_size, sizeText),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(modifier = Modifier.height(16.dp))
        }

        // Dismiss at the start, the confirming action at the end, side by side
        // as in Android's own confirmations; the title already names the Mac.
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            OutlinedButton(onClick = onCancel, modifier = Modifier.weight(1f)) {
                Text(stringResource(R.string.send_confirm_cancel))
            }
            Button(onClick = onConfirm, modifier = Modifier.weight(1f)) {
                Text(stringResource(R.string.send_confirm_button))
            }
        }

        Spacer(modifier = Modifier.height(32.dp))
    }
}

/** What the shared top bar shows: the tab, the Mac folder on the Files tab, and their labels. */
private data class BarHeader(val tab: Int, val path: String, val title: String, val subtitle: String?)

/** Height of the shared top bar: room for the headline-size page title and the round settings button. */
private val BarHeight = 72.dp

/** Line height of the folder path (labelMedium). */
private val PathLine = 16.dp





/** Distances of the folder header choreography: the title travels, the path only nudges. */
private val TitleTravel = 32.dp
private val PathTravel = 12.dp

/**
 * Folder title and parent path, choreographed as one component with roles:
 * - title (lead): the new name enters 32 dp from the side the user is going
 *   (right when deeper, left when back) on the pane's spatial spring, fading
 *   in from 70 ms; the old name is gone in 90 ms, drifting half the distance
 *   the other way, so the two never read on top of each other;
 * - path (support): fades in 40 ms after the title, moves only 12 dp;
 *   it hangs under the title with zero layout height, and the whole block
 *   rises by half a path line while a path is shown, so the pair is centred
 *   in the bar without the title's layout depending on the path.
 * Distances are fixed in dp, not fractions of the text width, so long and
 * short names move the same.
 */
@Composable
private fun FolderHeaderText(h: BarHeader) {
    val density = LocalDensity.current
    val titlePx = with(density) { TitleTravel.roundToPx() }
    val pathPx = with(density) { PathTravel.roundToPx() }
    // The folder pane's own spring, so title, path and listing are one motion.
    val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<IntOffset>()
    // With a path the block (title plus the path's 16 dp line) is centred in
    // the bar, so the title rises by half a path line: equal space above the
    // title and below the path, which no longer reaches the list. Between
    // subfolders the path is always there and the title does not move. The
    // standard spring: an overshoot would push the path into the list.
    val lift by animateDpAsState(
        if (h.subtitle != null) -PathLine / 2 else 0.dp,
        MotionScheme.standard().defaultSpatialSpec(),
        label = "headerLift"
    )
    Column(modifier = Modifier.offset { IntOffset(0, lift.roundToPx()) }) {
        AnimatedContent(
            targetState = h,
            contentKey = { it.path },
            transitionSpec = {
                val sign = if (folderDepth(targetState.path) >= folderDepth(initialState.path)) 1 else -1
                // Hand-off without double exposure: the old name is gone in
                // 90 ms, the new one starts fading in at 70 ms (the old one
                // is under a quarter opacity by then), so the two names never
                // read on top of each other.
                (slideInHorizontally(spatial) { sign * titlePx } +
                    fadeIn(tween(durationMillis = 200, delayMillis = 80, easing = LinearOutSlowInEasing))) togetherWith
                    (slideOutHorizontally(spatial) { -sign * titlePx / 2 } +
                        fadeOut(tween(durationMillis = 80, easing = LinearEasing))) using
                    SizeTransform(clip = false)
            },
            contentAlignment = Alignment.CenterStart,
            label = "folderTitle"
        ) { state ->
            Text(
                state.title,
                style = MaterialTheme.typography.headlineMedium,
                color = MaterialTheme.colorScheme.pageTitleColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        AnimatedContent(
            targetState = h,
            contentKey = { it.subtitle },
            transitionSpec = {
                val sign = if (folderDepth(targetState.path) >= folderDepth(initialState.path)) 1 else -1
                (slideInHorizontally(spatial) { sign * pathPx } +
                    fadeIn(tween(durationMillis = 200, delayMillis = 110, easing = LinearOutSlowInEasing))) togetherWith
                    fadeOut(tween(durationMillis = 90, easing = LinearEasing)) using SizeTransform(clip = false)
            },
            contentAlignment = Alignment.CenterStart,
            modifier = Modifier.layout { measurable, constraints ->
                val placeable = measurable.measure(constraints)
                layout(placeable.width, 0) { placeable.place(0, 0) }
            },
            label = "folderPath"
        ) { state ->
            if (state.subtitle != null) {
                Text(
                    state.subtitle,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

/** SPIKE (wariant A): height of the flat navigation bar, without the system inset. */
private val CoverBarHeight = 80.dp

/**
 * SPIKE (wariant A): flat full-width navigation bar: a solid surface a step
 * lighter than the page, three items, each an icon in a 56 x 30 dp
 * indicator (primary when selected) over its label.
 */
@Composable
private fun CoverNavBar(
    labels: List<String>,
    icons: List<ImageVector>,
    selected: Int,
    bottomInset: androidx.compose.ui.unit.Dp,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    // A solid bar a step lighter than the page (60 % of the way to the card
    // colour), so it reads as its own surface without blur.
    val barColor = androidx.compose.ui.graphics.lerp(colors.pageBackground, colors.surfaceContainerHighest, 0.6f)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .background(barColor)
            .padding(bottom = bottomInset)
            .height(CoverBarHeight)
            .padding(top = 10.dp, bottom = 12.dp)
            .selectableGroup(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        labels.forEachIndexed { index, label ->
            val icon = icons[index]
            val on = index == selected
            val motion = MaterialTheme.motionScheme
            val interaction = remember { MutableInteractionSource() }
            // The indicator grows out from the icon's centre on the expressive
            // (slightly overshooting) spring and shrinks back on the standard one.
            val indicatorWidth by animateDpAsState(
                if (on) 56.dp else 0.dp,
                if (on) motion.fastSpatialSpec() else MotionScheme.standard().fastSpatialSpec(),
                label = "navIndicatorWidth"
            )
            val indicatorAlpha by animateFloatAsState(if (on) 1f else 0f, motion.fastEffectsSpec(), label = "navIndicatorAlpha")
            val iconTint by animateColorAsState(if (on) colors.onPrimary else colors.onSurfaceVariant, motion.defaultEffectsSpec(), label = "navIcon")
            val labelColor by animateColorAsState(if (on) colors.onSurface else colors.onSurfaceVariant, motion.defaultEffectsSpec(), label = "navLabel")
            Column(
                modifier = Modifier
                    .weight(1f)
                    .selectable(
                        selected = on,
                        interactionSource = interaction,
                        indication = null,
                        role = Role.Tab,
                        onClick = { onSelect(index) }
                    ),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                // Touch feedback is the stock ripple inside the indicator's shape.
                Box(
                    modifier = Modifier
                        .size(width = 56.dp, height = 30.dp)
                        .clip(CircleShape)
                        .indication(interaction, ripple()),
                    contentAlignment = Alignment.Center
                ) {
                    Box(
                        modifier = Modifier
                            .size(width = indicatorWidth, height = 30.dp)
                            .graphicsLayer { alpha = indicatorAlpha }
                            .clip(CircleShape)
                            .background(colors.primary)
                    )
                    Icon(
                        icon,
                        contentDescription = null,
                        tint = iconTint
                    )
                }
                Spacer(Modifier.height(4.dp))
                Text(
                    label,
                    style = MaterialTheme.typography.labelMedium,
                    color = labelColor,
                    maxLines = 1
                )
            }
        }
    }
}
