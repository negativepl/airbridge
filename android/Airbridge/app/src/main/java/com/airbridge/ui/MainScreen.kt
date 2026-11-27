package com.airbridge.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.DesktopMac
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.LinkOff
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.airbridge.R
import com.airbridge.service.AirbridgeService
import com.airbridge.util.formatTransferSpeed
import androidx.compose.ui.unit.Dp
import kotlinx.coroutines.delay


@Composable
fun MainScreen(
    viewModel: MainViewModel,
    modifier: Modifier = Modifier,
    onScanQr: () -> Unit = {},
    bottomClearance: Dp = 88.dp,
    topInset: Dp = 0.dp,
    onSendFile: () -> Unit = {},
    onSendPhoto: () -> Unit = {},
    onSendClipboard: () -> Unit = {}
) {
    val isConnected by viewModel.isConnected.collectAsState()
    val connectedDeviceName by viewModel.connectedDeviceName.collectAsState()
    val transferProgress by viewModel.transferProgress.collectAsState()
    val transferFileName by viewModel.transferFileName.collectAsState()
    val transferSpeedBps by viewModel.transferSpeedBps.collectAsState()
    val transferEtaSeconds by viewModel.transferEtaSeconds.collectAsState()
    val transferSpeedHistory by viewModel.transferSpeedHistory.collectAsState()
    val stats by viewModel.stats.collectAsState()
    val activity by viewModel.recentActivity.collectAsState()

    val context = LocalContext.current
    val pairedDeviceStore = remember { com.airbridge.security.PairedDeviceStore(context) }
    val pairedDevicesRevision by com.airbridge.security.PairedDeviceStore.revision.collectAsState()
    val hasPairedDevices = remember(pairedDevicesRevision) { pairedDeviceStore.getAll().isNotEmpty() }

    if (!hasPairedDevices) {
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(
                text = stringResource(R.string.pairing_no_devices),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(modifier = Modifier.height(16.dp))
            Button(
                onClick = { onScanQr() }
            ) {
                Text(stringResource(R.string.pairing_add_mac))
            }
        }
    } else {

    val scrollState = rememberScrollState()
    ScrollLimitHaptics(scrollState)
    val pairingIssue by AirbridgeService.pairingIssue.collectAsState()
    val macInfo by AirbridgeService.macInfo.collectAsState()
    val macWallpaper by AirbridgeService.macWallpaper.collectAsState()
    val transferIsSending by viewModel.transferIsSending.collectAsState()
    val transferTotalBytes by viewModel.transferTotalBytes.collectAsState()
    val activeDownloads by viewModel.macDownloadProgress.collectAsState()

    // Live-refresh the Mac stats while connected.
    LaunchedEffect(isConnected) {
        while (isConnected) {
            AirbridgeService.requestMacInfo()
            delay(3000)
        }
    }
    val mac = macInfo
    val linkState = when {
        pairingIssue != null -> com.airbridge.ui.home.MacLinkState.Issue
        isConnected && mac != null -> com.airbridge.ui.home.MacLinkState.Connected
        isConnected -> com.airbridge.ui.home.MacLinkState.Connecting
        else -> com.airbridge.ui.home.MacLinkState.Offline
    }
    val macReady = linkState == com.airbridge.ui.home.MacLinkState.Connected
    val storedName = remember(pairedDevicesRevision) { pairedDeviceStore.getAll().firstOrNull()?.deviceName }

    // topInset: the page runs under the top bar and reserves its height itself.
    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(scrollState)
            .padding(horizontal = 16.dp)
    ) {
        Spacer(modifier = Modifier.height(topInset + 8.dp))

        com.airbridge.ui.home.MacCard(
            state = linkState,
            name = mac?.name ?: connectedDeviceName ?: storedName ?: "Mac",
            info = mac,
            wallpaperBase64 = macWallpaper,
            issueMessage = pairingIssue,
            onDisconnect = { viewModel.disconnect() },
            onReconnect = { viewModel.reconnect() },
            onRepair = onScanQr
        )

        com.airbridge.ui.home.HomeCardVisibility(visible = transferProgress != null) {
            com.airbridge.ui.home.TransferCard(
                fileName = transferFileName,
                sending = transferIsSending,
                progress = transferProgress ?: 0f,
                totalBytes = transferTotalBytes,
                etaSeconds = transferEtaSeconds,
                onCancel = { viewModel.cancelTransfer() }
            )
        }

        com.airbridge.ui.home.SendToMacGroup(
            enabled = macReady,
            onSendFile = onSendFile,
            onSendPhoto = onSendPhoto,
            onSendClipboard = onSendClipboard,
            // Google's scanner; the PDF goes to the Mac as an ordinary file offer.
            onScan = { context.startActivity(com.airbridge.capture.CaptureActivity.intent(context, requestId = "", scan = true)) }
        )

        // Never show numbers from a session that is over.
        com.airbridge.ui.home.HomeCardVisibility(visible = macReady && mac != null) {
            if (mac != null) com.airbridge.ui.home.MacMonitorCard(info = mac)
        }

        HeadphonesCard(viewModel = viewModel)
        ActivityCard(stats, activity, activeDownloads = activeDownloads)

        Spacer(modifier = Modifier.height(bottomClearance))
    }
    } // end else (hasPairedDevices)
}
