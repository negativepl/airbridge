package com.airbridge.ui

import androidx.compose.ui.res.pluralStringResource
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ButtonGroup
import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.content.SharedPreferences
import com.airbridge.service.AirbridgeService
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.material3.ToggleButtonDefaults
import androidx.compose.material3.ToggleButton
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.IconButton
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material.icons.rounded.LightMode
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.BrightnessAuto
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.foundation.layout.size
import android.widget.Toast
import com.airbridge.diagnostics.DiagnosticReportExporter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.graphics.Color
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.airbridge.R
import com.airbridge.files.StorageAccess
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import com.airbridge.service.HeadphoneManager
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.offset
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.toShape
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.ui.draw.clip

/** Labels in the option rows shrink rather than lose their last letters. */
private val OptionLabelSize = TextAutoSize.StepBased(minFontSize = 10.sp, maxFontSize = 14.sp)

@Composable
fun SettingsScreen(
    prefs: SharedPreferences,
    onThemeChanged: (String) -> Unit,
    onScanQr: () -> Unit = {},
    onBack: () -> Unit = {},
    onOpenAbout: () -> Unit = {},
    onOpenPermissions: () -> Unit = {},
) {
    TopBarScreen(
        title = stringResource(R.string.nav_settings),
        navigationIcon = { BackButton(onBack) }
    ) { topInset ->
        SettingsContent(prefs, onThemeChanged, onScanQr, onOpenAbout, onOpenPermissions, topInset = topInset)
    }
}

