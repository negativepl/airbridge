package com.airbridge.util

import java.util.Locale

private const val KB = 1024L
private const val MB = KB * 1024
private const val GB = MB * 1024

/** Unit names from bytes to gigabytes, spelled as the system spells them in each language. */
private fun sizeUnits(locale: Locale): List<String> = when (locale.language) {
    "fr" -> listOf("o", "ko", "Mo", "Go")
    "uk" -> listOf("Б", "кБ", "МБ", "ГБ")
    else -> listOf("B", "KB", "MB", "GB")
}

/** File size in the notation of the locale: "43.8 MB", "43,8 Mo" in French, "43,8 МБ" in Ukrainian. */
fun formatFileSize(bytes: Long, locale: Locale = Locale.getDefault()): String {
    val units = sizeUnits(locale)
    return when {
        bytes >= GB -> String.format(locale, "%.2f %s", bytes / GB.toDouble(), units[3])
        bytes >= MB -> String.format(locale, "%.1f %s", bytes / MB.toDouble(), units[2])
        bytes >= KB -> String.format(locale, "%d %s", bytes / KB, units[1])
        else -> String.format(locale, "%d %s", bytes, units[0])
    }
}

/** Both figures of "18.4 of 43.8 MB" in the unit of the total; only the second one names it. */
fun formatSizeProgress(done: Long, total: Long, locale: Locale = Locale.getDefault()): Pair<String, String> {
    val units = sizeUnits(locale)
    val (divisor, unit) = when {
        total >= GB -> GB to units[3]
        total >= MB -> MB to units[2]
        else -> KB to units[1]
    }
    return String.format(locale, "%.1f", done / divisor.toDouble()) to
        String.format(locale, "%.1f %s", total / divisor.toDouble(), unit)
}
