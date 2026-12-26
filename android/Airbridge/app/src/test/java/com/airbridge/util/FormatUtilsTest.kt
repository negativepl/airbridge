package com.airbridge.util

import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

class FormatUtilsTest {
    private val polish = Locale.forLanguageTag("pl")
    private val french = Locale.forLanguageTag("fr-FR")
    private val ukrainian = Locale.forLanguageTag("uk-UA")
    private val size = 45_927_629L

    @Test fun fileSize_scalesUnits() {
        assertEquals("512 B", formatFileSize(512, Locale.US))
        assertEquals("1 KB", formatFileSize(1024, Locale.US))
        assertEquals("1023 KB", formatFileSize(1024L * 1024 - 1, Locale.US))
        assertEquals("43.8 MB", formatFileSize(size, Locale.US))
        assertEquals("2.00 GB", formatFileSize(2L * 1024 * 1024 * 1024, Locale.US))
    }

    @Test fun fileSize_usesUnitsOfTheLanguage() {
        assertEquals("43,8 MB", formatFileSize(size, polish))
        assertEquals("43,8 Mo", formatFileSize(size, french))
        assertEquals("671 ko", formatFileSize(671L * 1024, french))
        assertEquals("512 o", formatFileSize(512, french))
        assertEquals("43,8 МБ", formatFileSize(size, ukrainian))
        assertEquals("671 кБ", formatFileSize(671L * 1024, ukrainian))
    }

    @Test fun sizeProgress_putsBothFiguresInTheUnitOfTheTotal() {
        assertEquals("0.5" to "43.8 MB", formatSizeProgress(512L * 1024, size, Locale.US))
        assertEquals("21,9" to "43,8 Mo", formatSizeProgress(size / 2, size, french))
        assertEquals("21,9" to "43,8 МБ", formatSizeProgress(size / 2, size, ukrainian))
    }
}
