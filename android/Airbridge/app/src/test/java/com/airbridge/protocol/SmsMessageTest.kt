package com.airbridge.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsMessageTest {

    @Test fun `a search carries its text and id`() {
        val msg = Message.SmsConversationsRequest(0, 100, query = "kod", requestId = "r1")
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test fun `a request from an older Mac is a plain list`() {
        val parsed = Message.fromJson("""{"type":"sms_conversations_request","page":1,"page_size":30}""")
            as Message.SmsConversationsRequest
        assertEquals("", parsed.query)
        assertNull(parsed.requestId)
    }

    @Test fun `a missing permission is said, and only then`() {
        val denied = Message.SmsConversationsResponse(emptyList(), 0, 0, needsPermission = true, requestId = "r1")
        assertEquals(denied, Message.fromJson(denied.toJson()))
        assertFalse(Message.SmsConversationsResponse(emptyList(), 0, 0).toJson().contains("needs_permission"))
    }

    @Test fun `the outcome of sending names its request`() {
        val request = Message.SmsSendRequest("+48500600700", "Hello", "s1")
        assertEquals(request, Message.fromJson(request.toJson()))
        val response = Message.SmsSendResponse(false, "no_service", "s1")
        assertEquals(response, Message.fromJson(response.toJson()))
    }

    @Test fun `a change says nothing of the message`() {
        assertEquals("""{"type":"sms_changed"}""", Message.SmsChanged.toJson())
        assertTrue(Message.fromJson(Message.SmsChanged.toJson()) is Message.SmsChanged)
    }
}