@Composable
private fun SettingsContent(
    prefs: SharedPreferences,
    onThemeChanged: (String) -> Unit,
    onScanQr: () -> Unit,
    onOpenAbout: () -> Unit,
    onOpenPermissions: () -> Unit,
    modifier: Modifier = Modifier,
    topInset: Dp = 0.dp
) {
    var themeMode by remember { mutableStateOf(prefs.getString(PREF_THEME_MODE, DEFAULT_THEME_MODE) ?: DEFAULT_THEME_MODE) }
    var autoConnect by remember { mutableStateOf(prefs.getBoolean("auto_connect", true)) }
    // Diagnostics is a hidden section: unlocked from the version number in
    // About (seven taps), hidden again from its own row. Observed live so the
    // section appears as soon as About unlocks it.
    var diagnosticsUnlocked by remember { mutableStateOf(prefs.getBoolean(DIAGNOSTICS_UNLOCKED_KEY, false)) }
    DisposableEffect(prefs) {
        val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { p, key ->
            if (key == DIAGNOSTICS_UNLOCKED_KEY) diagnosticsUnlocked = p.getBoolean(key, false)
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    var headphoneHandoff by remember {
        mutableStateOf(prefs.getBoolean("headphone_handoff_enabled", false))
    }
    var headphoneName by remember {
        mutableStateOf(prefs.getString("headphone_name", null))
    }
    var headphoneAutoSwitch by remember {
        mutableStateOf(prefs.getBoolean("headphone_auto_switch", false))
    }
    var showHeadphonePicker by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val btPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted -> if (granted) showHeadphonePicker = true }

    val scrollState = rememberScrollState()
    ScrollLimitHaptics(scrollState)
    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(scrollState)
            .padding(horizontal = com.airbridge.ui.home.CoverSpacing.Margin)
    ) {
        Spacer(modifier = Modifier.height(topInset + 8.dp))

        // Paired devices: the device card carries its own title, so no header.

        val context = LocalContext.current
        val pairedDeviceStore = remember { com.airbridge.security.PairedDeviceStore(context) }
        val pairedDevicesRevision by com.airbridge.security.PairedDeviceStore.revision.collectAsState()
        val pairedDevices = remember(pairedDevicesRevision) { pairedDeviceStore.getAll() }

        // Live Mac data, available only while the paired Mac is connected, so the
        // card can mirror the home-screen hero (wallpaper + hardware name).
        val macInfo by com.airbridge.service.AirbridgeService.macInfo.collectAsState()
        val macWallpaper by com.airbridge.service.AirbridgeService.macWallpaper.collectAsState()
        val connectedDeviceName by com.airbridge.service.AirbridgeService.connectedDeviceName.collectAsState()
        val isConnectedNow by com.airbridge.service.AirbridgeService.isConnected.collectAsState()

        if (pairedDevices.isEmpty()) {
            Text(
                text = stringResource(R.string.pairing_no_devices),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(vertical = 8.dp)
            )
        } else {
            pairedDevices.forEach { device ->
                // "Connected" only while the socket is actually up: the last
                // connected name alone lingers after the Mac drops or unpairs us.
                val isLive = isConnectedNow && connectedDeviceName == device.deviceName
                val liveWallpaper = if (isLive) macWallpaper else null
                // Prefer the live wallpaper; fall back to the last cached one so the
                // card still shows the Mac's wallpaper while it's offline.
                val wallpaper = remember(liveWallpaper, device.deviceName, pairedDevicesRevision) {
                    val live = liveWallpaper?.let {
                        runCatching {
                            val bytes = Base64.decode(it, Base64.NO_WRAP)
                            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        }.getOrNull()
                    }
                    (live ?: com.airbridge.device.WallpaperCache.load(context, device.deviceName))
                        ?.asImageBitmap()
                }
                PairedDeviceCard(
                    deviceName = device.deviceName,
                    subtitle = if (isLive && macInfo != null) {
                        "${macInfo!!.model}, ${macInfo!!.chip}"
                    } else {
                        stringResource(
                            R.string.pairing_paired_on,
                            java.text.DateFormat.getDateInstance(java.text.DateFormat.MEDIUM)
                                .format(java.util.Date(device.pairedAt))
                        )
                    },
                    wallpaper = wallpaper,
                    isConnected = isLive,
                    onRemove = {
                        com.airbridge.service.AirbridgeService.unpairMac(device.publicKeyFingerprint)
                        com.airbridge.device.WallpaperCache.delete(context, device.deviceName)
                        pairedDeviceStore.remove(device.publicKeyFingerprint)
                    }
                )
                Spacer(modifier = Modifier.height(12.dp))
            }
        }

        // Pairing has its own card, under the paired Macs.
        PageCard(
            onClick = { onScanQr() },
            modifier = Modifier.fillMaxWidth(),
        ) {
            PairMacRow(
                stringResource(if (pairedDevices.isEmpty()) R.string.pairing_add_mac else R.string.pairing_add_new_mac)
            )
        }

        // Permissions next to pairing: both are about setting the phone up,
        // and the one-line card sits better there than between the big sections.
        Spacer(modifier = Modifier.height(12.dp))
        PermissionsRow(onClick = onOpenPermissions)

        // Appearance section
            Spacer(modifier = Modifier.height(12.dp))
            PageCard(modifier = Modifier.fillMaxWidth()) {
                CardHeader(stringResource(R.string.settings_appearance))
                Column(modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 12.dp)) {
                    // Jasny | Systemowy | Ciemny — systemowy w środku jako
                    // punkt neutralny między dwoma jawnymi motywami.
                    val themeOptions = listOf(
                        Triple("light", stringResource(R.string.settings_theme_light), Icons.Rounded.LightMode),
                        Triple("system", stringResource(R.string.settings_theme_system), Icons.Rounded.BrightnessAuto),
                        Triple("dark", stringResource(R.string.settings_theme_dark), Icons.Rounded.DarkMode)
                    )

                    // Stock Expressive button group of connected toggle buttons:
                    // tonal when unchecked so each option reads as a button on the
                    // card, primary when chosen; the pressed one widens and its
                    // neighbours give way.
                    ButtonGroup(
                        overflowIndicator = { ButtonGroupDefaults.OverflowIndicator(it) },
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween)
                    ) {
                        themeOptions.forEachIndexed { index, (value, label, themeIcon) ->
                            val select = {
                                themeMode = value
                                prefs.edit { putString("theme_mode", value) }
                                onThemeChanged(value)
                            }
                            customItem(
                                buttonGroupContent = {
                                    val interaction = remember { MutableInteractionSource() }
                                    ToggleButton(
                                        checked = themeMode == value,
                                        onCheckedChange = { select() },
                                        shapes = when (index) {
                                            0 -> ButtonGroupDefaults.connectedLeadingButtonShapes()
                                            themeOptions.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes()
                                            else -> ButtonGroupDefaults.connectedMiddleButtonShapes()
                                        },
                                        colors = ToggleButtonDefaults.colors(
                                            containerColor = MaterialTheme.colorScheme.secondaryContainer,
                                            contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
                                            checkedContainerColor = MaterialTheme.colorScheme.primary,
                                            checkedContentColor = MaterialTheme.colorScheme.onPrimary
                                        ),
                                        // The stock 24 dp leaves no room for longer words, such as
                                        // "Système", beside the icon.
                                        contentPadding = PaddingValues(horizontal = 8.dp),
                                        interactionSource = interaction,
                                        modifier = Modifier
                                            .weight(1f)
                                            .animateWidth(interaction)
                                            .semantics { role = Role.RadioButton }
                                    ) {
                                        Icon(themeIcon, contentDescription = null, modifier = Modifier.size(ToggleButtonDefaults.IconSize))
                                        Spacer(Modifier.size(ToggleButtonDefaults.IconSpacing))
                                        Text(label, maxLines = 1, autoSize = OptionLabelSize)
                                    }
                                },
                                menuContent = { menu ->
                                    DropdownMenuItem(
                                        text = { Text(label) },
                                        leadingIcon = { Icon(themeIcon, contentDescription = null) },
                                        onClick = { menu.dismiss(); select() }
                                    )
                                }
                            )
                        }
                    }

                    // SPIKE: black and white by default; the phone's dynamic colour
                    // (Android 12+) as an option, with a choice of palette style.
                    var dynamicColor by remember { mutableStateOf(prefs.getBoolean(PREF_DYNAMIC_COLOR, DEFAULT_DYNAMIC_COLOR)) }
                    var colorStyle by remember { mutableStateOf(ColorStyle.of(prefs.getString(PREF_COLOR_STYLE, null))) }
                    val styleOptions = listOf(
                        ColorStyle.System to stringResource(R.string.settings_color_style_system),
                        ColorStyle.Tonal to stringResource(R.string.settings_color_style_tonal),
                        ColorStyle.Vibrant to stringResource(R.string.settings_color_style_vibrant),
                        ColorStyle.Fidelity to stringResource(R.string.settings_color_style_fidelity),
                    )
                    // Dynamic colour exists from Android 12 on.
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                    Spacer(Modifier.height(12.dp))
                    // The whole row toggles, text included, as "Connect automatically".
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.toggleable(
                            value = dynamicColor,
                            role = Role.Switch,
                            onValueChange = {
                                dynamicColor = it
                                prefs.edit { putBoolean(PREF_DYNAMIC_COLOR, it) }
                            }
                        )
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(stringResource(R.string.settings_dynamic_color), style = MaterialTheme.typography.titleMedium)
                            Text(
                                if (dynamicColor) styleOptions.first { it.first == colorStyle }.second else stringResource(R.string.settings_dynamic_color_off),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        Switch(checked = dynamicColor, onCheckedChange = null, thumbContent = checkThumb(dynamicColor))
                    }
                    // Opens top to bottom only: the default expandIn also grew the
                    // width, so the styles rolled out left to right and down.
                    androidx.compose.animation.AnimatedVisibility(
                        visible = dynamicColor,
                        enter = androidx.compose.animation.fadeIn(MaterialTheme.motionScheme.defaultEffectsSpec()) +
                            androidx.compose.animation.expandVertically(
                                MotionScheme.standard().defaultSpatialSpec(),
                                expandFrom = Alignment.Top
                            ),
                        exit = androidx.compose.animation.fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()) +
                            androidx.compose.animation.shrinkVertically(
                                MotionScheme.standard().defaultSpatialSpec(),
                                shrinkTowards = Alignment.Top
                            )
                    ) {
                        Column {
                            Spacer(Modifier.height(12.dp))
                            Text(
                                stringResource(R.string.settings_color_intensity),
                                style = MaterialTheme.typography.labelLarge,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(Modifier.height(8.dp))
                            ButtonGroup(
                                overflowIndicator = { ButtonGroupDefaults.OverflowIndicator(it) },
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween)
                            ) {
                                styleOptions.forEachIndexed { index, (value, label) ->
                                    val select = {
                                        colorStyle = value
                                        prefs.edit { putString(PREF_COLOR_STYLE, value.key) }
                                    }
                                    customItem(
                                        buttonGroupContent = {
                                            val interaction = remember { MutableInteractionSource() }
                                            ToggleButton(
                                                checked = colorStyle == value,
                                                onCheckedChange = { select() },
                                                shapes = when (index) {
                                                    0 -> ButtonGroupDefaults.connectedLeadingButtonShapes()
                                                    styleOptions.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes()
                                                    else -> ButtonGroupDefaults.connectedMiddleButtonShapes()
                                                },
                                                colors = ToggleButtonDefaults.colors(
                                                    containerColor = MaterialTheme.colorScheme.secondaryContainer,
                                                    contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
                                                    checkedContainerColor = MaterialTheme.colorScheme.primary,
                                                    checkedContentColor = MaterialTheme.colorScheme.onPrimary
                                                ),
                                                contentPadding = PaddingValues(horizontal = 4.dp),
                                                interactionSource = interaction,
                                                modifier = Modifier
                                                    .weight(1f)
                                                    .animateWidth(interaction)
                                                    .semantics { role = Role.RadioButton }
                                            ) {
                                                Text(label, maxLines = 1, style = MaterialTheme.typography.labelLarge, autoSize = OptionLabelSize)
                                            }
                                        },
                                        menuContent = { menu ->
                                            DropdownMenuItem(text = { Text(label) }, onClick = { menu.dismiss(); select() })
                                        }
                                    )
                                }
                            }
                        }
                    }
                    }
                }
            }


            // Download folder section
            Spacer(modifier = Modifier.height(12.dp))
            run {
                val defaultFolder = android.os.Environment.getExternalStoragePublicDirectory(
                    android.os.Environment.DIRECTORY_DOWNLOADS
                ).absolutePath + "/AirBridge"
                var downloadFolder by remember {
                    mutableStateOf(prefs.getString("download_folder", defaultFolder) ?: defaultFolder)
                }
                val folderPicker = rememberLauncherForActivityResult(
                    ActivityResultContracts.OpenDocumentTree()
                ) { uri ->
                    if (uri != null) {
                        val path = StorageAccess.folderPath(uri)
                        if (path == null) {
                            Toast.makeText(context, R.string.settings_download_folder_unsupported, Toast.LENGTH_LONG).show()
                        } else {
                            downloadFolder = path
                            prefs.edit { putString("download_folder", path) }
                        }
                    }
                }
                PageCard(
                    onClick = { folderPicker.launch(null) },
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    CardHeader(stringResource(R.string.settings_download_folder))
                    ListItem(
                        contentPadding = CardRowPadding,
                        verticalAlignment = Alignment.CenterVertically,
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        content = {
                            Text(
                                text = readablePath(downloadFolder, stringResource(R.string.settings_storage_internal)),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        },
                        supportingContent = {
                            Text(stringResource(R.string.settings_download_folder_desc))
                        },
                        trailingContent = {
                            Icon(
                                Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        },
                    )
                }
            }


            // Connection section
            Spacer(modifier = Modifier.height(12.dp))
            PageCard(modifier = Modifier.fillMaxWidth()) {
                CardHeader(stringResource(R.string.settings_connection))
                ListItem(
                    contentPadding = CardRowPadding,
                    verticalAlignment = Alignment.CenterVertically,
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    content = { Text(stringResource(R.string.settings_auto_connect)) },
                    supportingContent = { Text(stringResource(R.string.settings_auto_connect_desc)) },
                    trailingContent = {
                        Switch(checked = autoConnect, onCheckedChange = null, thumbContent = checkThumb(autoConnect))
                    },
                    modifier = Modifier.toggleable(
                        value = autoConnect,
                        role = Role.Switch,
                        onValueChange = {
                            autoConnect = it
                            prefs.edit { putBoolean("auto_connect", it) }
                        }
                    )
                )
            }

            Spacer(modifier = Modifier.height(12.dp))
            PageCard(modifier = Modifier.fillMaxWidth()) {
                CardHeader(stringResource(R.string.settings_headphones))
                ListItem(
                    contentPadding = CardRowPadding,
                    verticalAlignment = Alignment.CenterVertically,
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    content = { Text(stringResource(R.string.settings_headphone_handoff)) },
                    supportingContent = { Text(stringResource(R.string.settings_headphone_handoff_desc)) },
                    trailingContent = {
                        Switch(checked = headphoneHandoff, onCheckedChange = null, thumbContent = checkThumb(headphoneHandoff))
                    },
                    modifier = Modifier.toggleable(
                        value = headphoneHandoff,
                        role = Role.Switch,
                        onValueChange = {
                            headphoneHandoff = it
                            prefs.edit { putBoolean("headphone_handoff_enabled", it) }
                            ContextCompat.startForegroundService(
                                context,
                                Intent(context, AirbridgeService::class.java)
                                    .setAction(AirbridgeService.ACTION_HEADPHONE_REFRESH)
                            )
                        }
                    )
                )
                if (headphoneHandoff) {
                    ListItem(
                        contentPadding = CardRowPadding,
                        verticalAlignment = Alignment.CenterVertically,
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        content = { Text(stringResource(R.string.settings_headphone_device)) },
                        supportingContent = {
                            Text(headphoneName ?: stringResource(R.string.settings_headphone_device_none))
                        },
                        modifier = Modifier.clickable {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                                ContextCompat.checkSelfPermission(
                                    context, Manifest.permission.BLUETOOTH_CONNECT
                                ) != PackageManager.PERMISSION_GRANTED
                            ) {
                                btPermissionLauncher.launch(Manifest.permission.BLUETOOTH_CONNECT)
                            } else {
                                showHeadphonePicker = true
                            }
                        }
                    )
                    ListItem(
                        contentPadding = CardRowPadding,
                        verticalAlignment = Alignment.CenterVertically,
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        content = { Text(stringResource(R.string.settings_headphone_auto)) },
                        supportingContent = { Text(stringResource(R.string.settings_headphone_auto_desc)) },
                        trailingContent = {
                            Switch(checked = headphoneAutoSwitch, onCheckedChange = null, thumbContent = checkThumb(headphoneAutoSwitch))
                        },
                        modifier = Modifier.toggleable(
                            value = headphoneAutoSwitch,
                            role = Role.Switch,
                            onValueChange = {
                                headphoneAutoSwitch = it
                                prefs.edit { putBoolean("headphone_auto_switch", it) }
                                ContextCompat.startForegroundService(
                                    context,
                                    Intent(context, AirbridgeService::class.java)
                                        .setAction(AirbridgeService.ACTION_HEADPHONE_REFRESH)
                                )
                            }
                        )
                    )
                }
            }

            if (showHeadphonePicker) {
                val devices = remember { HeadphoneManager(context).bondedAudioDevices() }
                AlertDialog(
                    onDismissRequest = { showHeadphonePicker = false },
                    title = { Text(stringResource(R.string.settings_headphone_device)) },
                    text = {
                        if (devices.isEmpty()) {
                            Text(stringResource(R.string.settings_headphone_permission))
                        } else {
                            Column {
                                devices.forEach { device ->
                                    ListItem(
                                        contentPadding = CardRowPadding,
                                        verticalAlignment = Alignment.CenterVertically,
                                        content = { Text(device.name) },
                                        supportingContent = { Text(device.address) },
                                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                                        modifier = Modifier.clickable {
                                            prefs.edit {
                                                putString("headphone_address", device.address)
                                                putString("headphone_name", device.name)
                                            }
                                            headphoneName = device.name
                                            showHeadphonePicker = false
                                            ContextCompat.startForegroundService(
                                                context,
                                                Intent(context, AirbridgeService::class.java)
                                                    .setAction(AirbridgeService.ACTION_HEADPHONE_REFRESH)
                                            )
                                        }
                                    )
                                }
                            }
                        }
                    },
                    confirmButton = {
                        TextButton(onClick = { showHeadphonePicker = false }) {
                            Text(stringResource(android.R.string.cancel))
                        }
                    }
                )
            }


            // Diagnostics section — builds the report off the main thread and
            // hands the file to the system share sheet; nothing is uploaded.
            if (diagnosticsUnlocked) {
            Spacer(modifier = Modifier.height(12.dp))
            val exportScope = rememberCoroutineScope()
            val exportFailedMessage = stringResource(R.string.settings_export_diagnostics_failed)
            val exportReport: () -> Unit = {
                        exportScope.launch {
                            val intent = withContext(Dispatchers.IO) {
                                runCatching {
                                    val file = DiagnosticReportExporter.export(context)
                                    DiagnosticReportExporter.shareIntent(context, file)
                                }.getOrNull()
                            }
                            if (intent != null) {
                                context.startActivity(intent)
                            } else {
                                Toast.makeText(context, exportFailedMessage, Toast.LENGTH_SHORT).show()
                            }
                        }
                    }
            PageCard(modifier = Modifier.fillMaxWidth()) {
                CardHeader(stringResource(R.string.settings_diagnostics))
                ListItem(
                    contentPadding = CardRowPadding,
                    verticalAlignment = Alignment.CenterVertically,
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable { exportReport() },
                    content = { Text(stringResource(R.string.settings_export_diagnostics)) },
                    supportingContent = { Text(stringResource(R.string.settings_export_diagnostics_desc)) },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                )
                ListItem(
                    contentPadding = CardRowPadding,
                    verticalAlignment = Alignment.CenterVertically,
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable {
                        prefs.edit { putBoolean(DIAGNOSTICS_UNLOCKED_KEY, false) }
                    },
                    content = { Text(stringResource(R.string.settings_hide_diagnostics)) },
                    supportingContent = { Text(stringResource(R.string.settings_hide_diagnostics_desc)) },
                )
            }

            }

            // About: update check and the About screen in one card.
            Spacer(modifier = Modifier.height(12.dp))
            var checkUpdateTrigger by remember { mutableStateOf(false) }
            PageCard(modifier = Modifier.fillMaxWidth()) {
                CardHeader(stringResource(R.string.nav_about))
                // Manual check only, never on a schedule.
                val updatesAvailable = com.airbridge.update.UpdateChecker.IS_AVAILABLE
                // Hidden, not greyed out, while the update server is offline.
                if (updatesAvailable) ListItem(
                    contentPadding = CardRowPadding,
                    verticalAlignment = Alignment.CenterVertically,
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = if (updatesAvailable) Modifier.clickable { checkUpdateTrigger = true } else Modifier.alpha(0.38f),
                    content = { Text(stringResource(R.string.update_check)) },
                    supportingContent = if (updatesAvailable) null else {
                        { Text(stringResource(R.string.update_unavailable)) }
                    },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                )
                ListItem(
                    contentPadding = CardRowPadding,
                    verticalAlignment = Alignment.CenterVertically,
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable { onOpenAbout() },
                    content = { Text(stringResource(R.string.about_row_title)) },
                    supportingContent = { Text(stringResource(R.string.about_open_source)) },
                    trailingContent = {
                        Icon(
                            Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    },
                )
            }
            com.airbridge.update.UpdateFlowHost(
                trigger = checkUpdateTrigger,
                onDone = { checkUpdateTrigger = false }
            )

        Spacer(modifier = Modifier.height(32.dp))
    }
}

