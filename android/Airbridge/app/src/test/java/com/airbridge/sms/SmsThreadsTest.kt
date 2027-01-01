package com.airbridge.sms

import android.telephony.SmsManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsThreadsTest {

    private fun row(id: Long, thread: String, address: String = "+4850000000$thread", read: Boolean = true) =
        SmsRow(id, thread, address, date = id * 1000, read = read)

    @Test
    fun `one pass gives each conversation its newest message and its counts`() {
        val threads = threadsOf(sequenceOf(
            row(9, "1", read = false), row(8, "2"), row(7, "1", read = false), row(6, "1"), row(5, "2"),
        ))
        assertEquals(listOf("1", "2"), threads.map { it.newest.threadId })
        assertEquals(listOf(9L, 8L), threads.map { it.newest.id })
        assertEquals(listOf(3, 2), threads.map { it.count })
        assertEquals(listOf(2, 0), threads.map { it.unread })
    }

    @Test
    fun `search finds an older message and shows that one`() {
        val found = searchThreads(
            sequenceOf(row(9, "1") to "See you", row(8, "2") to "Hello", row(3, "1") to "Zażółć gęślą jaźń"),
            "JAZN",
        ) { emptyMap() }
        assertEquals(listOf("1"), found.map { it.thread.newest.threadId })
        assertEquals("Zażółć gęślą jaźń", found[0].snippet)
        assertEquals(3000L, found[0].date)
        assertEquals("the whole conversation is counted", 2, found[0].thread.count)
    }

    @Test
    fun `search finds a contact name and a number and shows the newest message`() {
        val rows = listOf(row(9, "1", "+48111") to "One", row(8, "2", "+48222") to "Two", row(7, "3", "+48333") to "Three")
        val names = mapOf("+48222" to "Łucja Żak", "+48333" to null)
        assertEquals(listOf("Two"), searchThreads(rows.asSequence(), "zak") { names }.map { it.snippet })
        assertEquals(listOf("Three"), searchThreads(rows.asSequence(), "8333") { names }.map { it.snippet })
        assertTrue(searchThreads(rows.asSequence(), "nobody") { names }.isEmpty())
    }

    @Test
    fun `search results are ordered by the message that matched`() {
        val found = searchThreads(
            sequenceOf(row(9, "1") to "new", row(8, "2") to "code 12", row(2, "1") to "code 11"), "code",
        ) { emptyMap() }
        assertEquals(listOf("2", "1"), found.map { it.thread.newest.threadId })
    }

    @Test
    fun `folding keeps every position`() {
        for (text in listOf("Zażółć GĘŚLĄ", "Straße İstanbul", "👍 ok é", "")) {
            assertEquals(text, text.length, foldForSearch(text).length)
        }
        assertEquals("zazołc", foldForSearch("Zażółć"))
    }

    @Test
    fun `a match far into a long message starts the excerpt`() {
        val body = "word ".repeat(40) + "parcel 1234 is waiting"
        val cut = excerpt(body, body.indexOf("parcel"))
        assertTrue(cut, cut.startsWith("…word"))
        assertTrue(cut, cut.indexOf("parcel") < 40)
        assertEquals("short", excerpt("short", 2))
        val solid = "x".repeat(100) + "needle"
        assertEquals("…needle", excerpt(solid, 100))
    }

    @Test
    fun `only phone numbers are looked up in contacts`() {
        assertTrue(isPhoneNumber("+48 500 600 700"))
        assertFalse(isPhoneNumber("InPost"))
        assertFalse(isPhoneNumber("4FUN"))
        assertFalse(isPhoneNumber(""))
    }

    @Test
    fun `a radio that is off reads as no service`() {
        assertEquals("no_service", SmsSender.errorFor(SmsManager.RESULT_ERROR_RADIO_OFF))
        assertEquals("no_service", SmsSender.errorFor(SmsManager.RESULT_ERROR_NO_SERVICE))
        assertEquals("no_service", SmsSender.errorFor(SmsManager.RESULT_RIL_RADIO_NOT_AVAILABLE))
        assertEquals("failed", SmsSender.errorFor(SmsManager.RESULT_ERROR_GENERIC_FAILURE))
    }
}
