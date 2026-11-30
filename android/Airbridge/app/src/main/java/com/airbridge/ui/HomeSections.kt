package com.airbridge.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.automirrored.rounded.ScreenShare
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.DocumentScanner
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material3.FilledTonalIconToggleButton
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.TooltipAnchorPosition
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.rememberTooltipState
import androidx.compose.material.icons.automirrored.rounded.AddToHomeScreen
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Icon
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.foundation.Canvas
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.StartOffset
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.airbridge.R
import com.airbridge.service.ActivityItem
import com.airbridge.service.HandoffPhase
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

/** The one card heading style, Home and Settings alike: the stock titleMediumEmphasized. */
val CardHeadingStyle: androidx.compose.ui.text.TextStyle
    @Composable get() = MaterialTheme.typography.titleMediumEmphasized

/**
 * Header block of a card that is its whole section: [CardHeadingStyle] on the card's
 * own content inset, so the title belongs to the card rather than the page.
 */
@Composable
fun CardHeader(text: String) {
    Text(
        text,
        // Cards are 16 dp in from the sides and 12 dp from top and bottom; the
        // first row's 12 dp is the gap under it.
        style = CardHeadingStyle,
        color = MaterialTheme.colorScheme.onSurface,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp)
    )
}

// ── Quick actions ──────────────────────────────────────────────────────────

// ── Clipboard ──────────────────────────────────────────────────────────────

// ── Headphones ─────────────────────────────────────────────────────────────

private enum class TakeoverState { IDLE, IN_PROGRESS, SUCCESS }

/**
 * Shown while the Mac reports the selected headphones on its side: which
 * headphones, where they play, and one button to bring them to this phone.
 *
 * Choreography, one event at a time:
 * - Appear / disappear: the card's height and opacity move together on the
 *   standard (non-bouncy) spatial spring; the content rides along with it.
 * - Tap: the button morphs to its checked shape and colour while its glyph
 *   crossfades to the loader; the status line changes in the same frame.
 * - Done: the loader becomes a check, the status says where the headphones
 *   went, the card holds for a beat and then collapses.
 * The card stays on screen from the tap until that collapse, even though the
 * Mac stops reporting the headphones as soon as it releases them.
 */
