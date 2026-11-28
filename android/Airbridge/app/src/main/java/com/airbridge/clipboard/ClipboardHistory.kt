package com.airbridge.clipboard

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** Where a clipboard history entry came from. */
enum class ClipboardSource {
    /** Received from the Mac and placed on the phone's clipboard. */
    MAC,

    /** Sent from the phone to the Mac. */
    PHONE,
}

data class ClipboardEntry(
    val text: String,
    val source: ClipboardSource,
    val timestamp: Long,
)

/**
 * The texts sent to and received from the Mac, newest first, at most [limit].
 * The same text added again moves to the top with its new source and time
 * instead of appearing twice. Blank texts are ignored.
 *
 * Kept in memory only: the history is gone when the process ends, so no
 * clipboard content is ever written to disk.
 */
class ClipboardHistoryStore(private val limit: Int = DEFAULT_LIMIT) {

    init {
        require(limit > 0) { "limit must be positive" }
    }

    private val _entries = MutableStateFlow<List<ClipboardEntry>>(emptyList())
    val entries: StateFlow<List<ClipboardEntry>> = _entries.asStateFlow()

    fun add(text: String, source: ClipboardSource, timestamp: Long = System.currentTimeMillis()) {
        if (text.isBlank()) return
        val entry = ClipboardEntry(text, source, timestamp)
        _entries.update { current ->
            buildList(limit) {
                add(entry)
                current.asSequence()
                    .filter { it.text != text }
                    .take(limit - 1)
                    .forEach(::add)
            }
        }
    }

    fun clear() {
        _entries.value = emptyList()
    }

    companion object {
        const val DEFAULT_LIMIT = 20
    }
}

/** The process-wide clipboard history, written by AirbridgeService and shown on the Clipboard screen. */
object ClipboardHistory {
    private val store = ClipboardHistoryStore()

    val entries: StateFlow<List<ClipboardEntry>> get() = store.entries

    fun add(text: String, source: ClipboardSource, timestamp: Long = System.currentTimeMillis()) =
        store.add(text, source, timestamp)

    fun clear() = store.clear()
}
