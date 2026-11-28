package com.airbridge.ui

import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.material3.Card
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier

/**
 * The stock [Card] as it sits on a page in this app: the stock shape and
 * the page's card colour (see [pageCardColors]). A pass-through of two theme
 * tokens, nothing more; everything else is the Material card.
 */
@Composable
fun PageCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Card(
        modifier = modifier,
        shape = androidx.compose.foundation.shape.RoundedCornerShape(CardCorner),
        colors = pageCardColors(),
        border = CardRim,
        content = content,
    )
}

/** Clickable [PageCard]; same parameters as the clickable [Card]. */
@Composable
fun PageCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    Card(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        shape = androidx.compose.foundation.shape.RoundedCornerShape(CardCorner),
        colors = pageCardColors(),
        border = CardRim,
        content = content,
    )
}

/** Row padding inside cards: the 16 dp card edge (as on Home) and 12 dp between rows. */
val CardRowPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 16.dp, vertical = 12.dp)

/** Switch thumb with a check while on, the Material 3 Expressive switch. */
fun checkThumb(checked: Boolean): (@Composable () -> Unit)? = if (checked) {
    {
        // In the track's colour (primary), the contrast pair of the checked
        // thumb (onPrimary) in every scheme; the stock onPrimaryContainer came
        // out dark on the dark thumb with the Faithful style.
        androidx.compose.material3.Icon(
            Icons.Rounded.Check,
            contentDescription = null,
            tint = androidx.compose.material3.MaterialTheme.colorScheme.primary,
            modifier = androidx.compose.ui.Modifier.size(androidx.compose.material3.SwitchDefaults.IconSize)
        )
    }
} else null

/**
 * Divider for rows inside a card. The stock outlineVariant line read too loud
 * on the white light-mode card and on the dark one, so it is drawn at 40 %.
 */
@Composable
fun CardDivider(modifier: Modifier = Modifier) {
    HorizontalDivider(
        modifier = modifier,
        color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.4f)
    )
}