@OptIn(ExperimentalMaterial3Api::class) // TooltipBox and its position provider
@Composable
fun HeadphonesCard(viewModel: MainViewModel, modifier: Modifier = Modifier) {
    val macHeadphoneState by viewModel.macHeadphoneState.collectAsState()
    val handoffPhase by viewModel.headphoneHandoffPhase.collectAsState()
    var previousPhase by remember { mutableStateOf(handoffPhase) }
    var showSuccess by remember { mutableStateOf(false) }
    LaunchedEffect(handoffPhase) {
        val finishedMove = previousPhase == HandoffPhase.IN_PROGRESS && handoffPhase == HandoffPhase.IDLE
        previousPhase = handoffPhase
        // A lost connection also resets the phase to IDLE, but clears the Mac's
        // report first: that is not a success.
        if (finishedMove && viewModel.macHeadphoneState.value != null) {
            showSuccess = true
            try {
                delay(1_400)
                // Collapse straight from the check once the Mac's report agrees;
                // capped so the card can never hang on.
                withTimeoutOrNull(3_000) { viewModel.macHeadphoneState.first { it?.connected != true } }
            } finally {
                showSuccess = false
            }
        }
    }
    // The last name the Mac sent, so the title does not fall back to the
    // generic label while the card is collapsing after the move.
    var lastName by remember { mutableStateOf<String?>(null) }
    macHeadphoneState?.name?.ifBlank { null }?.let { lastName = it }

    val state = when {
        showSuccess -> TakeoverState.SUCCESS
        handoffPhase == HandoffPhase.IN_PROGRESS -> TakeoverState.IN_PROGRESS
        else -> TakeoverState.IDLE
    }
    val visible = macHeadphoneState?.connected == true || handoffPhase != HandoffPhase.IDLE || showSuccess

    // Size changes use the standard scheme: an expressive spring overshoots the
    // card's height, clipping its content and bouncing everything below it.
    val standard = MotionScheme.standard()
    val cardSize = standard.defaultSpatialSpec<IntSize>()
    val fadeInSpec = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
    val fadeOutSpec = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
    // Small glyphs may bounce: at 20 dp a little overshoot reads as alive.
    val glyphScale = MaterialTheme.motionScheme.fastSpatialSpec<Float>()

    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(fadeInSpec) + expandVertically(cardSize, expandFrom = Alignment.Top),
        exit = fadeOut(fadeOutSpec) + shrinkVertically(cardSize, shrinkTowards = Alignment.Top),
        modifier = modifier
    ) {
        Column(modifier = Modifier.fillMaxWidth().padding(top = 12.dp)) {
            PageCard(modifier = Modifier.fillMaxWidth()) {
                CardHeader(stringResource(R.string.home_section_headphones))
                // Sound playing on the Mac: the headphone glyph gives way to Atol's
                // equalizer bars; back to the glyph when it goes quiet or the move starts.
                val playing = macHeadphoneState?.audioActive == true && state == TakeoverState.IDLE
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(
                        modifier = Modifier.size(40.dp).background(MaterialTheme.colorScheme.secondaryContainer, CircleShape),
                        contentAlignment = Alignment.Center
                    ) {
                        // One slot, both always there: the glyph and the bars cross-fade
                        // instead of swapping. Sound starts: the glyph shrinks away while
                        // the bars rise from dots. Sound stops: the bars fade out at once
                        // (frozen mid-move) while the glyph pops back in.
                        val barsAlpha by animateFloatAsState(
                            if (playing) 1f else 0f,
                            if (playing) tween(durationMillis = 200) else fadeOutSpec,
                            label = "barsAlpha"
                        )
                        val glyphAlpha by animateFloatAsState(
                            if (playing) 0f else 1f,
                            if (playing) tween(durationMillis = 200) else fadeInSpec,
                            label = "glyphAlpha"
                        )
                        val glyphSize by animateFloatAsState(
                            if (playing) 0.7f else 1f,
                            if (playing) tween(200) else glyphScale,
                            label = "glyphScale"
                        )
                        if (barsAlpha > 0f) {
                            EqualizerBars(
                                playing = playing,
                                color = MaterialTheme.colorScheme.onSecondaryContainer,
                                modifier = Modifier.height(16.dp).graphicsLayer { alpha = barsAlpha }
                            )
                        }
                        if (glyphAlpha > 0f) {
                            Icon(
                                Icons.Rounded.Headphones,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSecondaryContainer,
                                modifier = Modifier.size(20.dp).graphicsLayer {
                                    alpha = glyphAlpha
                                    scaleX = glyphSize
                                    scaleY = glyphSize
                                }
                            )
                        }
                    }
                    Spacer(Modifier.width(16.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            lastName ?: stringResource(R.string.settings_headphone_device),
                            style = MaterialTheme.typography.bodyLarge,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        // Status line crossfades in place: same slot, same height,
                        // changing together with the button.
                        val statusRes = when {
                            state == TakeoverState.SUCCESS -> R.string.headphones_moved
                            state == TakeoverState.IN_PROGRESS -> R.string.headphones_moving
                            macHeadphoneState?.audioActive == true -> R.string.headphones_on_mac
                            else -> R.string.headphones_connected_mac
                        }
                        AnimatedContent(
                            targetState = statusRes,
                            transitionSpec = { fadeIn(fadeInSpec) togetherWith fadeOut(fadeOutSpec) using SizeTransform(clip = false) },
                            label = "headphoneStatus"
                        ) { res ->
                            Text(
                                stringResource(res),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                    Spacer(Modifier.width(16.dp))
                    // Icon-only, like the clipboard's send button; the label lives in
                    // the tooltip and the content description. A toggle button, so
                    // the move itself is the native Expressive "checked" morph:
                    // round -> rounded square and tonal -> filled, on the tap.
                    // It never turns disabled, which would flash it grey mid-move.
                    val switchLabel = stringResource(R.string.headphones_switch_here)
                    TooltipBox(
                        positionProvider = TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Above),
                        tooltip = { PlainTooltip { Text(switchLabel) } },
                        state = rememberTooltipState()
                    ) {
                        FilledTonalIconToggleButton(
                            checked = state != TakeoverState.IDLE,
                            onCheckedChange = { if (state == TakeoverState.IDLE) viewModel.takeoverHeadphones() },
                            shapes = IconButtonDefaults.toggleableShapes(),
                            modifier = Modifier
                                .size(IconButtonDefaults.mediumContainerSize())
                                .semantics { contentDescription = switchLabel }
                        ) {
                            // Glyph -> loader -> check, in the button's own slot.
                            // The loader arrives with the morph; the check pops in
                            // with a small overshoot as the move lands.
                            AnimatedContent(
                                targetState = state,
                                transitionSpec = {
                                    (fadeIn(fadeInSpec) + scaleIn(glyphScale, initialScale = 0.6f)) togetherWith
                                        fadeOut(fadeOutSpec) using SizeTransform(clip = false)
                                },
                                contentAlignment = Alignment.Center,
                                label = "headphoneTakeover"
                            ) { s ->
                                when (s) {
                                    TakeoverState.SUCCESS -> Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(IconButtonDefaults.mediumIconSize))
                                    TakeoverState.IN_PROGRESS -> LoadingIndicator(modifier = Modifier.size(32.dp), color = LocalContentColor.current)
                                    TakeoverState.IDLE -> Icon(Icons.AutoMirrored.Rounded.AddToHomeScreen, contentDescription = null, modifier = Modifier.size(IconButtonDefaults.mediumIconSize))
                                }
                            }
                        }
                    }
                }
                AnimatedVisibility(
                    visible = handoffPhase == HandoffPhase.FAILED,
                    enter = fadeIn(fadeInSpec) + expandVertically(cardSize),
                    exit = fadeOut(fadeOutSpec) + shrinkVertically(cardSize)
                ) {
                    Text(
                        text = stringResource(R.string.headphone_takeover_failed),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
                    )
                }
            }
        }
    }
}

