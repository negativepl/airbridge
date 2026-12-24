package com.airbridge.service

import android.util.Log
import com.airbridge.network.PinnedTls
import com.airbridge.protocol.Message
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import java.util.concurrent.TimeUnit

class WebSocketClient(private val reconnectPolicy: ReconnectPolicy = ReconnectPolicy()) {

    companion object {
        private const val TAG = "WebSocketClient"
        private const val PING_INTERVAL_SECONDS = 15L

        /**
         * IPv6 literals must be bracketed inside URLs. A link-local zone id
         * ("%wlan0") cannot be expressed in a URL at all, so it is stripped —
         * such an address may still be routable on the single-interface phone,
         * and even when it is not, the result is a clean connection failure
         * followed by rediscovery instead of an okhttp parse crash.
         */
        internal fun formatUrlHost(host: String): String =
            if (host.contains(':')) "[${host.substringBefore('%')}]" else host
    }

    var onMessage: ((Message) -> Unit)? = null
    var onConnected: (() -> Unit)? = null
    var onDisconnected: (() -> Unit)? = null

    /**
     * Invoked when reconnecting to the cached host has failed enough times that
     * the host is presumed stale (e.g. the peer moved to another network).
     * The service should re-run discovery to find the peer's new address.
     */
    var onReconnectExhausted: (() -> Unit)? = null

    // All of the fields below are written from OkHttp WebSocket callback
    // threads / IO coroutines and read from other threads (main thread,
    // binder threads), so they must be @Volatile for cross-thread visibility.
    @Volatile
    var isConnected: Boolean = false
        private set

    @Volatile
    private var webSocket: WebSocket? = null

    @Volatile
    private var currentHost: String? = null

    @Volatile
    private var currentPort: Int = 0

    /** TLS pin (SHA-256 hex of the Mac cert DER) for the current host. Lives
     *  and clears exactly like [currentHost]. */
    @Volatile
    private var currentCertFingerprint: String = ""

    /** The pin used by the live/last connection — HTTP and mirror clients
     *  talking to the same Mac reuse it. */
    val certFingerprintInUse: String get() = currentCertFingerprint

    @Volatile
    var shouldReconnect: Boolean = true

    /** A socket is open or being opened (a pending retry has none). */
    val hasSocket: Boolean get() = webSocket != null

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())

    private val listener = object : WebSocketListener() {
        // Listener jest wspólny dla kolejnych socketów. Eventy z socketa innego
        // niż aktualny (zombie po reconnect/zmianie sieci) MUSZĄ być ignorowane:
        // zombie dublował każdą wiadomość (drugi upload pliku, popover) i
        // nadpisywał isConnected świeżemu połączeniu.
        private fun isCurrent(webSocket: WebSocket): Boolean =
            webSocket === this@WebSocketClient.webSocket

        override fun onOpen(webSocket: WebSocket, response: Response) {
            if (!isCurrent(webSocket)) return
            Log.d(TAG, "WebSocket connected")
            isConnected = true
            onConnected?.invoke()
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            if (!isCurrent(webSocket)) return
            try {
                val message = Message.fromJson(text)
                if (message is Message.Ping) {
                    val pong = Message.Pong(timestamp = message.timestamp)
                    webSocket.send(pong.toJson())
                } else {
                    onMessage?.invoke(message)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to parse message: $text", e)
            }
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(code, reason)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            if (!isCurrent(webSocket)) return
            Log.d(TAG, "WebSocket closed: $code $reason")
            handleDisconnect()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            if (!isCurrent(webSocket)) return
            Log.e(TAG, "WebSocket failure", t)
            handleDisconnect()
        }
    }

    private fun handleDisconnect() {
        // The socket is dead — clear the reference so connect() can tell a
        // live/opening socket apart from a defunct one.
        webSocket = null
        isConnected = false
        onDisconnected?.invoke()
        if (!shouldReconnect) return
        when (val decision = reconnectPolicy.onFailure()) {
            is ReconnectDecision.Retry -> scheduleReconnect(decision.delayMs)
            ReconnectDecision.Rediscover -> {
                Log.d(TAG, "Reconnect exhausted for cached host — requesting re-discovery")
                reconnectPolicy.onSuccess() // reset for the next host
                currentHost = null
                currentCertFingerprint = ""
                onReconnectExhausted?.invoke()
            }
        }
    }

    private fun scheduleReconnect(delayMs: Long) {
        val host = currentHost ?: return
        val port = currentPort
        val certFingerprint = currentCertFingerprint
        scope.launch {
            delay(delayMs)
            if (shouldReconnect && !isConnected && currentHost == host) {
                Log.d(TAG, "Attempting reconnect to $host:$port (delay ${delayMs}ms)")
                connect(host, port, certFingerprint)
            }
        }
    }

    /**
     * Forget the cached host so pending/future reconnect attempts stop targeting
     * a stale address. Closes any live socket. Discovery must supply a new host.
     */
    fun forgetHost() {
        currentHost = null
        currentCertFingerprint = ""
        reconnectPolicy.onSuccess()
        webSocket?.cancel()
        webSocket = null
        isConnected = false
    }

    fun connect(host: String, port: Int, certFingerprint: String) {
        // Guard: discovery i reconnect potrafią zawołać connect() niemal
        // równocześnie (np. po zmianie sieci). Drugi connect do tego samego
        // hosta:portu, gdy socket żyje albo właśnie się otwiera, jest zbędny.
        val existing = webSocket
        if (existing != null && host == currentHost && port == currentPort) {
            val state = if (isConnected) "already connected" else "connection attempt in progress"
            Log.d(TAG, "connect($host:$port) ignored — $state")
            return
        }
        // Nigdy nie trzymamy dwóch socketów naraz — Mac broadcastuje do
        // wszystkich swoich połączeń, więc zombie = każda wiadomość 2x.
        existing?.cancel()
        currentHost = host
        currentPort = port
        currentCertFingerprint = certFingerprint
        // Client zbudowany per połączenie: pin TLS jest per-host, więc nie da
        // się go trzymać w jednym długowiecznym OkHttpClient.
        val client = PinnedTls.apply(
            OkHttpClient.Builder().pingInterval(PING_INTERVAL_SECONDS, TimeUnit.SECONDS),
            certFingerprint
        ).build()
        val request = try {
            Request.Builder()
                .url("wss://${formatUrlHost(host)}:$port")
                .build()
        } catch (e: IllegalArgumentException) {
            // A malformed endpoint (e.g. an exotic address form) must degrade to
            // "no connection, rediscovery will retry" — this used to crash the
            // whole process on the NSD callback thread.
            Log.e(TAG, "Unusable endpoint $host:$port — waiting for rediscovery", e)
            currentHost = null
            return
        }
        webSocket = client.newWebSocket(request, listener)
    }

    /**
     * The Mac accepted this phone, so the connection works. An open socket
     * alone does not count: one that opens and drops before the sign-in would
     * otherwise be retried every two seconds for ever.
     */
    fun onSessionAccepted() = reconnectPolicy.onSuccess()

    fun disconnect() {
        shouldReconnect = false
        webSocket?.close(1000, "Client disconnecting")
        webSocket = null
        isConnected = false
    }

    fun send(message: Message) {
        if (isConnected) {
            webSocket?.send(message.toJson())
        } else {
            Log.w(TAG, "Cannot send message: not connected")
        }
    }

    fun sendBinary(data: ByteString) {
        if (isConnected) {
            webSocket?.send(data)
        } else {
            Log.w(TAG, "Cannot send binary: not connected")
        }
    }
}