@Composable
private fun PairedDeviceCard(
    deviceName: String,
    subtitle: String,
    wallpaper: androidx.compose.ui.graphics.ImageBitmap?,
    isConnected: Boolean,
    onRemove: () -> Unit,
) {
    var showConfirm by remember { mutableStateOf(false) }
    val statusLabel = stringResource(if (isConnected) R.string.pairing_connected else R.string.pairing_status_paired)

    // Removing is a swipe towards the start: the row slides off a red strip
    // with a bin, then the confirmation asks; cancelling slides it back.
    val swipe = rememberSwipeToDismissBoxState()
    LaunchedEffect(showConfirm) { if (!showConfirm) swipe.reset() }
    // A tick as the swipe crosses the threshold (the bin grows): the stock
    // gesture-threshold haptic going in, a lighter segment tick backing out.
    val haptic = androidx.compose.ui.platform.LocalHapticFeedback.current
    var lastTarget by remember { mutableStateOf(swipe.targetValue) }
    LaunchedEffect(swipe.targetValue) {
        val armed = swipe.targetValue == SwipeToDismissBoxValue.EndToStart
        if (swipe.targetValue != lastTarget) {
            haptic.performHapticFeedback(
                if (armed) androidx.compose.ui.hapticfeedback.HapticFeedbackType.GestureThresholdActivate
                else androidx.compose.ui.hapticfeedback.HapticFeedbackType.SegmentTick
            )
        }
        lastTarget = swipe.targetValue
    }
    val removeLabel = stringResource(R.string.pairing_remove)

    // The paired Mac the way Home shows it: its wallpaper cut into the link
    // shape (Cookie9Sided while connected, a circle otherwise) with a status
    // dot, the name and its hardware, using the full width of the card.
    PageCard(modifier = Modifier.fillMaxWidth()) {
      SwipeToDismissBox(
        state = swipe,
        enableDismissFromStartToEnd = false,
        onDismiss = { showConfirm = true },
        backgroundContent = {
            val grow by animateFloatAsState(
                if (swipe.targetValue == SwipeToDismissBoxValue.EndToStart) 1.2f else 0.8f,
                MaterialTheme.motionScheme.fastSpatialSpec(),
                label = "binScale"
            )
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(MaterialTheme.colorScheme.errorContainer)
                    .padding(end = 28.dp),
                contentAlignment = Alignment.CenterEnd
            ) {
                Icon(
                    Icons.Rounded.DeleteOutline,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onErrorContainer,
                    modifier = Modifier.graphicsLayer { scaleX = grow; scaleY = grow }
                )
            }
        }
      ) {
        // Magnet, as in predictive back: past the threshold (the tick and the
        // big bin) the card is pulled a further 32 dp towards the edge on the
        // expressive spring; back under the threshold it returns to the finger.
        val magnet by animateFloatAsState(
            if (swipe.targetValue == SwipeToDismissBoxValue.EndToStart) 1f else 0f,
            MaterialTheme.motionScheme.fastSpatialSpec(),
            label = "removeMagnet"
        )
        Row(
            modifier = Modifier
                .graphicsLayer { translationX = -magnet * 32.dp.toPx() }
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.cardContainer)
                .semantics {
                    // The swipe has no TalkBack equivalent, so offer it as an action.
                    customActions = listOf(CustomAccessibilityAction(removeLabel) { showConfirm = true; true })
                }
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            // The same picture as Home's Mac card: the wallpaper in the link
            // shape with the green dot in the cookie's valley.
            Box(modifier = Modifier.semantics { contentDescription = statusLabel }) {
                com.airbridge.ui.home.MacPicture(
                    wallpaperBase64 = null,
                    state = if (isConnected) com.airbridge.ui.home.MacLinkState.Connected else com.airbridge.ui.home.MacLinkState.Offline,
                    size = 64.dp,
                    bitmap = wallpaper
                )
            }
            Spacer(Modifier.width(16.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = deviceName,
                    style = MaterialTheme.typography.titleLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                if (subtitle.isNotBlank()) {
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
      }
    }

    if (showConfirm) {
        AlertDialog(
            onDismissRequest = { showConfirm = false },
            title = { Text(stringResource(R.string.pairing_remove)) },
            text = { Text(stringResource(R.string.pairing_remove_confirm, deviceName)) },
            confirmButton = {
                TextButton(onClick = {
                    showConfirm = false
                    onRemove()
                }) {
                    Text(
                        text = stringResource(R.string.pairing_remove),
                        color = MaterialTheme.colorScheme.error
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = { showConfirm = false }) {
                    Text(stringResource(R.string.send_confirm_cancel))
                }
            }
        )
    }
}

@Composable
private fun PairMacRow(label: String, modifier: Modifier = Modifier) {
    ListItem(
        contentPadding = CardRowPadding,
        verticalAlignment = Alignment.CenterVertically,
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = modifier,
        content = { Text(label) },
        trailingContent = {
            Icon(
                Icons.Rounded.QrCodeScanner,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant
            )
        },
    )
}

const val DIAGNOSTICS_UNLOCKED_KEY = "diagnostics_unlocked"

/** Settings entry for the permissions page, with a one-line state of the essential ones. */
@Composable
private fun PermissionsRow(onClick: () -> Unit) {
    val missing = rememberMissingEssentialPermissions()
    PageCard(onClick = onClick, modifier = Modifier.fillMaxWidth()) {
        ListItem(
            contentPadding = CardRowPadding,
            verticalAlignment = Alignment.CenterVertically,
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            content = { Text(stringResource(R.string.settings_permissions)) },
            supportingContent = {
                Text(
                    if (missing == 0) stringResource(R.string.settings_permissions_all)
                    else pluralStringResource(R.plurals.settings_permissions_missing, missing, missing)
                )
            },
            trailingContent = {
                Icon(
                    Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                )
            },
        )
    }
}

/** "/storage/emulated/0/Download/AirBridge" as "Internal storage › Download › AirBridge". */
private fun readablePath(path: String, internalLabel: String): String {
    val root = "/storage/emulated/0"
    val rest = if (path.startsWith(root)) path.removePrefix(root) else return path
    val parts = rest.split('/').filter { it.isNotEmpty() }
    return (listOf(internalLabel) + parts).joinToString(" › ")
}
