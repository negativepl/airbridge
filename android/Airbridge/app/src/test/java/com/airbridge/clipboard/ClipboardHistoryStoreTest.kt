package com.airbridge.clipboard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipboardHistoryStoreTest {

    @Test
    fun `newest entry is on top`() {
        val store = ClipboardHistoryStore()
        store.add("first", ClipboardSource.MAC, timestamp = 1)
        store.add("second", ClipboardSource.PHONE, timestamp = 2)
        store.add("third", ClipboardSource.MAC, timestamp = 3)

        assertEquals(listOf("third", "second", "first"), store.entries.value.map { it.text })
    }

    @Test
    fun `keeps at most the limit, dropping the oldest`() {
        val store = ClipboardHistoryStore()
        repeat(25) { store.add("text $it", ClipboardSource.MAC, timestamp = it.toLong()) }

        val texts = store.entries.value.map { it.text }
        assertEquals(ClipboardHistoryStore.DEFAULT_LIMIT, texts.size)
        assertEquals("text 24", texts.first())
        assertEquals("text 5", texts.last())
    }

    @Test
    fun `a custom limit is honoured`() {
        val store = ClipboardHistoryStore(limit = 3)
        listOf("a", "b", "c", "d").forEach { store.add(it, ClipboardSource.PHONE) }

        assertEquals(listOf("d", "c", "b"), store.entries.value.map { it.text })
    }

    @Test
    fun `the same text moves to the top instead of repeating`() {
        val store = ClipboardHistoryStore()
        store.add("link", ClipboardSource.MAC, timestamp = 1)
        store.add("note", ClipboardSource.MAC, timestamp = 2)
        store.add("link", ClipboardSource.PHONE, timestamp = 3)

        val entries = store.entries.value
        assertEquals(listOf("link", "note"), entries.map { it.text })
        // The repeat carries its new source and time.
        assertEquals(ClipboardEntry("link", ClipboardSource.PHONE, 3), entries.first())
    }

    @Test
    fun `a duplicate at the limit does not push out another entry`() {
        val store = ClipboardHistoryStore(limit = 3)
        listOf("a", "b", "c").forEach { store.add(it, ClipboardSource.MAC) }
        store.add("a", ClipboardSource.PHONE)

        assertEquals(listOf("a", "c", "b"), store.entries.value.map { it.text })
    }

    @Test
    fun `texts differing only in case or spacing are separate entries`() {
        val store = ClipboardHistoryStore()
        store.add("Hello", ClipboardSource.MAC)
        store.add("hello", ClipboardSource.MAC)
        store.add("hello ", ClipboardSource.MAC)

        assertEquals(3, store.entries.value.size)
    }

    @Test
    fun `blank text is ignored`() {
        val store = ClipboardHistoryStore()
        store.add("", ClipboardSource.MAC)
        store.add("   \n", ClipboardSource.PHONE)

        assertTrue(store.entries.value.isEmpty())
    }

    @Test
    fun `clear empties the history`() {
        val store = ClipboardHistoryStore()
        store.add("a", ClipboardSource.MAC)
        store.add("b", ClipboardSource.PHONE)
        store.clear()

        assertTrue(store.entries.value.isEmpty())
    }

    @Test(expected = IllegalArgumentException::class)
    fun `a limit below one is rejected`() {
        ClipboardHistoryStore(limit = 0)
    }
}
