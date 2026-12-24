package com.airbridge.service

import com.airbridge.network.PinnedTls
import com.airbridge.protocol.ContentType
import com.airbridge.protocol.Message
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WebSocketClientTest {

    // Testy idą po prawdziwym TLS (wss): MockWebServer serwuje self-signed
    // HeldCertificate, a klient przypina jego odcisk przez PinnedTls — tak jak
    // w produkcji pin z QR przypina cert Maca.
    private val heldCertificate: HeldCertificate = HeldCertificate.Builder()
        .commonName("localhost")
        .addSubjectAlternativeName("localhost")
        .build()

    private val pin: String = PinnedTls.fingerprintOf(heldCertificate.certificate)

    private fun tlsServer(): MockWebServer = MockWebServer().apply {
        val certs = HandshakeCertificates.Builder()
            .heldCertificate(heldCertificate)
            .build()
        useHttps(certs.sslSocketFactory(), false)
    }

    /** Serwerowy listener zbierający otwarte sockety i sygnalizujący zamknięcia. */
    private class ServerSocketRecorder : WebSocketListener() {
        val opened = CountDownLatch(1)
        val closed = CountDownLatch(1)
        @Volatile var socket: WebSocket? = null

        override fun onOpen(webSocket: WebSocket, response: Response) {
            socket = webSocket
            opened.countDown()
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            closed.countDown()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            closed.countDown()
        }
    }

    /** Opens and drops every socket at once, as a Mac that never lets the phone sign in. */
    private fun droppingServer(sockets: Int): MockWebServer = tlsServer().apply {
        repeat(sockets) {
            enqueue(MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    webSocket.close(1000, null)
                }
            }))
        }
        start()
    }

    private fun quickRetries() = ReconnectPolicy(maxAttempts = 3, baseDelayMs = 10L, maxDelayMs = 10L)

    @Test
    fun `sockets that open and drop before the sign-in are given up on`() {
        val server = droppingServer(sockets = 6)
        val client = WebSocketClient(quickRetries())
        val exhausted = CountDownLatch(1)
        client.onReconnectExhausted = { exhausted.countDown() }
        try {
            client.connect(server.hostName, server.port, pin)
            assertTrue("should stop retrying", exhausted.await(5, TimeUnit.SECONDS))
            assertEquals(3, server.requestCount)
        } finally {
            runCatching { client.disconnect() }
            runCatching { server.shutdown() }
        }
    }

    @Test
    fun `an accepted session starts the retries afresh`() {
        val server = droppingServer(sockets = 6)
        val client = WebSocketClient(quickRetries())
        val exhausted = CountDownLatch(1)
        val opened = java.util.concurrent.atomic.AtomicInteger()
        client.onConnected = { if (opened.incrementAndGet() == 2) client.onSessionAccepted() }
        client.onReconnectExhausted = { exhausted.countDown() }
        try {
            client.connect(server.hostName, server.port, pin)
            assertTrue("should stop retrying", exhausted.await(5, TimeUnit.SECONDS))
            assertEquals(4, server.requestCount)
        } finally {
            runCatching { client.disconnect() }
            runCatching { server.shutdown() }
        }
    }

    @Test
    fun `connect to a different host cancels the previous socket`() {
        // Dwa serwery = dwa różne host:port, jak po zmianie sieci.
        val serverA = tlsServer()
        val serverB = tlsServer()
        val first = ServerSocketRecorder()
        val second = ServerSocketRecorder()
        serverA.enqueue(MockResponse().withWebSocketUpgrade(first))
        serverB.enqueue(MockResponse().withWebSocketUpgrade(second))
        serverA.start()
        serverB.start()

        val client = WebSocketClient()
        client.shouldReconnect = false
        try {
            client.connect(serverA.hostName, serverA.port, pin)
            assertTrue("first socket should open", first.opened.await(5, TimeUnit.SECONDS))

            // Drugi connect (np. discovery po zmianie sieci) — stary socket musi paść.
            client.connect(serverB.hostName, serverB.port, pin)
            assertTrue("second socket should open", second.opened.await(5, TimeUnit.SECONDS))
            assertTrue(
                "first (stale) socket should be cancelled by the second connect",
                first.closed.await(5, TimeUnit.SECONDS)
            )
        } finally {
            // Cleanup nie może maskować asercji — MockWebServer potrafi rzucić
            // przy zamykaniu, gdy zombie-socket wciąż trzyma połączenie.
            runCatching { client.disconnect() }
            runCatching { first.socket?.close(1000, null) }
            runCatching { second.socket?.close(1000, null) }
            runCatching { serverA.shutdown() }
            runCatching { serverB.shutdown() }
        }
    }

    @Test
    fun `duplicate connect to the same host and port is ignored`() {
        val server = tlsServer()
        val first = ServerSocketRecorder()
        val second = ServerSocketRecorder()
        server.enqueue(MockResponse().withWebSocketUpgrade(first))
        server.enqueue(MockResponse().withWebSocketUpgrade(second))
        server.start()

        val client = WebSocketClient()
        client.shouldReconnect = false
        val connected = CountDownLatch(1)
        client.onConnected = { connected.countDown() }
        try {
            client.connect(server.hostName, server.port, pin)
            assertTrue("first socket should open", first.opened.await(5, TimeUnit.SECONDS))
            assertTrue("client should report connected", connected.await(5, TimeUnit.SECONDS))

            // Duplikat (race discovery vs reconnect po zmianie sieci) — ma być
            // zignorowany: bez drugiego socketa i bez zrywania żywego.
            client.connect(server.hostName, server.port, pin)

            assertFalse(
                "duplicate connect must not open a second socket",
                second.opened.await(1, TimeUnit.SECONDS)
            )
            assertFalse(
                "live socket must not be cancelled by a duplicate connect",
                first.closed.await(500, TimeUnit.MILLISECONDS)
            )
            assertTrue("client should stay connected", client.isConnected)
        } finally {
            runCatching { client.disconnect() }
            runCatching { first.socket?.close(1000, null) }
            runCatching { second.socket?.close(1000, null) }
            runCatching { server.shutdown() }
        }
    }

    @Test
    fun `message from stale socket is not delivered`() {
        val serverA = tlsServer()
        val serverB = tlsServer()
        val first = ServerSocketRecorder()
        val second = ServerSocketRecorder()
        serverA.enqueue(MockResponse().withWebSocketUpgrade(first))
        serverB.enqueue(MockResponse().withWebSocketUpgrade(second))
        serverA.start()
        serverB.start()

        val received = AtomicInteger(0)
        val gotMessage = CountDownLatch(1)
        val client = WebSocketClient()
        client.shouldReconnect = false
        client.onMessage = {
            received.incrementAndGet()
            gotMessage.countDown()
        }
        try {
            client.connect(serverA.hostName, serverA.port, pin)
            assertTrue(first.opened.await(5, TimeUnit.SECONDS))
            client.connect(serverB.hostName, serverB.port, pin)
            assertTrue(second.opened.await(5, TimeUnit.SECONDS))

            // Oba serwerowe sockety wysyłają tę samą wiadomość — dotrzeć ma
            // tylko ta z aktualnego połączenia.
            val json = Message.Pong(timestamp = 123L).toJson()
            first.socket?.send(json)
            second.socket?.send(json)

            assertTrue("message should arrive", gotMessage.await(5, TimeUnit.SECONDS))
            // Krótka karencja na ewentualny duplikat ze stalego socketa.
            Thread.sleep(500)
            assertEquals("stale socket must not double-deliver", 1, received.get())
        } finally {
            // Cleanup nie może maskować asercji — MockWebServer potrafi rzucić
            // przy zamykaniu, gdy zombie-socket wciąż trzyma połączenie.
            runCatching { client.disconnect() }
            runCatching { first.socket?.close(1000, null) }
            runCatching { second.socket?.close(1000, null) }
            runCatching { serverA.shutdown() }
            runCatching { serverB.shutdown() }
        }
    }

    @Test
    fun `message serialization roundtrip`() {
        val original = Message.ClipboardUpdate(
            sourceId = "device-abc",
            contentType = ContentType.PLAIN_TEXT,
            data = "Hello, Airbridge!",
            timestamp = 1712345678901L
        )

        val json = original.toJson()
        val decoded = Message.fromJson(json) as Message.ClipboardUpdate

        assertEquals(original.sourceId, decoded.sourceId)
        assertEquals(original.contentType, decoded.contentType)
        assertEquals(original.data, decoded.data)
        assertEquals(original.timestamp, decoded.timestamp)
    }

    @Test
    fun `file chunk message roundtrip`() {
        val original = Message.FileChunk(
            transferId = "transfer-xyz-123",
            chunkIndex = 42,
            data = "SGVsbG8gV29ybGQ="
        )

        val json = original.toJson()
        val decoded = Message.fromJson(json) as Message.FileChunk

        assertEquals(original.transferId, decoded.transferId)
        assertEquals(original.chunkIndex, decoded.chunkIndex)
        assertEquals(original.data, decoded.data)
    }

    // Regresja: NSD potrafi zwrócić IPv6 link-local ze strefą ("%wlan0") —
    // niebrakietowany literał IPv6 w "wss://$host:$port" wywalał cały proces
    // IllegalArgumentException("Invalid URL port") na wątku NSD.
    @Test
    fun `formatUrlHost brackets ipv6 and strips zone`() {
        assertEquals("192.168.1.5", WebSocketClient.formatUrlHost("192.168.1.5"))
        assertEquals("[2001:db8::1]", WebSocketClient.formatUrlHost("2001:db8::1"))
        assertEquals(
            "[fe80::1461:edd7:c992:2a66]",
            WebSocketClient.formatUrlHost("fe80::1461:edd7:c992:2a66%wlan0")
        )
    }

    @Test
    fun `ipv6 host with zone builds a valid request url`() {
        val host = WebSocketClient.formatUrlHost("fe80::1461:edd7:c992:2a66%wlan0")
        val req = okhttp3.Request.Builder().url("wss://$host:8765").build()
        assertEquals("fe80::1461:edd7:c992:2a66", req.url.host)
        assertEquals(8765, req.url.port)
    }
}
