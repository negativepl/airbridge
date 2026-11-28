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

/**
 * Display, headline and title styles. Optical size 24, not the display end of
 * the axis: higher values thin the strokes, and next to Google One the large
 * type read light and fragile.
 */
private val GsfLarge = FontFamily(gsf(400, 24f), gsf(500, 24f), gsf(600, 24f), gsf(700, 24f))

/** Body and label styles: text optical size. */
private val GsfText = FontFamily(gsf(400, 18f), gsf(500, 18f), gsf(600, 18f), gsf(700, 18f))

/** Tabular figures for any number that changes, so digits do not shift sideways. */
fun TextStyle.tabular(): TextStyle = copy(fontFeatureSettings = "tnum")

private val base = Typography()

private fun TextStyle.large() = copy(fontFamily = GsfLarge)

/**
 * Headings at medium weight, as Google One sets them; the emphasized styles
 * step up once more so they stay distinct.
 */
private fun TextStyle.heading() = copy(fontFamily = GsfLarge, fontWeight = FontWeight.Medium)
private fun TextStyle.headingEmphasized() = copy(fontFamily = GsfLarge, fontWeight = FontWeight.SemiBold)
private fun TextStyle.text() = copy(fontFamily = GsfText)

/** The stock Material 3 Expressive type scale (sizes, weights, emphasized styles) on Google Sans Flex. */
val AirbridgeTypography = Typography(
    displayLarge = base.displayLarge.heading(),
    displayMedium = base.displayMedium.heading(),
    displaySmall = base.displaySmall.heading(),
    headlineLarge = base.headlineLarge.heading(),
    headlineMedium = base.headlineMedium.heading(),
    headlineSmall = base.headlineSmall.heading(),
    titleLarge = base.titleLarge.heading(),
    titleMedium = base.titleMedium.large(),
    titleSmall = base.titleSmall.large(),
    bodyLarge = base.bodyLarge.text(),
    bodyMedium = base.bodyMedium.text(),
    bodySmall = base.bodySmall.text(),
    labelLarge = base.labelLarge.text(),
    labelMedium = base.labelMedium.text(),
    labelSmall = base.labelSmall.text(),
    displayLargeEmphasized = base.displayLargeEmphasized.headingEmphasized(),
    displayMediumEmphasized = base.displayMediumEmphasized.headingEmphasized(),
    displaySmallEmphasized = base.displaySmallEmphasized.headingEmphasized(),
    headlineLargeEmphasized = base.headlineLargeEmphasized.headingEmphasized(),
    headlineMediumEmphasized = base.headlineMediumEmphasized.headingEmphasized(),
    headlineSmallEmphasized = base.headlineSmallEmphasized.headingEmphasized(),
    titleLargeEmphasized = base.titleLargeEmphasized.headingEmphasized(),
    titleMediumEmphasized = base.titleMediumEmphasized.large(),
    titleSmallEmphasized = base.titleSmallEmphasized.large(),
    bodyLargeEmphasized = base.bodyLargeEmphasized.text(),
    bodyMediumEmphasized = base.bodyMediumEmphasized.text(),
    bodySmallEmphasized = base.bodySmallEmphasized.text(),
    labelLargeEmphasized = base.labelLargeEmphasized.text(),
    labelMediumEmphasized = base.labelMediumEmphasized.text(),
    labelSmallEmphasized = base.labelSmallEmphasized.text(),
)
