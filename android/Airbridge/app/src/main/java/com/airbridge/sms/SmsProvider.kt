package com.airbridge.sms

import android.Manifest
import android.content.ContentResolver
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.provider.ContactsContract
import android.provider.Telephony
import com.airbridge.protocol.SmsConversation
import com.airbridge.protocol.SmsMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import java.util.Optional
import java.util.concurrent.ConcurrentHashMap

class SmsProvider(private val context: Context) {

    private val contentResolver: ContentResolver = context.contentResolver

    /** Names already looked up, by number; null for a number in no contact. */
    private val names = ConcurrentHashMap<String, Optional<String>>()

    /** Without it every query throws, and the Mac waited for an answer that never came. */
    fun canRead(): Boolean =
        context.checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

    /** Contacts changed: the names are looked up again when next needed. */
    fun forgetNames() = names.clear()

    suspend fun getConversations(page: Int, pageSize: Int): Pair<List<SmsConversation>, Int> {
        // Without the texts: they are most of the data, and only a page's worth is shown.
        val threads = contentResolver.query(Telephony.Sms.CONTENT_URI, ROW_COLUMNS, null, null, NEWEST_FIRST)
            ?.use { cursor -> threadsOf(cursor.rows()) }
            .orEmpty()
        val shown = threads.drop(page * pageSize).take(pageSize)
        val bodies = getBodies(shown.map { it.newest.id })
        val names = contactNames(shown.mapTo(HashSet()) { it.newest.address })
        return shown.map { it.toConversation(names, bodies[it.newest.id].orEmpty(), it.newest.date) } to threads.size
    }

    /** Conversations with [query] anywhere in them, see [searchThreads]. */
    suspend fun searchConversations(query: String, page: Int, pageSize: Int): Pair<List<SmsConversation>, Int> {
        var names = emptyMap<String, String?>()
        val matches = contentResolver.query(
            Telephony.Sms.CONTENT_URI, ROW_COLUMNS + Telephony.Sms.BODY, null, null, NEWEST_FIRST
        )?.use { cursor ->
            val body = ROW_COLUMNS.size
            searchThreads(cursor.rows().map { it to cursor.getString(body).orEmpty() }, query) { addresses ->
                runBlocking { contactNames(addresses) }.also { names = it }
            }
        }.orEmpty()
        val shown = matches.drop(page * pageSize).take(pageSize)
        return shown.map { it.thread.toConversation(names, it.snippet, it.date) } to matches.size
    }

    /** The cursor's rows, each read as the sequence reaches it. */
    private fun Cursor.rows(): Sequence<SmsRow> = sequence {
        while (moveToNext()) {
            val threadId = getString(1) ?: continue
            yield(SmsRow(getLong(0), threadId, getString(2).orEmpty(), getLong(3), getInt(4) != 0))
        }
    }

    private fun SmsThread.toConversation(names: Map<String, String?>, snippet: String, date: Long) = SmsConversation(
        threadId = newest.threadId,
        address = newest.address,
        displayName = names[newest.address] ?: newest.address,
        snippet = snippet,
        date = date,
        messageCount = count,
        unreadCount = unread,
    )

    private fun getBodies(ids: List<Long>): Map<Long, String> {
        if (ids.isEmpty()) return emptyMap()
        val bodies = HashMap<Long, String>()
        contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.BODY),
            "${Telephony.Sms._ID} IN (${ids.joinToString(",")})",
            null, null
        )?.use { while (it.moveToNext()) bodies[it.getLong(0)] = it.getString(1).orEmpty() }
        return bodies
    }

    fun getMessages(threadId: String, page: Int, pageSize: Int): Pair<List<SmsMessage>, Int> {
        val messages = mutableListOf<SmsMessage>()

        // Paged by cursor position, as getConversations: Samsung's SMS provider
        // ignores QUERY_ARG_LIMIT/OFFSET, so a 4,827-message thread came back
        // whole and the Mac froze laying it out.
        val cursor = contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.TYPE, Telephony.Sms.READ),
            "${Telephony.Sms.THREAD_ID} = ?",
            arrayOf(threadId),
            "${Telephony.Sms.DATE} DESC"
        )

        var totalCount = 0
        cursor?.use {
            totalCount = it.count
            // A fresh cursor sits before the first row, where page 0 starts.
            if (page > 0 && !it.moveToPosition(page * pageSize - 1)) return@use
            while (messages.size < pageSize && it.moveToNext()) {
                messages.add(SmsMessage(
                    id = it.getString(0) ?: "",
                    address = it.getString(1) ?: "",
                    body = it.getString(2) ?: "",
                    date = it.getLong(3),
                    type = it.getInt(4),
                    read = it.getInt(5) == 1
                ))
            }
        }

        return Pair(messages, totalCount)
    }

    /** Null once the message has left the phone, else why it has not; see [SmsSender]. */
    suspend fun sendSms(address: String, body: String): String? = SmsSender(context).send(address, body)

    /**
     * The contact name for each of [addresses]. Each lookup takes the contacts
     * provider 15-40 ms, so they run side by side and are kept for next time.
     */
    private suspend fun contactNames(addresses: Set<String>): Map<String, String?> {
        // Contacts are optional: without them the list shows the numbers.
        if (context.checkSelfPermission(Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            return emptyMap()
        }
        coroutineScope {
            addresses.filter { !names.containsKey(it) && isPhoneNumber(it) }.forEach { address ->
                launch(lookups) { names[address] = Optional.ofNullable(getContactName(address)) }
            }
        }
        return addresses.associateWith { names[it]?.orElse(null) }
    }

    private fun getContactName(phoneNumber: String): String? {
        val uri = Uri.withAppendedPath(
            ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
            Uri.encode(phoneNumber)
        )
        val cursor = contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)
        return cursor?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    }

    private companion object {
        val ROW_COLUMNS = arrayOf(
            Telephony.Sms._ID, Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS, Telephony.Sms.DATE, Telephony.Sms.READ
        )
        const val NEWEST_FIRST = "${Telephony.Sms.DATE} DESC"

        @OptIn(ExperimentalCoroutinesApi::class)
        val lookups = Dispatchers.IO.limitedParallelism(4)
    }
}

/** A sender with letters in it ("InPost") is a service, which no contact's number matches. */
internal fun isPhoneNumber(address: String): Boolean = address.any { it.isDigit() } && address.none { it.isLetter() }