/**
 * Three equalizer bars, as in Atol's media island: each jumps to a random
 * height at its own pace while sound plays on the Mac. They show that sound
 * is playing, not the sound itself.
 */
@Composable
private fun EqualizerBars(playing: Boolean, color: Color, modifier: Modifier = Modifier) {
    val bars = remember { List(3) { androidx.compose.animation.core.Animatable(0.2f) } }
    bars.forEachIndexed { i, bar ->
        LaunchedEffect(playing) {
            // Stopped: the bars hold where they are while they fade out.
            if (!playing) return@LaunchedEffect
            bar.snapTo(0.2f)
            val random = kotlin.random.Random(i * 7919 + 17)
            while (true) {
                bar.animateTo(0.25f + random.nextFloat() * 0.75f, tween(160 + random.nextInt(220)))
            }
        }
    }
    val barWidth = 3.dp
    val gap = 2.5.dp
    Canvas(modifier.width(barWidth * 3 + gap * 2)) {
        val w = barWidth.toPx()
        val g = gap.toPx()
        bars.forEachIndexed { i, bar ->
            val h = (size.height * bar.value).coerceAtLeast(w)
            drawRoundRect(
                color = color,
                topLeft = androidx.compose.ui.geometry.Offset(i * (w + g), (size.height - h) / 2),
                size = androidx.compose.ui.geometry.Size(w, h),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(w / 2),
            )
        }
    }
}
