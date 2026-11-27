package com.airbridge.ui.theme

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import com.airbridge.R

/*
 * Google Sans Flex (SIL OFL 1.1, res/raw/ofl.txt), one bundled variable file.
 * The app uses it at normal width and plain terminals, the way Google's own
 * apps set Google Sans; only the optical size differs between large type
 * (headings, big numbers) and reading text. Discrete instances only.
 */
private fun gsf(weight: Int, opsz: Float) = Font(
    R.font.google_sans_flex,
    FontWeight(weight),
    variationSettings = FontVariation.Settings(
        FontVariation.weight(weight),
        FontVariation.Setting("opsz", opsz),
    ),
)

/** Display, headline and title styles: large optical size. */
private val GsfLarge = FontFamily(gsf(400, 36f), gsf(500, 36f), gsf(600, 36f), gsf(700, 36f))

/** Body and label styles: text optical size. */
private val GsfText = FontFamily(gsf(400, 18f), gsf(500, 18f), gsf(600, 18f), gsf(700, 18f))

/** Tabular figures for any number that changes, so digits do not shift sideways. */
fun TextStyle.tabular(): TextStyle = copy(fontFeatureSettings = "tnum")

private val base = Typography()

private fun TextStyle.large() = copy(fontFamily = GsfLarge)
private fun TextStyle.text() = copy(fontFamily = GsfText)

/** The stock Material 3 Expressive type scale (sizes, weights, emphasized styles) on Google Sans Flex. */
val AirbridgeTypography = Typography(
    displayLarge = base.displayLarge.large(),
    displayMedium = base.displayMedium.large(),
    displaySmall = base.displaySmall.large(),
    headlineLarge = base.headlineLarge.large(),
    headlineMedium = base.headlineMedium.large(),
    headlineSmall = base.headlineSmall.large(),
    titleLarge = base.titleLarge.large(),
    titleMedium = base.titleMedium.large(),
    titleSmall = base.titleSmall.large(),
    bodyLarge = base.bodyLarge.text(),
    bodyMedium = base.bodyMedium.text(),
    bodySmall = base.bodySmall.text(),
    labelLarge = base.labelLarge.text(),
    labelMedium = base.labelMedium.text(),
    labelSmall = base.labelSmall.text(),
    displayLargeEmphasized = base.displayLargeEmphasized.large(),
    displayMediumEmphasized = base.displayMediumEmphasized.large(),
    displaySmallEmphasized = base.displaySmallEmphasized.large(),
    headlineLargeEmphasized = base.headlineLargeEmphasized.large(),
    headlineMediumEmphasized = base.headlineMediumEmphasized.large(),
    headlineSmallEmphasized = base.headlineSmallEmphasized.large(),
    titleLargeEmphasized = base.titleLargeEmphasized.large(),
    titleMediumEmphasized = base.titleMediumEmphasized.large(),
    titleSmallEmphasized = base.titleSmallEmphasized.large(),
    bodyLargeEmphasized = base.bodyLargeEmphasized.text(),
    bodyMediumEmphasized = base.bodyMediumEmphasized.text(),
    bodySmallEmphasized = base.bodySmallEmphasized.text(),
    labelLargeEmphasized = base.labelLargeEmphasized.text(),
    labelMediumEmphasized = base.labelMediumEmphasized.text(),
    labelSmallEmphasized = base.labelSmallEmphasized.text(),
)
