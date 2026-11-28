package com.airbridge.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DesktopWindows
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.airbridge.R
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material3.Card
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import com.airbridge.ui.components.morphClip
import com.airbridge.ui.components.rememberMorph

@Composable
fun ScreenShareScreen(bottomClearance: Dp = 88.dp, topInset: Dp = 0.dp) {
    val mirror = rememberMirrorLauncher()
    val ready = mirror.ready
    fun launch(mode: Int) = mirror.launch(mode)

    // Two modes, one feature card each: title, detail, go shape.
    // bottomClearance keeps the content clear of the floating FAB.
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(start = 16.dp, end = 16.dp, top = topInset + 16.dp, bottom = bottomClearance),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        if (ready) {
            ModeCard(
                title = stringResource(R.string.screen_sharing_show_mac),
                subtitle = stringResource(R.string.screen_sharing_show_mac_desc),
                onClick = { launch(0) }
            )
            ModeCard(
                title = stringResource(R.string.screen_sharing_second_display),
                subtitle = stringResource(R.string.screen_sharing_second_display_desc),
                onClick = { launch(1) }
            )
        } else {
            NotConnected(modifier = Modifier.weight(1f))
        }
    }
}

/**
 * One display mode as a feature card: the title and the detail, and on the right a large go shape with an arrow. The whole card is
 * the one target; pressing it morphs the go shape (Cookie9Sided into
 * Cookie4Sided, a quarter turn of its scallops) on the expressive spring; the
 * arrow stays put, so the press reads as "go" before the screen opens.
 */
@Composable
private fun ModeCard(title: String, subtitle: String, onClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    Card(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = pageCardColors(),
        interactionSource = interaction
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(20.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurface)
                Spacer(Modifier.size(4.dp))
                Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Spacer(Modifier.width(16.dp))
            GoShape(pressed)
        }
    }
}

/** The large morphing go button of a mode card; it follows the card's press. */
@Composable
private fun GoShape(pressed: Boolean) {
    val morph = rememberMorph(MaterialShapes.Cookie9Sided, MaterialShapes.Cookie4Sided)
    val progress = remember { Animatable(0f) }
    val press = MaterialTheme.motionScheme.fastSpatialSpec<Float>()
    val release = MaterialTheme.motionScheme.defaultSpatialSpec<Float>()
    LaunchedEffect(pressed) { progress.animateTo(if (pressed) 1f else 0f, if (pressed) press else release) }
    Box(
        modifier = Modifier
            .size(88.dp)
            .morphClip(morph, { progress.value }, { progress.value * 20f })
            .background(MaterialTheme.colorScheme.primary),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            Icons.AutoMirrored.Rounded.ArrowForward,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onPrimary,
            modifier = Modifier.size(36.dp)
        )
    }
}

@Composable
private fun NotConnected(modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(
            modifier = Modifier
                .size(72.dp)
                .clip(MaterialShapes.Flower.toShape())
                .background(MaterialTheme.colorScheme.surfaceContainerHighest),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                Icons.Rounded.DesktopWindows,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(36.dp)
            )
        }
        Spacer(Modifier.size(16.dp))
        Text(
            stringResource(R.string.screen_sharing_connect_first),
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center
        )
    }
}
