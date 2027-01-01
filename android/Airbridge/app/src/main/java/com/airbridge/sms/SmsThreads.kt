package com.airbridge.sms

import java.text.Normalizer

/** One SMS as the conversation list needs it. */
internal data class SmsRow(
    val id: Long,
    val threadId: String,
    val address: String,
    val date: Long,
    val read: Boolean,
)

/** A conversation: its newest message, and how many it holds. */
internal class SmsThread(val newest: SmsRow) {
    var count = 0
    var unread = 0
}

/**
 * The conversations in [rows] (newest message first), in that order. Counted
 * in this one pass: asking the SMS provider for each conversation's counts
 * took about two seconds for a page of thirty.
 */
internal fun threadsOf(rows: Sequence<SmsRow>): List<SmsThread> {
    val threads = LinkedHashMap<String, SmsThread>()
    for (row in rows) {
        val thread = threads.getOrPut(row.threadId) { SmsThread(row) }
        thread.count++
        if (!row.read) thread.unread++
    }
    return threads.values.toList()
}

/** A conversation a search found, with the text to show for it. */
internal class SmsMatch(val thread: SmsThread, val snippet: String, val date: Long)

/**
 * The conversations where [query] appears in any message, in the number or in
 * the contact's name. A message that matched is shown in place of the newest
 * one, so the list says why the conversation is there.
 */
internal fun searchThreads(
    rows: Sequence<Pair<SmsRow, String>>,
    query: String,
    namesOf: (Set<String>) -> Map<String, String?>,
): List<SmsMatch> {
    val wanted = foldForSearch(query)
    val threads = LinkedHashMap<String, SmsThread>()
    val newestBody = HashMap<String, String>()
    val found = HashMap<String, Pair<SmsRow, String>>()
    for ((row, body) in rows) {
        val thread = threads.getOrPut(row.threadId) { SmsThread(row).also { newestBody[row.threadId] = body } }
        thread.count++
        if (!row.read) thread.unread++
        if (row.threadId !in found) {
            val at = foldForSearch(body).indexOf(wanted)
            if (at >= 0) found[row.threadId] = row to excerpt(body, at)
        }
    }
    val names = namesOf(threads.values.mapTo(HashSet()) { it.newest.address })
    return threads.values.mapNotNull { thread ->
        val newest = thread.newest
        val match = found[newest.threadId]
        when {
            match != null -> SmsMatch(thread, match.second, match.first.date)
            foldForSearch(newest.address).contains(wanted) ||
                foldForSearch(names[newest.address].orEmpty()).contains(wanted) ->
                SmsMatch(thread, newestBody[newest.threadId].orEmpty(), newest.date)
            else -> null
        }
    }.sortedByDescending { it.date }
}

/**
 * [text] without case and diacritics, one character for each of the original,
 * so a position found here is the same position there.
 */
internal fun foldForSearch(text: String): String {
    val out = StringBuilder(text.length)
    for (c in text) {
        out.append(
            when {
                c.code < 128 -> c.lowercaseChar()
                c.isSurrogate() -> c
                else -> Normalizer.normalize(c.toString(), Normalizer.Form.NFD)[0].lowercaseChar()
            }
        )
    }
    return out.toString()
}

/** [body] from a little before [at]: the list shows two lines of it. */
internal fun excerpt(body: String, at: Int): String {
    if (at <= EXCERPT_LEAD) return body
    val space = body.indexOf(' ', at - EXCERPT_LEAD)
    val start = if (space in 0 until at) space + 1 else at
    return "…" + body.substring(start)
}

private const val EXCERPT_LEAD = 30
