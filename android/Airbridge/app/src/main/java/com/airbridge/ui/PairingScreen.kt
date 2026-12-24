package com.airbridge.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.PriorityHigh
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.airbridge.R
import com.airbridge.pairing.PairingState
import com.airbridge.service.AirbridgeService

/** What becomes of a scanned QR code: under way, paired once the Mac has accepted, or why not. */
@Composable
fun PairingScreen(
    onScanAgain: () -> Unit,
    onClose: () -> Unit
) {
    val state by AirbridgeService.pairingState.collectAsState()

    Scaffold(
        containerColor = MaterialTheme.colorScheme.pageBackground,
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 32.dp, vertical = 24.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            when (val current = state) {
                // The process was restarted under this screen: nothing to report.
                PairingState.Idle -> LaunchedEffect(Unit) { onClose() }

                PairingState.InProgress -> {
                    Badge(MaterialShapes.Cookie12Sided.toShape(), MaterialTheme.colorScheme.primaryContainer) {
                        LoadingIndicator(
                            modifier = Modifier.size(72.dp),
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                    Message(
                        title = stringResource(R.string.pairing_in_progress),
                        text = stringResource(R.string.pairing_in_progress_desc)
                    )
                }

                is PairingState.Paired -> {
                    val scale = remember { Animatable(0f) }
                    val spring = MaterialTheme.motionScheme.fastSpatialSpec<Float>()
                    LaunchedEffect(Unit) { scale.animateTo(1f, spring) }
                    Badge(
                        MaterialShapes.Sunny.toShape(),
                        MaterialTheme.colorScheme.primaryContainer,
                        Modifier.scale(scale.value)
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Check,
                            contentDescription = null,
                            modifier = Modifier.size(64.dp),
                            tint = MaterialTheme.colorScheme.primary
                        )
                    }
                    Message(
                        title = stringResource(R.string.pairing_success_title),
                        text = stringResource(R.string.pairing_success_desc, current.deviceName)
                    )
                    Spacer(modifier = Modifier.height(48.dp))
                    WideButton(stringResource(R.string.pairing_success_continue), onClose)
                }

                is PairingState.Failed -> {
                    Badge(MaterialShapes.Cookie12Sided.toShape(), MaterialTheme.colorScheme.errorContainer) {
                        Icon(
                            imageVector = Icons.Rounded.PriorityHigh,
                            contentDescription = null,
                            modifier = Modifier.size(64.dp),
                            tint = MaterialTheme.colorScheme.onErrorContainer
                        )
                    }
                    Message(
                        title = stringResource(R.string.pairing_failed_title),
                        text = stringResource(current.reason.message)
                    )
                    Spacer(modifier = Modifier.height(48.dp))
                    WideButton(stringResource(R.string.pairing_scan_again), onScanAgain)
                    Spacer(modifier = Modifier.height(8.dp))
                    TextButton(onClick = onClose) { Text(stringResource(R.string.pairing_close)) }
                }
            }
        }
    }
}

@Composable
private fun Badge(shape: Shape, color: Color, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Box(
        modifier = modifier
            .size(140.dp)
            .clip(shape)
            .background(color),
        contentAlignment = Alignment.Center
    ) { content() }
}

@Composable
private fun Message(title: String, text: String) {
    Spacer(modifier = Modifier.height(32.dp))
    Text(
        text = title,
        style = MaterialTheme.typography.displaySmallEmphasized,
        color = MaterialTheme.colorScheme.onSurface,
        textAlign = TextAlign.Center,
    )
    Spacer(modifier = Modifier.height(8.dp))
    Text(
        text = text,
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center
    )
}

@Composable
private fun WideButton(label: String, onClick: () -> Unit) {
    Button(
        onClick = onClick,
        modifier = Modifier
            .fillMaxWidth()
            .height(56.dp)
    ) {
        Text(text = label, style = MaterialTheme.typography.labelLarge)
    }
}
