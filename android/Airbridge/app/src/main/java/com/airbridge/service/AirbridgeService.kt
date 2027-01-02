package com.airbridge.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import androidx.core.content.IntentCompat
import androidx.core.content.edit
import android.os.Build
import android.os.IBinder
import android.util.Log
import com.airbridge.ui.percentText
import com.airbridge.clipboard.ClipboardHistory
import com.airbridge.clipboard.ClipboardRead
import com.airbridge.clipboard.ClipboardReader
import com.airbridge.clipboard.ClipboardSource
import com.airbridge.clipboard.ClipboardSync
import com.airbridge.discovery.NsdDiscovery
import com.airbridge.files.FilesProvider
import com.airbridge.network.NetworkMonitor
import com.airbridge.gallery.GalleryProvider
import com.airbridge.pairing.PairingFailure
import com.airbridge.pairing.PairingState
import com.airbridge.protocol.ContentType
import com.airbridge.protocol.Message
import com.airbridge.sms.SmsProvider
import com.airbridge.sms.SmsWatcher
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.IOException
import com.airbridge.util.formatFileSize
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

data class ActivityItem(
    val type: String, // "clipboard_sent", "clipboard_received", "file_sent", "file_received", "ping"
    val description: String,
    val timestamp: Long
)

class AirbridgeService : Service() {

    companion object {
        private const val TAG = "AirbridgeService"

        const val CHANNEL_ID = "airbridge_service"
        const val CHANNEL_FILES_ID = "airbridge_files"
        // v2: the original "airbridge_headphone" channel shipped as
        // IMPORTANCE_LOW, and Android lets an app LOWER a channel's importance
        // but never raise it — so every install from 2.9.0 onwards kept the
        // prompt silent (no heads-up), which is exactly what the ask-first
        // design depends on. A new id is the only way to get HIGH; the old
        // channel is deleted on startup so it does not linger in settings.
        const val CHANNEL_HEADPHONE_ID = "airbridge_headphone_v2"
        private const val CHANNEL_HEADPHONE_ID_LEGACY = "airbridge_headphone"
        const val NOTIFICATION_ID = 1
        private const val HEADPHONE_PROMPT_NOTIFICATION_ID = 8

        const val ACTION_START_DISCOVERY = "com.airbridge.action.START_DISCOVERY"
        const val ACTION_CONNECT = "com.airbridge.action.CONNECT"
        const val ACTION_SEND_FILE = "com.airbridge.action.SEND_FILE"
        const val ACTION_DISCONNECT = "com.airbridge.action.DISCONNECT"
        const val ACTION_ACCEPT_FILE = "com.airbridge.action.ACCEPT_FILE"
        const val ACTION_REJECT_FILE = "com.airbridge.action.REJECT_FILE"
        const val ACTION_ACCEPT_BATCH = "com.airbridge.action.ACCEPT_BATCH"
        const val ACTION_REJECT_BATCH = "com.airbridge.action.REJECT_BATCH"
        const val EXTRA_BATCH_ID = "batchId"
        const val ACTION_STOP_RING = "com.airbridge.action.STOP_RING"
        const val ACTION_HEADPHONE_TAKEOVER = "com.airbridge.action.HEADPHONE_TAKEOVER"
        const val ACTION_HEADPHONE_REFRESH = "com.airbridge.action.HEADPHONE_REFRESH"
        const val ACTION_HEADPHONE_MOVE_BACK = "com.airbridge.action.HEADPHONE_MOVE_BACK"
        /** Debug-only: post the ask-first prompt to inspect it without
         *  reproducing the audio/headphone conditions that normally raise it. */
        const val ACTION_DEBUG_HEADPHONE_PROMPT = "com.airbridge.action.DEBUG_HEADPHONE_PROMPT"
        /** Debug-only: render the transfer progress notification at a given
         *  percentage (extra "p") to inspect how the progress bar draws. */
        const val ACTION_DEBUG_PROGRESS_NOTIF = "com.airbridge.action.DEBUG_PROGRESS_NOTIF"
        /** Debug builds: a made-up delivery (extras "minutes", "p"), see DebugLiveUpdate. */
        const val ACTION_DEBUG_LIVE_UPDATE = "com.airbridge.action.DEBUG_LIVE_UPDATE"
        /** Debug builds: post a fake incoming call (extra "caller"), or end it ("the caller hung up"). */
        const val ACTION_DEBUG_FAKE_CALL = "com.airbridge.action.DEBUG_FAKE_CALL"
        const val ACTION_DEBUG_FAKE_CALL_END = "com.airbridge.action.DEBUG_FAKE_CALL_END"
        /** The fake call's own Answer button (debug builds). */
        const val ACTION_DEBUG_FAKE_CALL_ANSWERED = "com.airbridge.action.DEBUG_FAKE_CALL_ANSWERED"
        const val ACTION_CANCEL_TRANSFER = "com.airbridge.action.CANCEL_TRANSFER"
        /** How long an incoming offer stays answerable; matches the Mac's offerAcceptTimeout. */
        private const val INCOMING_OFFER_TIMEOUT_MS = 60_000L
        private const val RING_NOTIFICATION_ID = 7
        private const val TRANSFER_NOTIFICATION_ID = 2
        /** Files-tab downloads: one notification per file, ids above every other notification. */
        private const val MAC_DOWNLOAD_NOTIFICATION_BASE = 200000
        // How long a Files-browser download waits for the Mac's
        // MacFileDownloadReady before the row is marked as failed.
        private const val MAC_DOWNLOAD_READY_TIMEOUT_MS = 30_000L

        /** SharedPreferences key for the auto-switch toggle (default OFF). */
        const val AUTO_SWITCH_PREF = "headphone_auto_switch"

        const val EXTRA_HOST = "extra_host"
        const val EXTRA_PORT = "extra_port"
        const val EXTRA_CERT_FINGERPRINT = "extra_cert_fingerprint"
        const val EXTRA_FILE_URI = "extra_file_uri"
        /** With ACTION_SEND_FILE: the file answers the Mac's capture request with this id. */
        const val EXTRA_CAPTURE_ID = "extra_capture_id"
        private const val CAPTURE_PROMPT_NOTIFICATION_ID = 4712
        const val EXTRA_DESTINATION_DIR = "extra_destination_dir"
        /** With a shared link in EXTRA_TEXT: open it on the Mac rather than copy it there. */
        const val EXTRA_OPEN_ON_MAC = "extra_open_on_mac"

        const val ACTION_REDISCOVER = "com.airbridge.action.REDISCOVER"
        private const val ACTION_DISCOVERY_BACKSTOP = "com.airbridge.action.DISCOVERY_BACKSTOP"
        private const val PENDING_NOTIFICATIONS_MAX = 10
        private const val PENDING_NOTIFICATION_MAX_AGE_MS = 120_000L

        // Shared state observable by UI
        val isConnected = MutableStateFlow(false)
        val connectedDeviceName = MutableStateFlow<String?>(null)
        val connectedHost = MutableStateFlow<String?>(null)
        val mirrorPortFlow = MutableStateFlow<Int?>(null)   // Mac mirror server port (phone-initiated reverse mirror)
        val macInfo = MutableStateFlow<com.airbridge.protocol.MacInfo?>(null)
        val macWallpaper = MutableStateFlow<String?>(null)  // base64 JPEG
        val connectedSince = MutableStateFlow<Long?>(null)
        val recentActivity = MutableStateFlow<List<ActivityItem>>(emptyList())

        // Headphone handoff: where the Mac says its headphones are, and the
        // local takeover progress (drives the Home button state).
        val macHeadphoneState = MutableStateFlow<Message.HeadphoneState?>(null)
        val headphoneHandoffPhase = MutableStateFlow(HandoffPhase.IDLE)

        // Stats mirror: bridges StatsStore.stats → here so ViewModel can observe
        // without a Context. Initialised in onCreate() via serviceScope.collect.
        val statsFlow = MutableStateFlow(
            com.airbridge.stats.Stats(
                com.airbridge.stats.StatCounters(),
                com.airbridge.stats.StatCounters()
            )
        )

        private const val ACTIVITY_LOG_KEY = "activity_log"
        private const val ACTIVITY_LIMIT = 50

        /**
         * Visible re-pair guidance (null = no issue). Set when a paired Mac is
         * found but cannot be trusted over TLS (no stored pin, or the
         * advertised certificate differs from the pinned one); cleared on a
         * successful connect or successful pairing. Rendered in MainScreen.
         */
        val pairingIssue = MutableStateFlow<String?>(null)

        // Transfer progress: null = no transfer, 0.0..1.0 = in progress
        val transferProgress = MutableStateFlow<Float?>(null)
        /** Size of the file in transfer, in bytes; 0 while unknown. */
        val transferTotalBytes = MutableStateFlow(0L)
        val transferFileName = MutableStateFlow<String?>(null)
        val transferIsSending = MutableStateFlow(true)  // true = sending, false = receiving
        val httpPort = MutableStateFlow(8766)
        val transferSpeedBps = MutableStateFlow<Long>(0)  // bytes per second
        val transferEtaSeconds = MutableStateFlow<Int>(0)
        val transferSpeedHistory = MutableStateFlow<List<Float>>(emptyList())  // normalized 0-1 speed samples

        // Mac Files Browser state — populated by requestMacFilesList/inbound handlers
        val macFilesPath = MutableStateFlow("")
        val macFilesEntries = MutableStateFlow<List<com.airbridge.protocol.FileEntry>>(emptyList())
        val macFilesTotal = MutableStateFlow(0)
        val macFilesPage = MutableStateFlow(0)
        val macFilesNeedsPermission = MutableStateFlow(false)
        val macFilesLoading = MutableStateFlow(false)
        /** Path of the last listing the Mac actually answered; an empty list only means "empty folder" for this path. */
        val macFilesLoadedPath = MutableStateFlow<String?>(null)
        val macFilesThumbnails = MutableStateFlow<Map<String, String>>(emptyMap())
        val macFolderStats = MutableStateFlow<Map<String, Triple<Int, Int, Long>>>(emptyMap())
        // Names of files successfully downloaded from the Mac this session. The Files
        // screen compares this against a per-folder baseline, so a row shows the "done"
        // check only for files finished while that folder was open (and the download
        // button returns after leaving). A StateFlow (not an event) so concurrent
        // completions can never be missed.
        val macDownloadedNames = MutableStateFlow<Set<String>>(emptySet())
        // Per-file download progress (filename -> 0..1) so several rows can each show
        // their own progress at once — the single transferProgress can't represent
        // concurrent Mac-file downloads.
        val macDownloadProgress = MutableStateFlow<Map<String, Float>>(emptyMap())
        // Files whose last download attempt failed (Mac never confirmed the
        // transfer, or the stream broke). The row shows an error badge until
        // the user retries by tapping it again.
        val macDownloadFailedNames = MutableStateFlow<Set<String>>(emptySet())
        private val pendingMacDownloads = java.util.concurrent.ConcurrentHashMap<String, String>() // transferId -> filename

        /**
         * A Mac file fetched for viewing or sharing rather than saving: it goes
         * to the app cache (no Downloads entry, no notifications). [file] is set
         * once it has arrived; [share] asks the UI to hand it to the share sheet
         * instead of showing the viewer.
         */
        data class MacPreview(
            val path: String,
            val name: String,
            val progress: Float = 0f,
            val file: String? = null,
            val failed: Boolean = false,
            val share: Boolean = false,
        )
        val macPreview = MutableStateFlow<MacPreview?>(null)
        private val pendingMacPreviews = java.util.concurrent.ConcurrentHashMap<String, String>() // transferId -> path

        fun addActivity(context: Context, item: ActivityItem) {
            // Atomic read-modify-write: callers run on arbitrary threads
            // (WebSocket callbacks, IO coroutines, main thread).
            val next = recentActivity.updateAndGet { current ->
                (listOf(item) + current).take(ACTIVITY_LIMIT)
            }
            val arr = org.json.JSONArray()
            next.forEach { a ->
                arr.put(
                    org.json.JSONObject()
                        .put("type", a.type)
                        .put("description", a.description)
                        .put("timestamp", a.timestamp)
                )
            }
            context.getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE)
                .edit { putString(ACTIVITY_LOG_KEY, arr.toString()) }
        }

        fun loadActivityLog(context: Context) {
            val json = context.getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE)
                .getString(ACTIVITY_LOG_KEY, "[]") ?: "[]"
            try {
                val arr = org.json.JSONArray(json)
                recentActivity.value = (0 until arr.length()).map { i ->
                    val o = arr.getJSONObject(i)
                    ActivityItem(o.getString("type"), o.getString("description"), o.getLong("timestamp"))
                }
            } catch (e: Exception) {
                Log.w(TAG, "loadActivityLog: failed to parse activity log", e)
            }
        }

        // Reference to the running instance for the static helpers below
        @Volatile
        private var instance: AirbridgeService? = null

        fun sendClipboardToMac(contentType: ContentType, data: String, openOnMac: Boolean = false) {
            val svc = instance ?: run {
                Log.w(TAG, "sendClipboardToMac: service not running")
                return
            }
            if (!svc.webSocketClient.isConnected) return
            val msg = Message.ClipboardUpdate(
                sourceId = svc.deviceId,
                contentType = contentType,
                data = data,
                open = openOnMac
            )
            svc.webSocketClient.send(msg)
            // A link opened on the Mac never touches its clipboard, so it is
            // not a clipboard sync for the Home card or the statistics.
            if (openOnMac) {
                Log.d(TAG, "Sent link to open on the Mac")
                return
            }
            svc.recordClipboardSent(data)
        }

        fun sendPing() {
            instance?.sendPing()
        }

        /** Re-request the Mac's live system info (for the Home monitor refresh). */
        /** Settings removed a paired Mac: notify it and drop the session if it is the current one. */
        fun unpairMac(fingerprint: String) {
            instance?.unpairMac(fingerprint)
        }

        /** Outcome of a Mac-requested photo deletion (from the consent activity). */
        fun reportGalleryDelete(photoId: String, success: Boolean, error: String?) {
            val svc = instance ?: return
            if (svc.webSocketClient.isConnected) {
                svc.webSocketClient.send(Message.GalleryDeleteResponse(photoId, success, error))
            }
        }

        fun requestMacInfo() {
            val svc = instance ?: return
            if (svc.webSocketClient.isConnected) svc.webSocketClient.send(Message.MacInfoRequest)
        }

        /** Most z NotificationRelayService: wyślij powiadomienie na Maca, gdy połączony. */
        fun sendCaptureCancelled(requestId: String) {
            val svc = instance ?: return
            if (requestId.isEmpty() || !svc.webSocketClient.isConnected) return
            svc.webSocketClient.send(Message.CaptureCancelled(requestId))
        }

        /** The capture screen came up: the "tap to scan" fallback is no longer needed. */
        fun dismissCapturePrompt(context: Context) {
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .cancel(CAPTURE_PROMPT_NOTIFICATION_ID)
        }

        fun sendCallIncoming(callId: String, caller: String, canAnswer: Boolean, canDecline: Boolean) {
            val svc = instance ?: return
            if (!svc.webSocketClient.isConnected) return
            svc.webSocketClient.send(Message.CallIncoming(callId, caller, canAnswer, canDecline))
        }

        fun sendCallActive(callId: String) {
            val svc = instance ?: return
            if (!svc.webSocketClient.isConnected) return
            svc.webSocketClient.send(Message.CallActive(callId))
        }

        fun sendCallEnded(callId: String) {
            val svc = instance ?: return
            if (!svc.webSocketClient.isConnected) return
            svc.webSocketClient.send(Message.CallEnded(callId))
        }

        /** Not queued without a Mac: the current ones are sent once it connects. */
        fun sendLiveUpdate(update: Message.LiveUpdate) {
            val svc = instance ?: return
            if (svc.webSocketClient.isConnected) svc.webSocketClient.send(update)
        }

        fun sendLiveUpdateEnded(key: String) {
            val svc = instance ?: return
            if (svc.webSocketClient.isConnected) svc.webSocketClient.send(Message.LiveUpdateEnded(key))
        }

        fun relayNotification(
            packageName: String, appName: String, title: String, text: String,
            timestamp: Long, appIcon: String, notificationKey: String = "", canReply: Boolean = false
        ) {
            val svc = instance ?: return
            val message = Message.NotificationPosted(packageName, appName, title, text, timestamp, appIcon, notificationKey, canReply)
            if (!svc.webSocketClient.isConnected) {
                // The Mac is wanted but not connected: keep the notification
                // for a moment and look for the Mac soon (rate limited).
                svc.mainScope.launch {
                    svc.queuePendingNotification(message)
                    svc.discoveryScheduler.trigger(DiscoveryScheduler.Trigger.DEMAND)
                }
                return
            }
            svc.webSocketClient.send(message)
        }

        @Volatile
        var scannedPairRequest: PendingPairRequest? = null

        val pairingState = MutableStateFlow<PairingState>(PairingState.Idle)

        /** How long the Mac may take to answer a scanned code before pairing is given up. */
        private const val PAIRING_TIMEOUT_MS = 25_000L

        /** TLS pin of the live connection — for external call sites (UI/
         *  Activities, e.g. screen share) that launch their own pinned clients
         *  to the same Mac; code inside the service reads
         *  `webSocketClient.certFingerprintInUse` directly. */
        fun certFingerprintInUse(): String =
            instance?.webSocketClient?.certFingerprintInUse ?: ""

        // --- Mac Files Browser send methods ---

        fun requestMacFilesList(
            path: String, page: Int = 0, sortBy: String, sortDir: String,
            foldersFirst: Boolean, query: String
        ) {
            // Loading first: the screen must never see the new path with an
            // empty list and no load in flight, or it shows "empty folder".
            macFilesLoading.value = true
            if (page == 0) {
                macFilesPath.value = path
                macFilesEntries.value = emptyList()
                // Thumbnails/folder-stats are keyed by full path (globally unique), so
                // they are NOT cleared on navigation — returning to a folder shows its
                // previews instantly instead of falling back to placeholder icons.
            }
            macFilesLoading.value = true
            instance?.webSocketClient?.send(
                Message.MacFilesListRequest(path, page, 200, sortBy, sortDir, foldersFirst, query)
            )
        }

        fun requestMacFileThumbnail(path: String) {
            instance?.webSocketClient?.send(Message.MacFileThumbnailRequest(path))
        }

        fun requestMacFolderStats(path: String) {
            instance?.webSocketClient?.send(Message.MacFolderStatsRequest(path))
        }

        fun downloadMacFile(path: String) {
            instance?.startMacFileDownload(path)
        }

        /** Fetches a Mac file into the cache to view it ([share] = false) or share it. */
        fun previewMacFile(path: String, share: Boolean = false) {
            instance?.startMacFilePreview(path, share)
        }

        /** Closes the viewer and drops the cached copy. */
        fun closeMacPreview() {
            macPreview.value = null
            instance?.clearPreviewCache()
        }

        /** Saves the file shown in the viewer into the download folder, like a normal download. */
        fun saveMacPreview() {
            val preview = macPreview.value ?: return
            val file = preview.file?.let { java.io.File(it) } ?: return
            instance?.let { service ->
                service.serviceScope.launch {
                    val copy = java.io.File(service.cacheDir, "preview-save-${System.nanoTime()}")
                    file.copyTo(copy, overwrite = true)
                    if (service.finalizeReceivedFile(preview.name, copy)) {
                        macDownloadedNames.update { it + preview.name }
                    }
                }
            }
        }
    }

    /** Pairing data captured from a scanned QR code, consumed once the WebSocket connects. */
    data class PendingPairRequest(
        val deviceName: String,
        val phonePublicKeyBase64: String,
        val pairingToken: String,
        /** The Mac's public key as scanned from the QR code — trust anchor for PairResponse. */
        val expectedMacPublicKeyBase64: String,
        /** SHA-256 hex of the Mac's TLS certificate DER, from the same QR. */
        val certFingerprint: String
    )

    private val deviceId: String = UUID.randomUUID().toString()

    private lateinit var webSocketClient: WebSocketClient
    private lateinit var clipboardSync: ClipboardSync
    private val clipboardReader by lazy { ClipboardReader(this) }
    private lateinit var nsdDiscovery: NsdDiscovery
    private lateinit var networkMonitor: NetworkMonitor

    // Discovery runs in short windows (see DiscoveryScheduler). Everything
    // about the windows lives on the main thread: mainScope is the
    // scheduler's scope, and callers on other threads post to it.
    private val mainScope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
    private lateinit var discoveryScheduler: DiscoveryScheduler
    private lateinit var discoveryWakeLock: android.os.PowerManager.WakeLock
    private var discoveryReceiver: android.content.BroadcastReceiver? = null
    private var backstopIntent: android.app.PendingIntent? = null

    /**
     * Notifications posted while the Mac is not connected, relayed once it
     * is (newest kept, stale ones dropped). The notification that makes the
     * phone look for the Mac would otherwise be lost. Main thread only.
     */
    private val pendingNotifications = ArrayDeque<Pair<Long, Message.NotificationPosted>>()

    /** Where the paired Mac was last found, for a direct (unicast) reconnect without mDNS. */
    private data class MacEndpoint(
        val host: String,
        val port: Int,
        val fingerprint: String,
        val certFingerprint: String,
        val deviceName: String,
        val httpPort: Int,
        val mirrorPort: Int?,
    )

    private data class PairingTarget(val host: String, val port: Int, val certFingerprint: String)

    @Volatile
    private var lastMacEndpoint: MacEndpoint? = null
    private val serviceScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    // Serializes Mac-file downloads — one /send transfer at a time (the Mac drops
    // concurrent streams, and the shared progress/notification state is single-slot).
    private val downloadMutex = Mutex()
    private val httpFileUploader = HttpFileUploader()
    private val httpFileDownloader = HttpFileDownloader()
    private val httpFileServer = HttpFileServer()
    private lateinit var galleryProvider: GalleryProvider
    private val filesProvider by lazy { FilesProvider(applicationContext) }
    private val statsStore by lazy { com.airbridge.stats.StatsStore(applicationContext) }
    private lateinit var smsProvider: SmsProvider
    private lateinit var smsWatcher: SmsWatcher
    private lateinit var keyManager: com.airbridge.security.KeyManager
    private lateinit var pairedDeviceStore: com.airbridge.security.PairedDeviceStore
    private var currentMirrorPort: Int? = null
    private lateinit var headphoneManager: HeadphoneManager
    @Volatile
    private var pendingRelease: CompletableDeferred<Message.HeadphoneReleaseResponse>? = null

    /** Auto-clears a FAILED handoff phase back to IDLE (see [failHandoff]). */
    private var handoffFailResetJob: kotlinx.coroutines.Job? = null

    /** Enter the FAILED handoff phase and schedule its return to IDLE, so the
     *  error text on Home is visible for a beat but never sticks around. */
    private fun failHandoff() {
        headphoneHandoffPhase.value = HandoffPhase.FAILED
        handoffFailResetJob?.cancel()
        handoffFailResetJob = serviceScope.launch { autoClearFailedHandoff(headphoneHandoffPhase) }
    }

    // Playback-driven auto-switch: whether THIS phone currently has any active
    // audio playback (music, video, etc.), independent of headphone routing.
    @Volatile
    private var localAudioActive = false
    private var playbackCallbackRegistered = false
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val audioManager by lazy {
        getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
    }
    private val audioPlaybackCallback = object : android.media.AudioManager.AudioPlaybackCallback() {
        override fun onPlaybackConfigChanged(configs: MutableList<android.media.AudioPlaybackConfiguration>?) {
            // Gate on isMusicActive too — activePlaybackConfigurations alone
            // fires for system sounds (e.g. a notification ding), which would
            // otherwise trigger an unwanted auto-steal of the headphones. This
            // is about actual media playback, not incidental system audio.
            val nowActive = audioManager.activePlaybackConfigurations.isNotEmpty() && audioManager.isMusicActive
            if (nowActive == localAudioActive) return
            val wasActive = localAudioActive
            localAudioActive = nowActive
            resendHeadphoneStateOnAudioChange()
            if (nowActive && !wasActive) {
                maybeAutoSwitch()
            }
        }
    }

    // Cooldowns (elapsedRealtime-based): re-armed on every successful handoff
    // completion so the auto-switch engine doesn't fight a just-finished
    // handoff (manual or automatic) or steal the headphones back too soon.
    @Volatile
    private var lastHandoffAtMs = -100_000L
    @Volatile
    private var lastManualHandoffAtMs = -100_000L

    // Last time the ask-first switch prompt was posted (elapsedRealtime).
    // Doubles as de-dup (don't re-post while one from the last 30s could
    // still be showing) and as a cooldown so the engine doesn't nag.
    @Volatile
    private var lastPromptAtMs = -100_000L

    private fun headphonePrefs() = getSharedPreferences("airbridge_prefs", MODE_PRIVATE)

    private fun headphoneHandoffEnabled() =
        headphonePrefs().getBoolean("headphone_handoff_enabled", false)

    /**
     * The pair request sent on this connection and not answered yet. It holds
     * what the PairResponse is checked against (the Mac's key from the QR code;
     * a mismatch means an active MITM substituted its own) and what is stored
     * with the Mac once it accepts.
     */
    @Volatile
    private var sentPairRequest: PendingPairRequest? = null

    /**
     * Goes out when the next socket opens. Taken over from [scannedPairRequest]
     * only once the previous socket is gone: a reconnect opening just then
     * would send the one-time token over a connection about to be dropped.
     */
    @Volatile
    private var pendingPairRequest: PendingPairRequest? = null

    /** The address in the scanned code. Main thread only. */
    private var pairingTarget: PairingTarget? = null
    private var pairingTimeoutJob: Job? = null

    /** Fingerprint of the paired Mac the current connection attempt targets. */
    @Volatile
    private var connectingFingerprint: String? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        ResumeReceiver.setStoppedByUser(this, false)

        createNotificationChannel()
        startForegroundWithNotification("AirBridge", getString(com.airbridge.R.string.notification_running_background))

        // Widgets show whether the Mac is connected: redraw them when that changes.
        serviceScope.launch {
            isConnected.collect { com.airbridge.widget.refreshAllWidgets(this@AirbridgeService) }
        }

        // Direct Share: keep the paired Macs in the share sheet in step with
        // pairing and unpairing (the revision bumps on every change).
        serviceScope.launch {
            com.airbridge.security.PairedDeviceStore.revision.collect {
                com.airbridge.share.MacShareShortcuts.update(this@AirbridgeService)
            }
        }

        webSocketClient = WebSocketClient()
        clipboardSync = ClipboardSync(this)
        nsdDiscovery = NsdDiscovery(this)
        networkMonitor = NetworkMonitor(
            this,
            onNetworkChanged = { onNetworkChanged() },
            onLocalNetworkAvailable = {
                if (::discoveryScheduler.isInitialized) {
                    discoveryScheduler.trigger(DiscoveryScheduler.Trigger.NETWORK_CHANGED)
                }
            },
        )
        galleryProvider = GalleryProvider(contentResolver)
        smsProvider = SmsProvider(applicationContext)
        smsWatcher = SmsWatcher(
            applicationContext,
            onSmsChanged = { if (isConnected.value) webSocketClient.send(Message.SmsChanged) },
            onContactsChanged = { smsProvider.forgetNames() },
        ).apply { start() }
        keyManager = com.airbridge.security.KeyManager(this)
        pairedDeviceStore = com.airbridge.security.PairedDeviceStore(this)
        headphoneManager = HeadphoneManager(this).apply {
            selectedAddress = headphonePrefs().getString("headphone_address", null)
            onStateChanged = { connected, address, name ->
                if (headphoneHandoffEnabled() && isConnected.value) {
                    Log.d(TAG, "Headphone state -> Mac: connected=$connected ($name)")
                    webSocketClient.send(Message.HeadphoneState(connected, address, name, audioActive = localAudioActive))
                }
            }
            if (headphoneHandoffEnabled()) start()
        }
        updatePlaybackCallbackRegistration()

        loadActivityLog(applicationContext)
        // Bridge StatsStore.stats → companion statsFlow so the ViewModel can
        // observe stats without holding a Context reference.
        serviceScope.launch {
            statsStore.stats.collect { statsFlow.value = it }
        }
        setupWebSocketCallbacks()
        setupClipboardSync()
        setupNsdDiscovery()
        setupHttpFileServer()
        networkMonitor.start()
        startDiscoveryScheduler()
    }

    /**
     * Looks for the Mac in short windows while disconnected (see
     * [DiscoveryScheduler]): the multicast lock that mDNS needs makes every
     * multicast packet on the network wake the CPU, so it is held only while a
     * window is open. Each window also tries the last known address directly.
     * Windows open at once on service start, a network change, the app coming
     * to the foreground, the screen turning on and a dropped session; otherwise
     * the pauses between them grow while the Mac stays out of reach.
     */
    private fun startDiscoveryScheduler() {
        discoveryWakeLock = (getSystemService(Context.POWER_SERVICE) as android.os.PowerManager)
            .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "AirBridge:discovery")
            .apply { setReferenceCounted(false) }
        discoveryScheduler = DiscoveryScheduler(
            scope = mainScope,
            now = { android.os.SystemClock.elapsedRealtime() },
            hooks = object : DiscoveryScheduler.Hooks {
                override fun isConnected() = isConnected.value

                override fun openWindow() {
                    // Off Wi-Fi and Ethernet the Mac cannot be reached: no
                    // locks, no mDNS, no connection attempts to a LAN address
                    // over mobile data. A local network coming up opens a
                    // window by itself (NetworkMonitor).
                    if (!networkMonitor.hasLocalNetwork) {
                        Log.d(TAG, "Discovery window skipped: no Wi-Fi or Ethernet network")
                        return
                    }
                    // Keeps the CPU up so the window ends on time and the
                    // multicast lock is not held on while the phone sleeps.
                    // The timeout is a safety net; closeWindow() releases it.
                    discoveryWakeLock.acquire(DiscoveryScheduler.WINDOW_MS + 5_000L)
                    probeLastMacEndpoint()
                    nsdDiscovery.restart()
                }

                override fun closeWindow() {
                    nsdDiscovery.stopDiscovery()
                    if (discoveryWakeLock.isHeld) discoveryWakeLock.release()
                }

                override fun armBackstop() {
                    val pending = backstopIntent ?: return
                    // Inexact and allowed in Doze: no exact-alarm permission,
                    // and the system may batch it, which is fine for an upper bound.
                    (getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager).setAndAllowWhileIdle(
                        android.app.AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        android.os.SystemClock.elapsedRealtime() + DiscoveryScheduler.BACKSTOP_MS,
                        pending,
                    )
                }

                override fun disarmBackstop() {
                    val pending = backstopIntent ?: return
                    (getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager).cancel(pending)
                }
            },
        )

        mainScope.launch {
            var wasConnected = false
            isConnected.collect { connected ->
                if (connected) {
                    discoveryScheduler.onConnected()
                    flushPendingNotifications()
                } else if (wasConnected) {
                    // Posted to the next turn of the main loop: whoever just
                    // dropped the session (unpairing in Settings, the Mac
                    // unpairing us) finishes its cleanup first, so the
                    // window's unicast probe does not reconnect to a Mac that
                    // is being removed.
                    mainScope.launch(Dispatchers.Main) {
                        if (!isConnected.value) {
                            discoveryScheduler.trigger(DiscoveryScheduler.Trigger.CONNECTION_LOST)
                        }
                    }
                }
                wasConnected = connected
            }
        }

        val receiver = object : android.content.BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.action) {
                    Intent.ACTION_SCREEN_ON ->
                        discoveryScheduler.trigger(DiscoveryScheduler.Trigger.SCREEN_ON)
                    ACTION_DISCOVERY_BACKSTOP ->
                        discoveryScheduler.trigger(DiscoveryScheduler.Trigger.BACKSTOP)
                }
            }
        }
        val filter = android.content.IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(ACTION_DISCOVERY_BACKSTOP)
        }
        // Not exported: the screen-on broadcast comes from the system, the
        // backstop from this app's own alarm.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(receiver, filter)
        }
        discoveryReceiver = receiver
        backstopIntent = android.app.PendingIntent.getBroadcast(
            this,
            0,
            Intent(ACTION_DISCOVERY_BACKSTOP).setPackage(packageName),
            android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_UPDATE_CURRENT,
        )

        discoveryScheduler.trigger(DiscoveryScheduler.Trigger.START)
    }

    /**
     * Within a discovery window: connect straight to the address the paired
     * Mac had last time. Works when mDNS is slow or filtered and the Mac kept
     * its address. Skipped while any socket is open or being opened (a
     * pairing in progress, or the WebSocket's own retry) so it never cuts one.
     */
    /** Main thread only. */
    private fun queuePendingNotification(message: Message.NotificationPosted) {
        val now = android.os.SystemClock.elapsedRealtime()
        if (message.notificationKey.isNotEmpty()) {
            pendingNotifications.removeAll { it.second.notificationKey == message.notificationKey }
        }
        pendingNotifications.addLast(now to message)
        while (pendingNotifications.size > PENDING_NOTIFICATIONS_MAX) pendingNotifications.removeFirst()
    }

    /** Main thread only. Sends what is still fresh once the session is authenticated. */
    private fun flushPendingNotifications() {
        val cutoff = android.os.SystemClock.elapsedRealtime() - PENDING_NOTIFICATION_MAX_AGE_MS
        pendingNotifications.forEach { (queuedAt, message) ->
            if (queuedAt >= cutoff) webSocketClient.send(message)
        }
        pendingNotifications.clear()
    }

    private fun probeLastMacEndpoint() {
        val endpoint = lastMacEndpoint ?: return
        if (isPairing || webSocketClient.hasSocket) return
        // False only after a deliberate disconnect or a rejected auth: then
        // only a fresh mDNS find (or the user) brings the connection back.
        if (!webSocketClient.shouldReconnect) return
        val device = pairedDeviceStore.findByFingerprint(endpoint.fingerprint)
        if (device == null || device.certFingerprint.isEmpty() || device.certFingerprint != endpoint.certFingerprint) {
            lastMacEndpoint = null
            return
        }
        Log.d(TAG, "Discovery window: trying ${endpoint.deviceName} at its last address ${endpoint.host}:${endpoint.port}")
        connectToMac(endpoint)
    }

    private val isPairing: Boolean get() = pairingState.value is PairingState.InProgress

    /** Main thread. Clears the way for a pair request and limits how long it may take. */
    private fun beginPairingAttempt(target: PairingTarget, request: PendingPairRequest) {
        pairingTimeoutJob?.cancel()
        // A session with the same Mac would make connect() a no-op, and the
        // request, which goes out when a socket opens, would never leave.
        pendingPairRequest = null
        webSocketClient.forgetHost()
        sentPairRequest = null
        clearSessionState()
        connectedDeviceName.value = null
        // Another Mac's: "not paired" from this one must not remove that one.
        connectingFingerprint = null
        pairingTarget = target
        pairingState.value = PairingState.InProgress
        pendingPairRequest = request
        pairingTimeoutJob = mainScope.launch {
            delay(PAIRING_TIMEOUT_MS)
            // Reached but silent: Mac apps up to 3.7.0 do not answer a code they reject.
            failPairing(if (sentPairRequest != null) PairingFailure.REJECTED else PairingFailure.UNREACHABLE)
        }
    }

    /** Ends the pairing in progress, if any, and goes back to looking for Macs paired earlier. */
    private fun failPairing(reason: PairingFailure) {
        if (!pairingState.compareAndSet(PairingState.InProgress, PairingState.Failed(reason))) return
        Log.w(TAG, "Pairing failed: $reason")
        pairingTimeoutJob?.cancel()
        pendingPairRequest = null
        sentPairRequest = null
        webSocketClient.forgetHost()
        clearSessionState()
        connectedHost.value = null
        connectedDeviceName.value = null
        // Finds made while pairing were ignored: the discovery starts afresh.
        mainScope.launch { discoveryScheduler.trigger(DiscoveryScheduler.Trigger.NETWORK_CHANGED) }
    }

    private fun connectToMac(endpoint: MacEndpoint) {
        connectingFingerprint = endpoint.fingerprint
        connectedHost.value = endpoint.host
        connectedDeviceName.value = endpoint.deviceName
        Companion.httpPort.value = endpoint.httpPort
        currentMirrorPort = endpoint.mirrorPort
        Companion.mirrorPortFlow.value = endpoint.mirrorPort
        webSocketClient.shouldReconnect = true
        webSocketClient.connect(endpoint.host, endpoint.port, endpoint.certFingerprint)
    }

    /**
     * The Mac's headphone state and any in-flight handoff belong to the
     * connection that just went away — clear them so the Home screen doesn't
     * show stale state (or a spinner that will never resolve) against nothing.
     */
    private fun clearHeadphoneHandoffState() {
        macHeadphoneState.value = null
        handoffFailResetJob?.cancel()
        if (headphoneHandoffPhase.value != HandoffPhase.IDLE) {
            headphoneHandoffPhase.value = HandoffPhase.IDLE
        }
        // The switch prompt (if any) refers to a handoff on this connection —
        // stale once it's gone.
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
            .cancel(HEADPHONE_PROMPT_NOTIFICATION_ID)
    }

    /** Zlicza czas trwającej sesji do statystyk i czyści znacznik startu. Idempotentne. */
    private fun recordAndClearConnectedSince() {
        val since = connectedSince.value ?: return
        val secs = (System.currentTimeMillis() - since) / 1000
        if (secs > 0) statsStore.recordConnectedTime(secs)
        connectedSince.value = null
    }

    /**
     * Called when the device switches to a different network (e.g. work Wi-Fi
     * -> home Wi-Fi). The cached host is now on an unreachable network, so we
     * forget it and re-run discovery to find the peer's new address.
     *
     * Runs on the main thread — NetworkMonitor registers its callback with a
     * main-looper Handler, so NsdManager calls and client state mutations here
     * never happen on a binder thread.
     */
    private fun onNetworkChanged() {
        Log.d(TAG, "Network changed — forgetting stale host and restarting discovery")
        // The code may already be used up: only a new scan can help.
        if (sentPairRequest != null) failPairing(PairingFailure.UNREACHABLE)
        webSocketClient.forgetHost()
        connectedHost.value = null
        recordAndClearConnectedSince()
        isConnected.value = false
        val target = pairingTarget
        if (isPairing && target != null) {
            // Discovery leaves a pairing alone, so nothing else would try the
            // scanned address again on the new network.
            connectToPairingTarget(target)
        }
        discoveryScheduler.trigger(DiscoveryScheduler.Trigger.NETWORK_CHANGED)
    }

    private fun connectToPairingTarget(target: PairingTarget) {
        connectedHost.value = target.host
        webSocketClient.shouldReconnect = true
        webSocketClient.connect(target.host, target.port, target.certFingerprint)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START_DISCOVERY -> {
                Log.d(TAG, "Discovery requested by the app")
                discoveryScheduler.trigger(DiscoveryScheduler.Trigger.START)
            }
            ACTION_REDISCOVER -> {
                // App came to the foreground. If we're already connected this is
                // a no-op; otherwise open a discovery window now instead of
                // waiting out the pause, so opening the app feels like it
                // reconnects on the spot.
                if (!isConnected.value) {
                    Log.d(TAG, "Foreground rediscover requested — opening a discovery window")
                    discoveryScheduler.trigger(DiscoveryScheduler.Trigger.APP_FOREGROUND)
                }
            }
            ACTION_CONNECT -> {
                val host = intent.getStringExtra(EXTRA_HOST)
                val port = intent.getIntExtra(EXTRA_PORT, 0)
                val certFingerprint = intent.getStringExtra(EXTRA_CERT_FINGERPRINT) ?: ""
                if (host != null && port != 0) {
                    Log.d(TAG, "Connecting directly to $host:$port")
                    // Not decided by pairingState: an earlier attempt may have
                    // timed out since the scan and marked this one as failed.
                    scannedPairRequest?.let { scanned ->
                        scannedPairRequest = null
                        beginPairingAttempt(PairingTarget(host, port, certFingerprint), scanned)
                    }
                    connectedHost.value = host
                    webSocketClient.shouldReconnect = true
                    webSocketClient.connect(host, port, certFingerprint)
                } else {
                    Log.w(TAG, "ACTION_CONNECT missing host or port")
                }
            }
            ACTION_SEND_FILE -> {
                val uri: Uri? = IntentCompat.getParcelableExtra(intent, EXTRA_FILE_URI, Uri::class.java) ?: intent.data
                val text: String? = intent.getStringExtra(Intent.EXTRA_TEXT)
                val destinationDir: String? = intent.getStringExtra(EXTRA_DESTINATION_DIR)
                if (uri != null) {
                    Log.d(TAG, "File transfer requested: $uri (destinationDir=$destinationDir)")
                    handleSendFile(uri, destinationDir, intent.getStringExtra(EXTRA_CAPTURE_ID))
                } else if (!text.isNullOrEmpty()) {
                    Log.d(TAG, "Text share requested (${text.length} chars)")
                    sendClipboardToMac(ContentType.PLAIN_TEXT, text, openOnMac = intent.getBooleanExtra(EXTRA_OPEN_ON_MAC, false))
                }
            }
            ACTION_ACCEPT_FILE -> {
                val transferId = intent.getStringExtra("transferId")
                if (transferId != null) {
                    val offer = pendingOffers.remove(transferId)
                    val notifId = (transferId.hashCode() and 0x7FFFFFFF) % 100000 + 100
                    (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId)
                    if (offer != null) {
                        Log.d(TAG, "File accepted: ${offer.filename}")
                        webSocketClient.send(Message.FileTransferAccept(transferId))
                        // INVERTED MAC→PHONE FLOW (see HttpFileDownloader
                        // docs): instead of waiting for Mac to POST to our
                        // HttpFileServer on 8767 (blocked by macOS Local
                        // Network Privacy for ad-hoc signed apps), we
                        // fetch the file from Mac's HTTP server via GET.
                        // We make the outbound connection — Android has
                        // no LNP restriction — so the transfer always
                        // succeeds on the first try.
                        if (connectedHost.value != null) {
                            serviceScope.launch { downloadAcceptedOffer(offer) }
                        } else {
                            Log.w(TAG, "ACCEPT_FILE: no host, cannot download")
                        }
                    }
                }
            }
            ACTION_REJECT_FILE -> {
                val transferId = intent.getStringExtra("transferId")
                if (transferId != null) {
                    val offer = pendingOffers.remove(transferId)
                    val notifId = (transferId.hashCode() and 0x7FFFFFFF) % 100000 + 100
                    val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.cancel(notifId)
                    if (offer != null) {
                        Log.d(TAG, "File rejected: ${offer.filename}")
                        webSocketClient.send(Message.FileTransferReject(transferId))
                        val notif = Notification.Builder(this, CHANNEL_FILES_ID)
                            .setContentTitle(getString(com.airbridge.R.string.notification_title_file_rejected))
                            .setContentText(offer.filename)
                            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                            .setContentIntent(openAppPendingIntent())
                            .setAutoCancel(true)
                            .build()
                        manager.notify(3, notif)
                    }
                }
            }
            ACTION_ACCEPT_BATCH -> {
                val batchId = intent.getStringExtra(EXTRA_BATCH_ID) ?: return START_STICKY
                val batch = pendingBatches.remove(batchId)
                (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(offerNotificationId(batchId))
                if (batch != null) {
                    Log.d(TAG, "Batch accepted: ${batch.files.size} files")
                    webSocketClient.send(Message.FileTransferAccept(batchId))
                    if (connectedHost.value != null) {
                        // One file after another, in the Mac's order — the
                        // transfer card and progress notification are
                        // single-slot. A failure or cancel stops the rest.
                        serviceScope.launch {
                            val count = batch.files.size
                            for ((index, file) in batch.files.withIndex()) {
                                val label = getString(com.airbridge.R.string.notification_batch_file_position,
                                    file.filename, index + 1, count)
                                if (!downloadAcceptedOffer(file, label)) break
                            }
                        }
                    } else {
                        Log.w(TAG, "ACCEPT_BATCH: no host, cannot download")
                    }
                }
            }
            ACTION_REJECT_BATCH -> {
                val batchId = intent.getStringExtra(EXTRA_BATCH_ID) ?: return START_STICKY
                val batch = pendingBatches.remove(batchId)
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(offerNotificationId(batchId))
                if (batch != null) {
                    Log.d(TAG, "Batch rejected: ${batch.files.size} files")
                    webSocketClient.send(Message.FileTransferReject(batchId))
                    val notif = Notification.Builder(this, CHANNEL_FILES_ID)
                        .setContentTitle(getString(com.airbridge.R.string.notification_title_files_rejected))
                        .setContentText(resources.getQuantityString(
                            com.airbridge.R.plurals.files_count, batch.files.size, batch.files.size))
                        .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                        .setContentIntent(openAppPendingIntent())
                        .setAutoCancel(true)
                        .build()
                    manager.notify(3, notif)
                }
            }
            ACTION_CANCEL_TRANSFER -> {
                // Incoming (Mac→phone) download: abort the blocking GET —
                // the download coroutine sees the failed call, and because
                // `cancelled` is set it cleans up silently instead of posting
                // the receive-error notification.
                val incoming = incomingDownload
                if (incoming != null) {
                    Log.d(TAG, "Cancelling incoming download ${incoming.filename}")
                    incoming.cancelled = true
                    incoming.call?.cancel()
                    // Tell the Mac to drop its /send registration for this
                    // transfer instead of waiting for the socket to die.
                    webSocketClient.send(Message.FileTransferCancel(incoming.transferId))
                }
                // No per-file UI exists for outgoing sends — the transfer card
                // is global — so a cancel tap aborts every in-flight outgoing
                // transfer (relevant when ACTION_SEND_MULTIPLE started several
                // at once), not just one.
                if (outgoingTransfers.isEmpty()) {
                    if (incoming == null) {
                        Log.d(TAG, "ACTION_CANCEL_TRANSFER: no transfer in flight")
                    }
                } else {
                    Log.d(TAG, "Cancelling ${outgoingTransfers.size} outgoing transfer(s)")
                    outgoingTransfers.forEach { (id, entry) ->
                        entry.cancelled = true
                        // Abort the OkHttp call first (thread-safe, aborts a
                        // blocking execute() from any thread); cancelling the
                        // Job only interrupts the coroutine while it's
                        // suspended (i.e. still waiting for accept/reject).
                        entry.call?.cancel()
                        entry.job?.cancel()
                        pendingOutgoingOffers.remove(id)
                        webSocketClient.send(Message.FileTransferCancel(id))
                    }
                    transferIsSending.value = false
                    transferProgress.value = null
                    transferFileName.value = null
                    transferSpeedBps.value = 0
                    transferEtaSeconds.value = 0
                    (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                        .cancel(TRANSFER_NOTIFICATION_ID)
                }
            }
            ACTION_DISCONNECT -> {
                Log.d(TAG, "Disconnecting and stopping service")
                ResumeReceiver.setStoppedByUser(this, true)
                lastMacEndpoint = null
                discoveryScheduler.stop()
                nsdDiscovery.stopDiscovery()
                webSocketClient.disconnect()
                isConnected.value = false
                connectedDeviceName.value = null
                recordAndClearConnectedSince()
                connectedHost.value = null
                clearHeadphoneHandoffState()
                stopSelf()
            }
            ACTION_STOP_RING -> {
                stopRinging()
            }
            ACTION_HEADPHONE_TAKEOVER -> {
                // User confirmed (either the manual button or the ask-first
                // prompt's action) — the question has been answered, drop it.
                (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                    .cancel(HEADPHONE_PROMPT_NOTIFICATION_ID)
                takeoverHeadphones(HandoffTrigger.MANUAL)
            }
            ACTION_HEADPHONE_REFRESH -> refreshHeadphoneConfig()
            ACTION_DEBUG_HEADPHONE_PROMPT -> {
                if (com.airbridge.BuildConfig.DEBUG) postHeadphonePromptNotification()
            }
            ACTION_DEBUG_FAKE_CALL -> {
                if (com.airbridge.BuildConfig.DEBUG) {
                    com.airbridge.notification.DebugCall.ring(this, intent.getStringExtra("caller") ?: "Jan Kowalski")
                }
            }
            ACTION_DEBUG_FAKE_CALL_ANSWERED -> {
                if (com.airbridge.BuildConfig.DEBUG) com.airbridge.notification.DebugCall.answered(this)
            }
            ACTION_DEBUG_FAKE_CALL_END -> {
                if (com.airbridge.BuildConfig.DEBUG) com.airbridge.notification.DebugCall.end(this)
            }
            ACTION_DEBUG_LIVE_UPDATE -> {
                if (com.airbridge.BuildConfig.DEBUG) {
                    com.airbridge.notification.DebugLiveUpdate.post(
                        this, intent.getIntExtra("minutes", 12), intent.getIntExtra("p", 40).coerceIn(0, 100),
                        intent.getStringExtra("kind"), intent.extras
                    )
                }
            }
            ACTION_DEBUG_PROGRESS_NOTIF -> {
                if (com.airbridge.BuildConfig.DEBUG) {
                    val p = intent.getIntExtra("p", 50).coerceIn(0, 100)
                    updateTransferProgress("przyklad.pdf", p.toLong(), 100L)
                }
            }
            ACTION_HEADPHONE_MOVE_BACK -> {
                (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                    .cancel(HEADPHONE_PROMPT_NOTIFICATION_ID)
                webSocketClient.send(Message.HeadphoneTakeoverRequest)
                // Re-arm BOTH cooldowns so the local auto-switch engine
                // doesn't immediately try to grab the headphones back — this
                // is a manual action just as much as the takeover button is.
                val now = android.os.SystemClock.elapsedRealtime()
                lastHandoffAtMs = now
                lastManualHandoffAtMs = now
            }
        }
        return START_STICKY
    }

    /**
     * Re-reads the headphone-handoff prefs so a Settings change takes effect
     * immediately instead of waiting for the next reconnect.
     */
    private fun refreshHeadphoneConfig() {
        val address = headphonePrefs().getString("headphone_address", null)
        val name = headphonePrefs().getString("headphone_name", "") ?: ""
        if (headphoneHandoffEnabled() && address != null) {
            headphoneManager.selectedAddress = address
            headphoneManager.start()
            if (isConnected.value) {
                webSocketClient.send(Message.HeadphoneState(
                    connected = headphoneManager.isConnected(address),
                    address = address,
                    name = name,
                    audioActive = localAudioActive
                ))
            }
        } else {
            headphoneManager.stop()
            // Deliberate exception to the toggle gate: this announces the
            // opt-out itself, so it must send even though handoff is now
            // disabled — otherwise the Mac keeps showing a stale button.
            if (isConnected.value && address != null) {
                webSocketClient.send(Message.HeadphoneState(
                    connected = false,
                    address = address,
                    name = name,
                    audioActive = localAudioActive
                ))
            }
        }
        updatePlaybackCallbackRegistration()
    }

    /** Registers/unregisters [audioPlaybackCallback] to match whether the
     *  handoff feature is currently active — called from onCreate and every
     *  Settings refresh. */
    private fun updatePlaybackCallbackRegistration() {
        val shouldRegister = headphoneHandoffEnabled()
        if (shouldRegister && !playbackCallbackRegistered) {
            audioManager.registerAudioPlaybackCallback(audioPlaybackCallback, mainHandler)
            playbackCallbackRegistered = true
            // Seed from the current state — without this, a service restart
            // that happens mid-playback would report false (no activity)
            // until the next onPlaybackConfigChanged callback fires.
            localAudioActive = audioManager.activePlaybackConfigurations.isNotEmpty() && audioManager.isMusicActive
        } else if (!shouldRegister && playbackCallbackRegistered) {
            audioManager.unregisterAudioPlaybackCallback(audioPlaybackCallback)
            playbackCallbackRegistered = false
        }
    }

    /** Resend the current headphone state (now carrying the fresh
     *  [localAudioActive]) whenever local playback activity flips, subject to
     *  the same gating as every other HeadphoneState send site. */
    private fun resendHeadphoneStateOnAudioChange() {
        val address = headphoneManager.selectedAddress ?: return
        if (!headphoneHandoffEnabled() || !isConnected.value) return
        webSocketClient.send(Message.HeadphoneState(
            connected = headphoneManager.isConnected(address),
            address = address,
            name = headphonePrefs().getString("headphone_name", "") ?: "",
            audioActive = localAudioActive
        ))
    }

    /**
     * Ask-first switch engine: on the rising edge of local playback, ask the
     * user (via a heads-up prompt) whether to pull the headphones over from
     * the Mac if it's holding them idle. Never switches silently — the user
     * confirms with the prompt's action. Bails out on any of the standard
     * gates (feature/pref off, no headphones connected, Mac not holding them,
     * Mac itself already playing, an in-flight handoff, either handoff
     * cooldown still active, or a prompt cooldown) — see Global Constraints
     * in the auto-switch plan for the full rationale.
     */
    private fun maybeAutoSwitch() {
        if (!headphoneHandoffEnabled()) return
        if (!headphonePrefs().getBoolean(AUTO_SWITCH_PREF, false)) return
        if (!isConnected.value) return
        val mac = macHeadphoneState.value
        if (mac?.connected != true) return
        // Deliberately NOT gated on mac.audioActive: browsers keep the Mac's
        // output device "running" long after playback stops, which blocked the
        // prompt entirely. Ask-first makes the question cheap — the user
        // arbitrates, so a prompt while the Mac still plays is acceptable.
        if (headphoneHandoffPhase.value == HandoffPhase.IN_PROGRESS) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastHandoffAtMs <= 20_000L) return
        if (now - lastManualHandoffAtMs <= 30_000L) return
        if (now - lastPromptAtMs <= 30_000L) return
        Log.d(TAG, "Auto-switch: playback started locally and Mac holds idle headphones — asking the user")
        lastPromptAtMs = now
        postHeadphonePromptNotification()
    }

    override fun onDestroy() {
        super.onDestroy()
        stopRinging()
        instance = null
        networkMonitor.stop()
        discoveryReceiver?.let { unregisterReceiver(it) }
        discoveryReceiver = null
        discoveryScheduler.stop()
        pendingNotifications.clear()
        mainScope.cancel()
        nsdDiscovery.stopDiscovery()
        if (discoveryWakeLock.isHeld) discoveryWakeLock.release()
        webSocketClient.disconnect()
        pairingState.compareAndSet(PairingState.InProgress, PairingState.Failed(PairingFailure.UNREACHABLE))
        pendingPairRequest = null
        httpFileServer.stop()
        headphoneManager.stop()
        smsWatcher.stop()
        if (playbackCallbackRegistered) {
            audioManager.unregisterAudioPlaybackCallback(audioPlaybackCallback)
            playbackCallbackRegistered = false
        }
        // Kills any in-flight coroutines; without this each service recreation
        // would leave work running against a dead instance.
        serviceScope.cancel()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // --- Setup ---

    private fun setupWebSocketCallbacks() {
        webSocketClient.onConnected = {
            Log.d(TAG, "WebSocket connected — sending auth or pair request")
            val pending = pendingPairRequest
            if (pending != null) {
                pendingPairRequest = null
                sentPairRequest = pending
                sendPairRequest(pending.deviceName, pending.phonePublicKeyBase64, pending.pairingToken)
            } else {
                // Normal reconnect — send auth handshake
                val timestamp = System.currentTimeMillis()
                val timestampBytes = timestamp.toString().toByteArray(Charsets.UTF_8)
                // First, because it creates a missing key. Up to 3.7.0 a failed
                // pairing on Android 10 or 12 left the Mac saved without one: the
                // Mac now answers "not_paired" and Home offers to pair again.
                val publicKey = keyManager.getRawPublicKeyBase64()
                val signature = keyManager.sign(timestampBytes)
                val authMsg = Message.AuthRequest(
                    publicKey = publicKey,
                    signature = signature,
                    timestamp = timestamp
                )
                webSocketClient.send(authMsg)
            }
        }

        webSocketClient.onDisconnected = {
            Log.d(TAG, "WebSocket disconnected")
            clearSessionState()
            // Keep connectedHost — WebSocket auto-reconnects to same host
            // status tracked via StateFlow, no notification update needed

            // Closed before the Mac answered. A request that has not gone out
            // yet waits for the next attempt.
            if (sentPairRequest != null) failPairing(PairingFailure.UNREACHABLE)
        }

        webSocketClient.onMessage = { message ->
            handleIncomingMessage(message)
        }

        webSocketClient.onReconnectExhausted = {
            // The cached address stopped answering. Discovery windows already
            // run while disconnected (the next one finds the new address);
            // this only makes sure they are scheduled. Not an extra window:
            // a probe failing over and over would otherwise loop without pause.
            Log.d(TAG, "Reconnect exhausted — leaving the new address to discovery")
            connectedHost.value = null
            failPairing(PairingFailure.UNREACHABLE)
            mainScope.launch {
                discoveryScheduler.trigger(DiscoveryScheduler.Trigger.RECONNECT_EXHAUSTED)
            }
        }
    }

    /** What describes the session with the Mac goes away with it. */
    private fun clearSessionState() {
        isConnected.value = false
        recordAndClearConnectedSince()
        macInfo.value = null
        macWallpaper.value = null
        clearHeadphoneHandoffState()
    }

    private var lastRemoteClipHash: String? = null

    private fun setupClipboardSync() {
        // Clipboard sync is handled via:
        // - Mac → Phone: WebSocket message → clipboardSync.setClipboard()
        // - Phone → Mac: "Send to Mac" text selection menu (SendToMacActivity)
        //                + "Send clipboard" button in UI (AirbridgeService.sendClipboardToMac)
        //                + the Mac asking for it (answerClipboardRequest)
    }

    private fun sha256(input: String): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256")
        val bytes = digest.digest(input.toByteArray(Charsets.UTF_8))
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private fun setupNsdDiscovery() {
        nsdDiscovery.onServiceFound = handler@{ host, port, deviceName, httpPort, fingerprint, nsdCertFingerprint, mirrorPort ->
            if (fingerprint.isEmpty()) {
                Log.d(TAG, "NSD: $deviceName has no fingerprint — skipping")
                return@handler
            }
            // Another Mac found now would take over the connection, and the
            // pair request with it.
            if (isPairing) {
                Log.d(TAG, "NSD: $deviceName found while pairing — skipping")
                return@handler
            }
            val device = pairedDeviceStore.findByFingerprint(fingerprint)
            if (device == null) {
                Log.d(TAG, "NSD: $deviceName not paired (fp=${fingerprint.take(16)}...) — skipping")
                return@handler
            }
            // TLS pin gate: connecting without a pin (or with a stale one)
            // would only fail the handshake — surface re-pair guidance instead.
            val pinned = device.certFingerprint
            if (pinned.isEmpty()) {
                Log.w(TAG, "NSD: $deviceName paired without a TLS pin (pre-TLS pairing) — re-pair required")
                pairingIssue.value = getString(com.airbridge.R.string.repair_needed_no_pin, deviceName)
                return@handler
            }
            if (nsdCertFingerprint.isNotEmpty() && nsdCertFingerprint != pinned) {
                Log.w(TAG, "NSD: $deviceName advertises a different TLS certificate — re-pair required")
                pairingIssue.value = getString(com.airbridge.R.string.repair_needed_cert_changed, deviceName)
                return@handler
            }
            Log.d(TAG, "NSD: paired device $deviceName found at $host:$port — connecting (mirrorPort=$mirrorPort)")
            val endpoint = MacEndpoint(host, port, fingerprint, pinned, deviceName, httpPort, mirrorPort)
            lastMacEndpoint = endpoint
            connectToMac(endpoint)
            // Ends the window early, which stops discovery and lets the locks
            // go (on the main thread, in order with the window's own calls).
            // Skipped when the socket is already gone: a network change in
            // between cancelled it and opened a new window, which this stale
            // find must not end.
            mainScope.launch {
                if (webSocketClient.hasSocket) discoveryScheduler.onPeerFound()
            }
        }
    }

    private val pendingOffers = ConcurrentHashMap<String, Message.FileTransferOffer>() // transferId -> offer
    private val pendingBatches = ConcurrentHashMap<String, Message.FileBatchOffer>() // batchId -> batch
    private val pendingOutgoingOffers = ConcurrentHashMap<String, kotlinx.coroutines.CompletableDeferred<Boolean>>()
    private var lastProgressNotifUpdate = 0L

    /**
     * Per-transfer bookkeeping for an outgoing send. ACTION_SEND_MULTIPLE fires
     * one ACTION_SEND_FILE per URI, so [handleSendFile] can run several times
     * concurrently — a single set of scalars would have each new transfer
     * overwrite the previous one's job/call, breaking cancel and making every
     * transfer but the last look "cancelled" once its upload finished.
     */
    private class OutgoingTransfer {
        // The coroutine driving this outgoing transfer (offer wait + upload).
        // Cancelling it interrupts the offer wait immediately; it does NOT
        // abort an in-flight OkHttp call (see [call]).
        @Volatile var job: kotlinx.coroutines.Job? = null

        // OkHttp cancels are thread-safe and abort a blocking execute() from
        // any thread with an IOException — this is what actually stops bytes
        // going out mid-upload (coroutine cancellation alone can't interrupt
        // a blocking synchronous call with no suspension points).
        @Volatile var call: okhttp3.Call? = null

        @Volatile var cancelled: Boolean = false
    }

    // transferId -> its OutgoingTransfer. Entries are removed once the
    // transfer finishes/fails/times out/is cancelled.
    private val outgoingTransfers = java.util.concurrent.ConcurrentHashMap<String, OutgoingTransfer>()

    private class IncomingDownload(val transferId: String, val filename: String) {
        // Same cancellation contract as OutgoingTransfer.call: OkHttp cancels
        // are thread-safe and abort the blocking download from any thread.
        @Volatile var call: okhttp3.Call? = null

        @Volatile var cancelled: Boolean = false
    }

    // The accepted Mac→phone transfer currently downloading (the transfer
    // card is single-slot, so at most one). Cleared when the download ends.
    @Volatile private var incomingDownload: IncomingDownload? = null

    /**
     * Starts a Files-browser download: registers the pending transfer, asks
     * the Mac to stage the file, and arms a timeout for the
     * MacFileDownloadReady confirmation. Without the timeout, a WebSocket
     * that died right after the request left the row without any feedback —
     * a silent failure.
     */
    private fun startMacFileDownload(path: String) {
        val transferId = java.util.UUID.randomUUID().toString()
        val name = path.substringAfterLast('/')
        macDownloadFailedNames.update { it - name }
        // Show the row's progress ring immediately — between the request and
        // the Mac's MacFileDownloadReady there is otherwise no visible state.
        macDownloadProgress.update { it + (name to 0f) }
        pendingMacDownloads[transferId] = name
        webSocketClient.send(Message.MacFileDownloadRequest(transferId, path))
        serviceScope.launch {
            kotlinx.coroutines.delay(MAC_DOWNLOAD_READY_TIMEOUT_MS)
            // Removing the entry is the claim: whoever removes it first —
            // this timeout or the MacFileDownloadReady handler — owns the
            // transfer. A late Ready then finds nothing and is ignored.
            if (pendingMacDownloads.remove(transferId) != null) {
                Log.w(TAG, "MacFileDownloadReady timeout for $name ($transferId)")
                macDownloadProgress.update { it - name }
                macDownloadFailedNames.update { it + name }
            }
        }
    }

    private fun previewDir(): File = File(cacheDir, "preview")

    fun clearPreviewCache() {
        previewDir().listFiles()?.forEach { it.delete() }
    }

    private fun startMacFilePreview(path: String, share: Boolean) {
        val transferId = java.util.UUID.randomUUID().toString()
        val name = path.substringAfterLast('/')
        macPreview.value = MacPreview(path = path, name = name, share = share)
        pendingMacPreviews[transferId] = path
        webSocketClient.send(Message.MacFileDownloadRequest(transferId, path))
        serviceScope.launch {
            kotlinx.coroutines.delay(MAC_DOWNLOAD_READY_TIMEOUT_MS)
            if (pendingMacPreviews.remove(transferId) != null) {
                Log.w(TAG, "Preview ready timeout for $name ($transferId)")
                macPreview.update { if (it?.path == path) it.copy(failed = true) else it }
            }
        }
    }

    /** Pulls a previewed file into the cache; the viewer (or share sheet) takes it from there. */
    private fun downloadPreview(path: String, transferId: String, host: String) {
        val name = path.substringAfterLast('/')
        serviceScope.launch {
            downloadMutex.withLock {
                if (macPreview.value?.path != path) return@withLock // closed meanwhile
                val temp = httpFileDownloader.download(
                    host = host,
                    port = httpPort.value,
                    certFingerprint = webSocketClient.certFingerprintInUse,
                    transferId = transferId,
                    filenameHint = name
                ) { received, total ->
                    val p = if (total > 0) received.toFloat() / total else 0f
                    macPreview.update { if (it?.path == path) it.copy(progress = p) else it }
                }
                if (temp == null) {
                    macPreview.update { if (it?.path == path) it.copy(failed = true) else it }
                    return@withLock
                }
                if (macPreview.value?.path != path) { temp.delete(); return@withLock }
                val dir = previewDir().apply { mkdirs() }
                dir.listFiles()?.forEach { it.delete() }
                val target = File(dir, name.replace('/', '_'))
                temp.copyTo(target, overwrite = true)
                temp.delete()
                macPreview.update { if (it?.path == path) it.copy(progress = 1f, file = target.absolutePath) else it }
            }
        }
    }

    private fun setupHttpFileServer() {
        // Deliberately NOT started: the Mac cannot initiate outbound TCP to
        // the phone (macOS Local Network Privacy silently blocks it for
        // self-signed apps), so this inbound-POST server can never have a
        // client. Mac→phone file sends use the inverted pull path instead:
        // the phone fetches via GET /send/{id} from the Mac's HTTP server
        // (see HttpFileDownloader / ACTION_ACCEPT_FILE). The class and the
        // callback wiring below are kept for protocol symmetry — both paths
        // converge on updateTransferProgress / finalizeReceivedFile.
        httpFileServer.onProgress = { filename, bytesReceived, totalBytes ->
            updateTransferProgress(filename, bytesReceived.toLong(), totalBytes.toLong())
        }
        httpFileServer.onFileReceived = { filename, _, tempFile ->
            serviceScope.launch { finalizeReceivedFile(filename, tempFile) }
        }
        // Only the currently connected Mac may POST files; with no Mac
        // connected, everything in the LAN gets rejected.
        httpFileServer.isAllowedSender = { remote ->
            connectedHost.value?.let { isSameHost(remote, it) } ?: false
        }
    }

    /** Compares an incoming socket address with the connected Mac's host. */
    private fun isSameHost(remote: java.net.InetAddress, allowedHost: String): Boolean {
        // Strip the IPv6 zone index ("%wlan0") on both sides before comparing.
        val remoteAddr = remote.hostAddress?.substringBefore('%') ?: return false
        if (remoteAddr.equals(allowedHost.substringBefore('%'), ignoreCase = true)) return true
        return try {
            java.net.InetAddress.getAllByName(allowedHost).any { it == remote }
        } catch (_: Exception) {
            false
        }
    }

    /// Shared progress updater used by BOTH inbound POST (legacy
    /// `httpFileServer`) and outbound GET (`httpFileDownloader`) receive
    /// paths. Updates the UI StateFlows and the progress notification.
    private fun updateTransferProgress(filename: String, bytesReceived: Long, totalBytes: Long) {
        transferFileName.value = filename
        transferIsSending.value = false
        val progress = if (totalBytes > 0) bytesReceived.toFloat() / totalBytes else 0f
        transferTotalBytes.value = totalBytes
        transferProgress.value = progress

        // Throttle notification updates to max every 300ms
        val now = System.currentTimeMillis()
        if (now - lastProgressNotifUpdate >= 300 || (totalBytes > 0 && bytesReceived >= totalBytes) ||
            com.airbridge.BuildConfig.DEBUG) {
            lastProgressNotifUpdate = now
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val sender = connectedDeviceName.value ?: "Mac"
            val sizeText = formatFileSize(totalBytes)
            val progressPercent = (progress * 100).toInt().coerceIn(0, 100)
            val notification = buildTransferProgressNotification(
                title = getString(com.airbridge.R.string.notification_title_receiving, sender),
                text = "$filename · $sizeText · ${percentText(progressPercent)}",
                percent = progressPercent
            )
            manager.notify(4, notification)
        }
    }

    /// Shared finalization: moves the temp file into the user's Downloads
    /// folder, clears transfer state, fires the "file received" notification.
    /// Called by both the legacy inbound-POST path and the new GET path.
    /// Returns false when the file could not be saved (a notification says so).
    private suspend fun finalizeReceivedFile(filename: String, tempFile: File): Boolean = withContext(Dispatchers.IO) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(4)
        try {
            val receivedBytes = tempFile.length()
            // Filename comes from the network — sanitize against traversal.
            val name = com.airbridge.files.SafeFileName.sanitize(filename) ?: throw IOException("Unsafe file name")
            val saved = if (com.airbridge.files.StorageAccess.canSaveByPath(this@AirbridgeService)) {
                try {
                    saveToDownloadFolder(name, tempFile)
                } catch (e: IOException) {
                    // A folder picked in Settings that cannot be written to.
                    Log.w(TAG, "Saving to the chosen folder failed, using Download/AirBridge", e)
                    null
                }
            } else null
            val openIntent = if (saved != null) {
                Log.d(TAG, "File received: ${saved.absolutePath}")
                buildOpenFileIntent(saved)
            } else {
                val mimeType = mimeTypeOf(name)
                val uri = com.airbridge.files.StorageAccess.saveToDownloads(
                    contentResolver, tempFile, name, mimeType ?: "application/octet-stream"
                )
                Log.d(TAG, "File received: $uri")
                openFileIntent(uri, mimeType)
            }
            addActivity(applicationContext, ActivityItem("file_received", filename, System.currentTimeMillis()))
            statsStore.recordFileReceived(receivedBytes)

            // Tapping the "File received" notification should hand the
            // file off to whatever app the user has registered for that
            // MIME type (image viewer, PDF reader, etc.) — NOT drag them
            // into AirBridge which has no per-file viewer. Fall back to
            // opening AirBridge if FileProvider fails for any reason
            // (unusual download folder, etc.).
            val contentIntent = openIntent?.let {
                android.app.PendingIntent.getActivity(
                    this@AirbridgeService, it.data.hashCode(), it,
                    android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
                )
            } ?: openAppPendingIntent()
            manager.notify(3, fileNotification(com.airbridge.R.string.notification_title_file_received, filename, contentIntent))
            true
        } catch (e: Exception) {
            Log.e(TAG, "File save failed", e)
            manager.notify(3, fileNotification(com.airbridge.R.string.notification_title_receive_error, filename, openAppPendingIntent()))
            false
        } finally {
            tempFile.delete()
            transferProgress.value = null
            transferFileName.value = null
        }
    }

    private fun saveToDownloadFolder(name: String, tempFile: File): File {
        val folder = getSharedPreferences("airbridge_prefs", MODE_PRIVATE).getString("download_folder", null)
            ?: android.os.Environment.getExternalStoragePublicDirectory(
                android.os.Environment.DIRECTORY_DOWNLOADS
            ).absolutePath + "/AirBridge"
        val dir = File(folder)
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("No folder $folder")
        val file = com.airbridge.files.SafeFileName.resolveIn(dir, name) ?: throw IOException("Unsafe file name")
        try {
            tempFile.copyTo(file, overwrite = true)
        } catch (e: IOException) {
            file.delete() // cut short, e.g. by a full memory card
            throw e
        }
        // Index the finished file so the phone's gallery (and the Mac's) sees
        // it with its size, dimensions and date.
        android.media.MediaScannerConnection.scanFile(applicationContext, arrayOf(file.absolutePath), null, null)
        return file
    }

    private fun fileNotification(title: Int, text: String, onTap: android.app.PendingIntent): Notification =
        Notification.Builder(this, CHANNEL_FILES_ID)
            .setContentTitle(getString(title))
            .setContentText(text)
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .setContentIntent(onTap)
            .setAutoCancel(true)
            .build()

    /// Files-browser upload variant: writes the received temp file into a
    /// SAF-granted folder on the phone (chosen on Mac via destinationDir)
    /// using FilesProvider.createFile, instead of the default Downloads
    /// location. Mirrors finalizeReceivedFile's notification/state UX.
    private fun finalizeReceivedFileToDir(filename: String, mimeType: String, destinationDir: String, tempFile: File) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(4)
        serviceScope.launch {
            try {
                val mime = mimeType.ifBlank { "application/octet-stream" }
                // Filename comes from the network — keep only a safe segment.
                val safeName = com.airbridge.files.SafeFileName.sanitize(filename)
                if (safeName == null) {
                    Log.w(TAG, "Rejected unsafe received filename")
                    tempFile.delete()
                    transferProgress.value = null
                    transferFileName.value = null
                    return@launch
                }
                val created = filesProvider.createFile(destinationDir, safeName, mime)
                if (created == null) {
                    Log.e(TAG, "createFile failed for $destinationDir/$filename — falling back to Downloads")
                    finalizeReceivedFile(filename, tempFile)
                    return@launch
                }
                val (newUri, out) = created
                val receivedBytes = tempFile.length()
                try {
                    out.use { os -> tempFile.inputStream().use { it.copyTo(os) } }
                } catch (e: Exception) {
                    Log.e(TAG, "Copy to file failed, removing empty file $newUri", e)
                    try { newUri.path?.let { File(it).delete() } } catch (de: Exception) {
                        Log.w(TAG, "Could not delete empty file $newUri", de)
                    }
                    transferProgress.value = null
                    transferFileName.value = null
                    return@launch
                }
                tempFile.delete()
                Log.d(TAG, "File received into dir: $destinationDir/$filename")
                addActivity(applicationContext, ActivityItem("file_received", filename, System.currentTimeMillis()))
                statsStore.recordFileReceived(receivedBytes)
                transferProgress.value = null
                transferFileName.value = null

                val notif = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                    .setContentTitle(getString(com.airbridge.R.string.notification_title_file_received))
                    .setContentText(filename)
                    .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                    .setContentIntent(openAppPendingIntent())
                    .setAutoCancel(true)
                    .build()
                manager.notify(3, notif)
            } catch (e: Exception) {
                Log.e(TAG, "File save to SAF dir failed", e)
                transferProgress.value = null
                transferFileName.value = null
            }
        }
    }

    private fun mimeTypeOf(name: String): String? = android.webkit.MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())

    private fun openFileIntent(uri: Uri, mimeType: String?) = Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(uri, mimeType ?: "*/*")
        addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        )
    }

    /// Build an ACTION_VIEW intent that asks the system to open the given
    /// file with whatever app the user has set for that MIME type. Returns
    /// null if the URI / MIME type can't be resolved, in which case the
    /// caller should fall back to opening the main app.
    private fun buildOpenFileIntent(file: File): Intent? {
        return try {
            val authority = "$packageName.fileprovider"
            val uri = androidx.core.content.FileProvider.getUriForFile(this, authority, file)
            openFileIntent(uri, mimeTypeOf(file.name))
        } catch (e: Exception) {
            Log.w(TAG, "buildOpenFileIntent failed for ${file.absolutePath}", e)
            null
        }
    }

    /**
     * The Mac we were talking to no longer knows us (it unpaired this phone): a
     * pairing dropped on one side is gone, so forget the Mac here too, drop its
     * cached wallpaper, and explain on Home with a way to pair again.
     */
    private fun forgetCurrentMac() {
        val name = connectedDeviceName.value ?: "Mac"
        connectingFingerprint?.let { fp ->
            pairedDeviceStore.findByFingerprint(fp)?.let { dev ->
                com.airbridge.device.WallpaperCache.delete(applicationContext, dev.deviceName)
                pairedDeviceStore.remove(fp)
            }
        }
        connectedDeviceName.value = null
        connectedHost.value = null
        lastMacEndpoint = null
        recordAndClearConnectedSince()
        macInfo.value = null
        macWallpaper.value = null
        pairingIssue.value = getString(com.airbridge.R.string.repair_needed_unpaired, name)
    }

    /**
     * This phone removed a Mac's pairing (Settings): tell the Mac so it forgets
     * us too, and drop the connection if it was to that Mac.
     */
    fun unpairMac(fingerprint: String) {
        // Before anything flips isConnected: a discovery window must not
        // reconnect to this Mac by its last address.
        if (lastMacEndpoint?.fingerprint == fingerprint) lastMacEndpoint = null
        pendingNotifications.clear()
        if (webSocketClient.isConnected && connectingFingerprint == fingerprint) {
            webSocketClient.send(Message.Unpair)
            webSocketClient.shouldReconnect = false
            webSocketClient.disconnect()
            isConnected.value = false
            connectedDeviceName.value = null
            connectedHost.value = null
            recordAndClearConnectedSince()
            macInfo.value = null
            macWallpaper.value = null
        }
    }

    /** What both session starts (auth after reconnect, fresh pairing) need once the socket is trusted. */
    private fun onSessionEstablished() {
        // Pull the Mac's system info + wallpaper for the Home monitor.
        webSocketClient.send(Message.MacInfoRequest)
        webSocketClient.send(Message.MacWallpaperRequest)
        // A call already ringing when the Mac (re)connects still shows there.
        com.airbridge.notification.CallNotifications.forEachRinging { id, caller, canAnswer, canDecline ->
            webSocketClient.send(Message.CallIncoming(id, caller, canAnswer, canDecline))
        }
        // So do the deliveries and rides under way.
        mainScope.launch {
            com.airbridge.notification.LiveUpdates.current().forEach { webSocketClient.send(it) }
        }
        // Tell the Mac where the headphones are right now (it has no
        // other way to learn the phone-side state after a reconnect).
        val hpAddress = headphonePrefs().getString("headphone_address", null)
        if (headphoneHandoffEnabled() && hpAddress != null) {
            headphoneManager.selectedAddress = hpAddress
            headphoneManager.start()
            webSocketClient.send(Message.HeadphoneState(
                connected = headphoneManager.isConnected(hpAddress),
                address = hpAddress,
                name = headphonePrefs().getString("headphone_name", "") ?: "",
                audioActive = localAudioActive
            ))
        }
    }

    private fun offerNotificationId(id: String) = (id.hashCode() and 0x7FFFFFFF) % 100000 + 100

    /**
     * Downloads one accepted Mac→phone file and saves it. INVERTED MAC→PHONE
     * FLOW (see HttpFileDownloader docs): instead of waiting for the Mac to
     * POST to us (blocked by macOS Local Network Privacy for ad-hoc signed
     * apps), we fetch the file from the Mac's HTTP server via GET — Android
     * has no such restriction. [label] is what the progress UI shows (the
     * file name, or "name (2 of 3)" inside a batch). Returns false when the
     * download failed or was cancelled.
     */
    private suspend fun downloadAcceptedOffer(
        offer: Message.FileTransferOffer,
        label: String = offer.filename
    ): Boolean {
        val host = connectedHost.value ?: return false
        val port = httpPort.value
        transferFileName.value = label
        transferIsSending.value = false
        transferProgress.value = 0f
        val entry = IncomingDownload(offer.transferId, offer.filename)
        incomingDownload = entry
        val tempFile = httpFileDownloader.download(
            host = host,
            port = port,
            certFingerprint = webSocketClient.certFingerprintInUse,
            transferId = offer.transferId,
            filenameHint = offer.filename,
            onCallCreated = { entry.call = it }
        ) { bytesReceived, totalBytes ->
            updateTransferProgress(label, bytesReceived, totalBytes)
        }
        incomingDownload = null
        if (tempFile != null) {
            val destDir = offer.destinationDir
            if (destDir != null) {
                finalizeReceivedFileToDir(offer.filename, offer.mimeType, destDir, tempFile)
            } else {
                finalizeReceivedFile(offer.filename, tempFile)
            }
            return true
        }
        Log.e(TAG, "Download failed for ${offer.filename} (cancelled=${entry.cancelled})")
        transferProgress.value = null
        transferFileName.value = null
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(4)
        // A user-initiated cancel is not an error — the cancel handler already
        // cleaned up the UI. Only a real failure (stall timeout, connection
        // loss) gets the error notification.
        if (!entry.cancelled) {
            val notif = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                .setContentTitle(getString(com.airbridge.R.string.notification_title_receive_error))
                .setContentText(offer.filename)
                .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                .setContentIntent(openAppPendingIntent())
                .setAutoCancel(true)
                .build()
            manager.notify(3, notif)
        }
        return false
    }

    /** Several files from the Mac under one question: one notification for the whole batch. */
    private fun handleFileBatchOffer(batch: Message.FileBatchOffer) {
        if (batch.files.isEmpty()) return
        pendingBatches[batch.batchId] = batch
        val sender = connectedDeviceName.value ?: "Mac"
        val count = batch.files.size
        val notifId = offerNotificationId(batch.batchId)
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        fun answerIntent(action: String, requestCode: Int) = android.app.PendingIntent.getService(
            this, requestCode,
            Intent(this, AirbridgeService::class.java).apply {
                this.action = action
                putExtra(EXTRA_BATCH_ID, batch.batchId)
            },
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )

        val title = resources.getQuantityString(com.airbridge.R.plurals.notification_accept_files, count, sender, count)
        val names = batch.files.joinToString(", ") { it.filename }
        val notif = Notification.Builder(this, CHANNEL_FILES_ID)
            .setContentTitle(title)
            .setContentText(formatFileSize(batch.totalSize))
            .setStyle(Notification.BigTextStyle().bigText("${formatFileSize(batch.totalSize)}\n$names"))
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .addAction(Notification.Action.Builder(null, getString(com.airbridge.R.string.notification_reject),
                answerIntent(ACTION_REJECT_BATCH, notifId + 50000)).build())
            .addAction(Notification.Action.Builder(null, getString(com.airbridge.R.string.notification_accept),
                answerIntent(ACTION_ACCEPT_BATCH, notifId)).build())
            .setAutoCancel(false)
            .setOngoing(true)
            .setTimeoutAfter(INCOMING_OFFER_TIMEOUT_MS)
            .build()
        manager.notify(notifId, notif)
    }

    private fun handleFileTransferOffer(offer: Message.FileTransferOffer) {
        pendingOffers[offer.transferId] = offer
        val sender = connectedDeviceName.value ?: "Mac"
        val sizeText = formatFileSize(offer.fileSize)
        val notifId = (offer.transferId.hashCode() and 0x7FFFFFFF) % 100000 + 100
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val acceptIntent = android.app.PendingIntent.getService(
            this, notifId,
            Intent(this, AirbridgeService::class.java).apply {
                action = ACTION_ACCEPT_FILE
                putExtra("transferId", offer.transferId)
            },
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val rejectIntent = android.app.PendingIntent.getService(
            this, notifId + 50000,
            Intent(this, AirbridgeService::class.java).apply {
                action = ACTION_REJECT_FILE
                putExtra("transferId", offer.transferId)
            },
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )

        // Answered with the notification's own buttons only; the body has no
        // tap action (the app has no screen for a pending offer).
        val notif = Notification.Builder(this, CHANNEL_FILES_ID)
            .setContentTitle(getString(com.airbridge.R.string.notification_accept_file, sender))
            .setContentText(getString(com.airbridge.R.string.notification_accept_file_detail, offer.filename, sizeText))
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .addAction(Notification.Action.Builder(null, getString(com.airbridge.R.string.notification_reject), rejectIntent).build())
            .addAction(Notification.Action.Builder(null, getString(com.airbridge.R.string.notification_accept), acceptIntent).build())
            .setAutoCancel(false)
            .setOngoing(true)
            // The Mac withdraws an unanswered offer after the same time and
            // sends file_transfer_cancel; this covers the case where that
            // message cannot reach the phone (connection down at the time).
            .setTimeoutAfter(INCOMING_OFFER_TIMEOUT_MS)
            .build()
        manager.notify(notifId, notif)
    }


    // --- Message handling ---

    /** What the user can do about a [Message.MirrorError], or null for an unknown reason. */
    @androidx.annotation.StringRes
    private fun mirrorErrorText(reason: String): Int? = when (reason) {
        "screen_recording_denied" -> com.airbridge.R.string.mac_screen_needs_permission
        "screen_recording_needs_relaunch" -> com.airbridge.R.string.mac_screen_needs_relaunch
        else -> null
    }

    private fun handleIncomingMessage(message: Message) {
        when (message) {
            is Message.ClipboardUpdate -> {
                if (message.sourceId == deviceId) {
                    Log.d(TAG, "Ignoring own clipboard update")
                    return
                }
                Log.d(TAG, "Received clipboard: type=${message.contentType.value} (${message.data.length} chars)")
                if (message.contentType == ContentType.PLAIN_TEXT || message.contentType == ContentType.HTML) {
                    val hash = sha256(message.data)
                    lastRemoteClipHash = hash
                    clipboardSync.setClipboard(message.data)
                    // Texts only: an image update never reaches this branch.
                    val now = System.currentTimeMillis()
                    ClipboardHistory.add(message.data, ClipboardSource.MAC, now)
                    addActivity(applicationContext, ActivityItem("clipboard_received", "", now))
                    statsStore.recordClipboardSync()
                    Log.d(TAG, "Applied remote clipboard update")
                }
            }
            is Message.AuthResponse -> {
                if (message.protocolVersion != Message.PROTOCOL_VERSION) {
                    Log.w(TAG, "Protocol version mismatch: Mac speaks ${message.protocolVersion}, " +
                        "we speak ${Message.PROTOCOL_VERSION}")
                }
                if (message.accepted) {
                    webSocketClient.onSessionAccepted()
                    Log.d(TAG, "Auth accepted — connection authenticated (mirrorPort=${message.mirrorPort})")
                    // Refresh the mirror port from the application channel on every
                    // (re)connect. The NSD/Bonjour record is one-shot and lost on process
                    // restart or WebSocket auto-reconnect, which left mirrorPort null and
                    // broke phone-initiated screen sharing ("connect to your Mac").
                    message.mirrorPort?.let { port ->
                        currentMirrorPort = port
                        mirrorPortFlow.value = port
                    }
                    isConnected.value = true
                    connectedSince.value = System.currentTimeMillis()
                    pairingIssue.value = null
                    onSessionEstablished()
                } else {
                    Log.w(TAG, "Auth rejected: ${message.reason}")
                    webSocketClient.shouldReconnect = false
                    webSocketClient.disconnect()
                    isConnected.value = false
                    // The Mac no longer knows us (unpaired there). A pairing one
                    // side dropped is no pairing: forget the Mac here too, drop its
                    // cached wallpaper, and say so on Home with a way to re-pair.
                    if (message.reason == "not_paired") forgetCurrentMac()
                    // auth failure tracked via StateFlow
                }
            }
            is Message.PairResponse -> {
                val request = sentPairRequest
                sentPairRequest = null
                if (message.accepted) {
                    // Verify the key in the PairResponse against the key scanned
                    // from the Mac's QR code. A mismatch (or a PairResponse with
                    // no pairing in progress) means an active MITM may be
                    // substituting its own key — reject and disconnect.
                    if (request == null || request.expectedMacPublicKeyBase64 != message.publicKey) {
                        Log.e(TAG, "PairResponse public key does not match the QR-scanned key — rejecting pairing (possible MITM)")
                        connectedDeviceName.value = null
                        webSocketClient.shouldReconnect = false
                        webSocketClient.disconnect()
                        isConnected.value = false
                        failPairing(PairingFailure.NOT_VERIFIED)
                        return
                    }
                    // Whom this session is with. Set nowhere else for a pairing,
                    // so removing this Mac, or a drop right after pairing, acted
                    // on the Mac connected before.
                    val macFingerprint = com.airbridge.security.KeyManager.fingerprintOf(message.publicKey)
                    // Given up on (timed out) in the meantime.
                    if (!pairingState.compareAndSet(PairingState.InProgress, PairingState.Paired(message.deviceName))) return
                    pairingTimeoutJob?.cancel()
                    webSocketClient.onSessionAccepted()
                    connectingFingerprint = macFingerprint
                    if (lastMacEndpoint?.fingerprint != macFingerprint) lastMacEndpoint = null
                    connectedDeviceName.value = message.deviceName
                    pairedDeviceStore.add(
                        com.airbridge.security.PairedDevice(
                            deviceName = message.deviceName,
                            publicKeyBase64 = message.publicKey,
                            publicKeyFingerprint = macFingerprint,
                            pairedAt = System.currentTimeMillis(),
                            certFingerprint = request.certFingerprint
                        )
                    )
                    getSharedPreferences("airbridge_prefs", MODE_PRIVATE).edit {
                        // Lets the phone start screen sharing on its own later.
                        putString("mirror_token", request.pairingToken)
                        putBoolean(com.airbridge.ui.PREF_ONBOARDING_DONE, true)
                    }
                    // The pairing connection skips NSD and the auth handshake,
                    // the two places the mirror port otherwise comes from.
                    // Without it screen sharing stayed on "connect to your Mac"
                    // until the next reconnect.
                    message.mirrorPort?.let { port ->
                        currentMirrorPort = port
                        mirrorPortFlow.value = port
                    }
                    isConnected.value = true
                    connectedSince.value = System.currentTimeMillis()
                    pairingIssue.value = null
                    // A fresh pairing is a session too: the Mac's info and
                    // wallpaper must be pulled now, not on the next reconnect.
                    onSessionEstablished()
                } else {
                    failPairing(PairingFailure.REJECTED)
                }
                Log.d(TAG, "PairResponse from ${message.deviceName}: accepted=${message.accepted}")
            }
            is Message.FileBatchOffer -> {
                handleFileBatchOffer(message)
            }
            is Message.FileTransferOffer -> {
                handleFileTransferOffer(message)
            }
            is Message.FileTransferAccept -> {
                pendingOutgoingOffers.remove(message.transferId)?.complete(true)
            }
            is Message.FileTransferReject -> {
                pendingOutgoingOffers.remove(message.transferId)?.complete(false)
            }
            is Message.FileTransferCancel -> {
                // Mac cancelled an offer it sent us before we accepted/rejected it.
                if (pendingBatches.remove(message.transferId) != null) {
                    (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                        .cancel(offerNotificationId(message.transferId))
                    Log.d(TAG, "Incoming batch offer cancelled by Mac")
                    return
                }
                val offer = pendingOffers.remove(message.transferId)
                if (offer != null) {
                    val notifId = (message.transferId.hashCode() and 0x7FFFFFFF) % 100000 + 100
                    (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId)
                    Log.d(TAG, "Incoming offer cancelled by Mac: ${offer.filename}")
                }
            }
            is Message.Pong -> {
                addActivity(applicationContext, ActivityItem("ping", "Pong!", System.currentTimeMillis()))
                Log.d(TAG, "Received pong")
            }
            is Message.GalleryRequest -> {
                Log.d(TAG, "GalleryRequest received: page=${message.page} pageSize=${message.pageSize}")
                serviceScope.launch {
                    try {
                        val (photos, totalCount) = galleryProvider.getPhotos(message.page, message.pageSize)
                        Log.d(TAG, "GalleryRequest: got ${photos.size} photos, total=$totalCount")
                        val response = Message.GalleryResponse(photos, totalCount, message.page)
                        webSocketClient.send(response)
                        Log.d(TAG, "GalleryResponse sent")
                    } catch (e: Exception) {
                        Log.e(TAG, "GalleryRequest failed", e)
                    }
                }
            }
            is Message.GalleryThumbnailRequest -> {
                serviceScope.launch {
                    val data = galleryProvider.getThumbnail(message.photoId)
                    if (data != null) {
                        val response = Message.GalleryThumbnailResponse(message.photoId, data)
                        webSocketClient.send(response)
                    }
                }
            }
            is Message.GalleryPreviewRequest -> {
                Log.d(TAG, "GalleryPreviewRequest: photoId=${message.photoId} maxSize=${message.maxSize}")
                serviceScope.launch {
                    val data = galleryProvider.getPreview(message.photoId, message.maxSize)
                    if (data != null) {
                        val response = Message.GalleryPreviewResponse(message.photoId, data)
                        webSocketClient.send(response)
                    } else {
                        Log.d(TAG, "getPreview returned null for ${message.photoId}")
                    }
                }
            }
            is Message.GalleryDeleteRequest -> {
                // createDeleteRequest rejects the legacy "external" URI; it wants
                // the volume-specific one ("external_primary").
                val uri = message.photoId.toLongOrNull()?.let { id ->
                    android.content.ContentUris.withAppendedId(
                        android.provider.MediaStore.Images.Media.getContentUri(android.provider.MediaStore.VOLUME_EXTERNAL_PRIMARY), id
                    )
                }
                if (uri == null) {
                    webSocketClient.send(Message.GalleryDeleteResponse(message.photoId, false, "not_found"))
                } else {
                    serviceScope.launch { deletePhoto(message.photoId, uri) }
                }
            }
            is Message.GalleryDownloadRequest -> {
                serviceScope.launch {
                    val uri = galleryProvider.getPhotoUri(message.photoId)
                    if (uri != null) {
                        val host = connectedHost.value
                        val port = httpPort.value
                        if (host != null) {
                            httpFileUploader.upload(
                                host = host,
                                port = port,
                                certFingerprint = webSocketClient.certFingerprintInUse,
                                uri = uri,
                                contentResolver = applicationContext.contentResolver
                            ) { _, _ -> }
                        }
                    }
                }
            }
            is Message.FilesListRequest -> {
                serviceScope.launch {
                    try {
                        if (!filesProvider.hasGrant()) {
                            webSocketClient.send(
                                Message.FilesListResponse(
                                    path = message.path,
                                    entries = emptyList(),
                                    totalCount = 0,
                                    page = message.page,
                                    needsPermission = true,
                                    requestId = message.requestId
                                )
                            )
                        } else {
                            val (entries, total) = if (message.query.isBlank()) {
                                filesProvider.listDir(
                                    message.path, message.page, message.pageSize,
                                    message.sortBy, message.sortDir, message.foldersFirst
                                )
                            } else {
                                filesProvider.searchDir(
                                    message.query, message.page, message.pageSize,
                                    message.sortBy, message.sortDir, message.foldersFirst
                                )
                            }
                            webSocketClient.send(
                                Message.FilesListResponse(
                                    path = message.path,
                                    entries = entries,
                                    totalCount = total,
                                    page = message.page,
                                    needsPermission = false,
                                    requestId = message.requestId
                                )
                            )
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "FilesListRequest failed", e)
                    }
                }
            }
            is Message.FileDeleteRequest -> {
                serviceScope.launch {
                    try {
                        if (!filesProvider.hasGrant()) {
                            webSocketClient.send(
                                Message.FileDeleteResponse(message.path, false, "no_permission")
                            )
                        } else {
                            val ok = filesProvider.delete(message.path)
                            webSocketClient.send(
                                Message.FileDeleteResponse(message.path, ok, if (ok) null else "delete_failed")
                            )
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "FileDeleteRequest failed", e)
                    }
                }
            }
            is Message.FileThumbnailRequest -> {
                serviceScope.launch {
                    val data = filesProvider.getThumbnail(message.path)
                    if (data != null) {
                        webSocketClient.send(Message.FileThumbnailResponse(path = message.path, data = data))
                    }
                }
            }
            is Message.FolderStatsRequest -> {
                serviceScope.launch {
                    try {
                        val (dirCount, fileCount, totalSize) = filesProvider.folderStats(message.path)
                        webSocketClient.send(
                            Message.FolderStatsResponse(message.path, dirCount, fileCount, totalSize)
                        )
                    } catch (e: Exception) {
                        Log.e(TAG, "FolderStatsRequest failed", e)
                    }
                }
            }
            is Message.FileDownloadRequest -> {
                serviceScope.launch {
                    val uri = filesProvider.fileUri(message.path)
                    val host = connectedHost.value
                    val port = httpPort.value
                    if (uri != null && host != null) {
                        httpFileUploader.upload(
                            host = host,
                            port = port,
                            certFingerprint = webSocketClient.certFingerprintInUse,
                            uri = uri,
                            contentResolver = applicationContext.contentResolver,
                            transferId = message.transferId
                        ) { _, _ -> }
                    }
                }
            }
            is Message.SmsConversationsRequest -> {
                serviceScope.launch {
                    try {
                        val canRead = smsProvider.canRead()
                        val (conversations, totalCount) = when {
                            !canRead -> Pair(emptyList(), 0)
                            message.query.isBlank() -> smsProvider.getConversations(message.page, message.pageSize)
                            else -> smsProvider.searchConversations(message.query, message.page, message.pageSize)
                        }
                        webSocketClient.send(Message.SmsConversationsResponse(
                            conversations, totalCount, message.page,
                            needsPermission = !canRead, requestId = message.requestId
                        ))
                    } catch (e: Exception) {
                        Log.e(TAG, "SmsConversationsRequest failed", e)
                    }
                }
            }
            is Message.SmsMessagesRequest -> {
                serviceScope.launch {
                    try {
                        val (messages, totalCount) = smsProvider.getMessages(message.threadId, message.page, message.pageSize)
                        val response = Message.SmsMessagesResponse(message.threadId, messages, totalCount, message.page)
                        webSocketClient.send(response)
                    } catch (e: Exception) {
                        Log.e(TAG, "SmsMessagesRequest failed", e)
                    }
                }
            }
            is Message.SmsSendRequest -> {
                serviceScope.launch {
                    try {
                        val error = smsProvider.sendSms(message.address, message.body)
                        webSocketClient.send(Message.SmsSendResponse(error == null, error, message.requestId))
                    } catch (e: Exception) {
                        Log.e(TAG, "SmsSendRequest failed", e)
                        webSocketClient.send(Message.SmsSendResponse(false, e.message, message.requestId))
                    }
                }
            }
            is Message.CaptureRequest -> openCapture(message.requestId, message.scan)
            is Message.ClipboardRequest -> serviceScope.launch { answerClipboardRequest(message.requestId) }
            is Message.CallAction -> {
                val ok = com.airbridge.notification.CallNotifications.perform(message.callId, message.answer)
                Log.i(TAG, "Call ${if (message.answer) "answer" else "decline"} from the Mac: ok=$ok")
                // The headphones were on the Mac: bring them over so the call is
                // heard in them, the same takeover as the Home button.
                if (ok && message.answer && message.moveHeadphones) takeoverHeadphones(HandoffTrigger.MANUAL)
            }
            is Message.NotificationReply -> {
                val ok = com.airbridge.notification.NotificationRelayService
                    .sendReply(message.notificationKey, message.text)
                if (!ok) Log.w(TAG, "NotificationReply: brak akcji dla key=${message.notificationKey}")
            }
            is Message.MirrorStartRequest -> {
                val host = connectedHost.value
                val mirrorPort = currentMirrorPort
                if (host == null || mirrorPort == null) {
                    Log.w(TAG, "MirrorStartRequest received but host=$host mirrorPort=$mirrorPort — ignoring")
                    return
                }
                getSharedPreferences("airbridge_prefs", MODE_PRIVATE).edit { putString("mirror_token", message.token) }
                val tokenBytes = android.util.Base64.decode(message.token, android.util.Base64.NO_WRAP)
                val intent = Intent(this, com.airbridge.mirror.MirrorActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    putExtra(com.airbridge.mirror.MirrorActivity.EXTRA_HOST, host)
                    putExtra(com.airbridge.mirror.MirrorActivity.EXTRA_PORT, mirrorPort)
                    putExtra(com.airbridge.mirror.MirrorActivity.EXTRA_TOKEN, tokenBytes)
                    putExtra(com.airbridge.mirror.MirrorActivity.EXTRA_CERT_FINGERPRINT, webSocketClient.certFingerprintInUse)
                }
                startActivity(intent)
                Log.d(TAG, "MirrorStartRequest: launched MirrorActivity → $host:$mirrorPort")
            }
            is Message.ReverseMirrorStart -> {
                val host = connectedHost.value
                val mirrorPort = currentMirrorPort
                if (host == null || mirrorPort == null) {
                    Log.w(TAG, "ReverseMirrorStart received but host=$host mirrorPort=$mirrorPort — ignoring")
                    return
                }
                getSharedPreferences("airbridge_prefs", MODE_PRIVATE).edit { putString("mirror_token", message.token) }
                val tokenBytes = android.util.Base64.decode(message.token, android.util.Base64.NO_WRAP)
                val intent = Intent(this, com.airbridge.mirror.ReverseMirrorActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    putExtra(com.airbridge.mirror.ReverseMirrorActivity.EXTRA_HOST, host)
                    putExtra(com.airbridge.mirror.ReverseMirrorActivity.EXTRA_PORT, mirrorPort)
                    putExtra(com.airbridge.mirror.ReverseMirrorActivity.EXTRA_TOKEN, tokenBytes)
                    putExtra(com.airbridge.mirror.ReverseMirrorActivity.EXTRA_MODE, message.mode)
                    putExtra(com.airbridge.mirror.ReverseMirrorActivity.EXTRA_CERT_FINGERPRINT, webSocketClient.certFingerprintInUse)
                }
                startActivity(intent)
                Log.d(TAG, "ReverseMirrorStart: launched ReverseMirrorActivity → $host:$mirrorPort mode=${message.mode}")
            }
            is Message.MirrorStop -> {
                val intent = Intent(this, com.airbridge.mirror.MirrorService::class.java).apply {
                    action = com.airbridge.mirror.MirrorService.ACTION_STOP
                }
                startService(intent)
                Log.d(TAG, "MirrorStop: sent ACTION_STOP to MirrorService")
            }
            is Message.MirrorError -> {
                Log.w(TAG, "Mac reported mirror error: ${message.reason}")
                // The Mac closes the viewer right after this, so the reason has
                // to outlive it: a toast, not something inside the viewer.
                mirrorErrorText(message.reason)?.let { text ->
                    mainHandler.post {
                        android.widget.Toast.makeText(this, text, android.widget.Toast.LENGTH_LONG).show()
                    }
                }
            }
            is Message.PhoneRing -> startRinging()
            is Message.PhoneRingStop -> stopRinging()
            is Message.HeadphoneState -> {
                macHeadphoneState.value = message
                if (message.connected != true) {
                    // Mac no longer holds the headphones — any pending
                    // switch prompt is asking about a state that's gone.
                    (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                        .cancel(HEADPHONE_PROMPT_NOTIFICATION_ID)
                }
            }
            is Message.HeadphoneReleaseRequest -> {
                // Mac is taking the headphones: disconnect locally, then confirm.
                // Mirror the Mac's own validation — only honor the request when
                // handoff is enabled and it targets the address we have configured.
                if (!headphoneHandoffEnabled() ||
                    message.address != headphonePrefs().getString("headphone_address", null)) {
                    webSocketClient.send(Message.HeadphoneReleaseResponse(false, "not_configured"))
                } else {
                    serviceScope.launch {
                        val ok = headphoneManager.release(message.address)
                        // The Mac just took the headphones — that's a handoff
                        // too, so the general cooldown applies here as well
                        // (not the manual one: this phone didn't trigger it).
                        if (ok) {
                            lastHandoffAtMs = android.os.SystemClock.elapsedRealtime()
                            // The Mac now holds the headphones — any stale
                            // switch prompt from before this handoff no
                            // longer applies.
                            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                                .cancel(HEADPHONE_PROMPT_NOTIFICATION_ID)
                        }
                        webSocketClient.send(
                            Message.HeadphoneReleaseResponse(ok, if (ok) null else "release_failed")
                        )
                    }
                }
            }
            is Message.HeadphoneReleaseResponse -> {
                // Drop responses arriving after the takeover timed out. A stale
                // response can still land inside a quickly retried attempt's
                // window (no request id in the protocol); worst case is one
                // failed attempt the user retries, so it is accepted here.
                if (headphoneHandoffPhase.value == HandoffPhase.IN_PROGRESS) {
                    pendingRelease?.complete(message)
                }
            }
            is Message.Unpair -> {
                // The Mac removed this phone from its paired devices.
                Log.i(TAG, "Mac unpaired us — forgetting it")
                webSocketClient.shouldReconnect = false
                webSocketClient.disconnect()
                isConnected.value = false
                forgetCurrentMac()
            }
            is Message.HeadphoneTakeoverRequest -> {
                // The Mac is asking for the headphones back (its own
                // Move-back action) — bypass cooldowns, this is not the local
                // auto-switch engine acting on its own.
                takeoverHeadphones(HandoffTrigger.MOVE_BACK)
            }
            is Message.DeviceInfoRequest -> {
                serviceScope.launch {
                    try {
                        val info = com.airbridge.device.DeviceInfoProvider.collect(applicationContext)
                        webSocketClient.send(Message.DeviceInfoResponse(info))
                    } catch (e: Exception) {
                        Log.e(TAG, "DeviceInfoRequest failed", e)
                    }
                }
            }
            is Message.MacInfoResponse -> {
                macInfo.value = message.info
            }
            is Message.MacWallpaperResponse -> {
                val wallpaper = message.imageBase64.takeIf { it.isNotEmpty() }
                macWallpaper.value = wallpaper
                // Cache it against the connected Mac so the paired-device card can
                // show it offline; overwriting keeps it in sync with the Mac.
                val name = connectedDeviceName.value
                if (wallpaper != null && name != null) {
                    com.airbridge.device.WallpaperCache.save(applicationContext, name, wallpaper)
                }
            }
            is Message.WallpaperRequest -> {
                serviceScope.launch {
                    try {
                        val image = com.airbridge.device.WallpaperProvider.getWallpaperJpegBase64(applicationContext)
                        webSocketClient.send(Message.WallpaperResponse(image))
                    } catch (e: Exception) {
                        Log.e(TAG, "WallpaperRequest failed", e)
                    }
                }
            }
            is Message.MacFilesListResponse -> {
                if (message.path == macFilesPath.value) {
                    macFilesNeedsPermission.value = message.needsPermission
                    macFilesEntries.value = if (message.page == 0) message.entries
                                           else macFilesEntries.value + message.entries
                    macFilesTotal.value = message.totalCount
                    macFilesPage.value = message.page
                    macFilesLoadedPath.value = message.path
                    macFilesLoading.value = false
                }
            }
            is Message.MacFileThumbnailResponse -> {
                macFilesThumbnails.value = macFilesThumbnails.value + (message.path to message.data)
            }
            is Message.MacFolderStatsResponse -> {
                macFolderStats.value = macFolderStats.value +
                    (message.path to Triple(message.dirCount, message.fileCount, message.totalSize))
            }
            is Message.MacFileDownloadReady -> {
                // A file fetched for the viewer or the share sheet goes to the
                // cache, not to Downloads, and posts no notifications.
                pendingMacPreviews.remove(message.transferId)?.let { previewPath ->
                    val host = connectedHost.value
                    if (host == null) {
                        macPreview.update { if (it?.path == previewPath) it.copy(failed = true) else it }
                    } else {
                        downloadPreview(previewPath, message.transferId, host)
                    }
                    return
                }
                // Removing the pending entry claims the transfer; if it is
                // already gone, the ready-wait timeout has failed this row —
                // a late Ready must not resurrect the download.
                val name = pendingMacDownloads.remove(message.transferId) ?: run {
                    Log.w(TAG, "MacFileDownloadReady for unknown/timed-out transfer ${message.transferId}")
                    return
                }
                val host = connectedHost.value ?: run {
                    Log.w(TAG, "MacFileDownloadReady: no host, cannot download ${message.transferId}")
                    macDownloadProgress.update { it - name }
                    macDownloadFailedNames.update { it + name }
                    return
                }
                serviceScope.launch {
                    // Mark the file as pending right away (its row shows the indicator),
                    // but run the actual transfer under a mutex so downloads are
                    // SERIALIZED. The Mac's HTTP server drops a second concurrent /send
                    // stream ("unexpected end of stream"), and the shared transfer/
                    // notification state can't represent two at once — so a second tapped
                    // file waits here until the current one finishes.
                    macDownloadProgress.update { it + (name to 0f) }
                    downloadMutex.withLock {
                        // Files-browser downloads keep the global transfer state out of it
                        // (the row and the Home feed show the ring), but they do post an
                        // ongoing progress notification: the download carries on after the
                        // user leaves the app. The completion "File received" notification
                        // (below) still fires.
                        val notifId = MAC_DOWNLOAD_NOTIFICATION_BASE + (name.hashCode() and 0x7FFFFFFF) % 1000
                        var lastPercent = -1
                        postMacDownloadNotification(notifId, name, 0)
                        val tempFile = httpFileDownloader.download(
                            host = host,
                            port = httpPort.value,
                            certFingerprint = webSocketClient.certFingerprintInUse,
                            transferId = message.transferId,
                            filenameHint = name
                        ) { bytesReceived, totalBytes ->
                            val p = if (totalBytes > 0) bytesReceived.toFloat() / totalBytes else 0f
                            macDownloadProgress.update { it + (name to p) }
                            val percent = (p * 100).toInt()
                            if (percent != lastPercent) {
                                lastPercent = percent
                                postMacDownloadNotification(notifId, name, percent)
                            }
                        }
                        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId)
                        if (tempFile != null) {
                            if (finalizeReceivedFile(name, tempFile)) {
                                macDownloadedNames.update { it + name }
                            } else {
                                macDownloadFailedNames.update { it + name }
                            }
                        } else {
                            Log.e(TAG, "MacFileDownloadReady: download failed for $name")
                            macDownloadFailedNames.update { it + name }
                        }
                        macDownloadProgress.update { it - name }
                    }
                }
            }
            else -> {
                Log.d(TAG, "Unhandled message type: ${message::class.simpleName}")
            }
        }
    }

    private fun handleSendFile(uri: Uri, destinationDir: String? = null, captureId: String? = null) {
        if (!webSocketClient.isConnected) {
            Log.w(TAG, "handleSendFile: not connected")
            android.widget.Toast.makeText(this, getString(com.airbridge.R.string.not_connected), android.widget.Toast.LENGTH_SHORT).show()
            return
        }

        val host = connectedHost.value ?: run {
            Log.w(TAG, "handleSendFile: no host")
            android.widget.Toast.makeText(this, getString(com.airbridge.R.string.not_connected), android.widget.Toast.LENGTH_SHORT).show()
            return
        }
        val port = httpPort.value

        // Resolve filename + size for UI
        var filename = "file"
        var fileSize = 0L
        applicationContext.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                if (nameIdx >= 0) cursor.getString(nameIdx)?.let { filename = it }
                val sizeIdx = cursor.getColumnIndex(android.provider.OpenableColumns.SIZE)
                if (sizeIdx >= 0) fileSize = cursor.getLong(sizeIdx)
            }
        }

        transferFileName.value = filename
        transferIsSending.value = true
        transferProgress.value = 0f
        transferSpeedBps.value = 0
        transferEtaSeconds.value = 0
        transferSpeedHistory.value = emptyList()

        // Show transfer notification with tap-to-open
        val transferNotifId = TRANSFER_NOTIFICATION_ID
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val openIntent = android.app.PendingIntent.getActivity(
            this, 0,
            android.content.Intent(this, com.airbridge.ui.MainActivity::class.java).apply {
                flags = android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val targetName = connectedDeviceName.value ?: "Mac"
        fun updateTransferNotification(progress: Int, speed: String) {
            val notification = buildTransferProgressNotification(
                title = getString(com.airbridge.R.string.notification_title_sending, targetName),
                text = if (speed.isNotEmpty()) "$filename · $speed" else filename,
                percent = progress,
                contentIntent = openIntent
            )
            manager.notify(transferNotifId, notification)
        }
        updateTransferNotification(0, "")

        val transferId = java.util.UUID.randomUUID().toString()
        val transferEntry = OutgoingTransfer()
        outgoingTransfers[transferId] = transferEntry

        transferEntry.job = serviceScope.launch {
          try {
            // 1. Send offer and wait for accept/reject
            val deferred = kotlinx.coroutines.CompletableDeferred<Boolean>()
            pendingOutgoingOffers[transferId] = deferred
            val mime = applicationContext.contentResolver.getType(uri) ?: "application/octet-stream"
            webSocketClient.send(Message.FileTransferOffer(transferId, filename, mime, fileSize, captureId = captureId))

            // Distinguish an explicit reject (deferred completes before the
            // timeout) from silence (withTimeoutOrNull returns null) — a
            // timeout needs its own notification and must tell the Mac to
            // stop expecting this transfer via FileTransferCancel.
            val rawResult = try {
                kotlinx.coroutines.withTimeoutOrNull(60_000) { deferred.await() }
            } catch (_: Exception) { null }
            val timedOut = rawResult == null
            val accepted = rawResult ?: false

            if (!accepted) {
                pendingOutgoingOffers.remove(transferId)
                Log.d(TAG, "Offer rejected or timed out for $filename (timedOut=$timedOut)")
                transferIsSending.value = false
                transferProgress.value = null
                transferFileName.value = null
                if (timedOut) {
                    webSocketClient.send(Message.FileTransferCancel(transferId))
                    val timeoutNotif = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                        .setContentTitle(getString(com.airbridge.R.string.transfer_offer_timeout))
                        .setContentText(filename)
                        .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                        .setContentIntent(openAppPendingIntent())
                        .setAutoCancel(true)
                        .build()
                    manager.notify(transferNotifId, timeoutNotif)
                } else {
                    val rejNotif = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                        .setContentTitle(getString(com.airbridge.R.string.notification_title_file_rejected))
                        .setContentText(filename)
                        .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                        .setContentIntent(openAppPendingIntent())
                        .setAutoCancel(true)
                        .build()
                    manager.notify(transferNotifId, rejNotif)
                }
                return@launch
            }

            val startTime = System.currentTimeMillis()
            var lastFileSize = 0L
            var peakSpeed = 1L
            var lastSampleTime = 0L
            var lastNotifUpdate = 0L

            val success = httpFileUploader.upload(
                host = host,
                port = port,
                certFingerprint = webSocketClient.certFingerprintInUse,
                uri = uri,
                contentResolver = applicationContext.contentResolver,
                destinationDir = destinationDir,
                transferId = transferId,
                onCallCreated = { transferEntry.call = it }
            ) { bytesSent, totalBytes ->
                lastFileSize = totalBytes
                val elapsed = System.currentTimeMillis() - startTime
                val progress = bytesSent.toFloat() / totalBytes
                transferTotalBytes.value = totalBytes
                transferProgress.value = progress
                if (elapsed > 0) {
                    val speed = bytesSent * 1000 / elapsed
                    transferSpeedBps.value = speed
                    if (speed > peakSpeed) peakSpeed = speed
                    transferEtaSeconds.value = TransferEta.seconds(
                        remainingBytes = totalBytes - bytesSent, speedBps = speed
                    )

                    // Sample speed every 200ms for chart
                    val now = System.currentTimeMillis()
                    if (now - lastSampleTime >= 200) {
                        lastSampleTime = now
                        val normalized = (speed.toFloat() / peakSpeed).coerceIn(0f, 1f)
                        transferSpeedHistory.update { prev ->
                            val history = prev.toMutableList()
                            history.add(normalized)
                            if (history.size > 60) history.removeAt(0)
                            history
                        }
                    }

                    // Update notification every 500ms
                    if (now - lastNotifUpdate >= 500) {
                        lastNotifUpdate = now
                        val speedText = if (speed > 1024) {
                            getString(com.airbridge.R.string.transfer_speed, formatFileSize(speed))
                        } else ""
                        updateTransferNotification((progress * 100).toInt(), speedText)
                    }
                }
            }

            val elapsed = System.currentTimeMillis() - startTime
            // ACTION_CANCEL_TRANSFER marks the entry cancelled as soon as it
            // fires (it can't reliably preempt an in-flight synchronous
            // upload() call — see the cancel handler). If it already did,
            // upload() failing here is the expected result of that cancel,
            // not a real error — the cancel handler already sent
            // FileTransferCancel and updated the UI, so skip these
            // notifications (and don't let a stray progress re-post strand
            // the sending notification the cancel handler already cleared).
            val wasCancelled = transferEntry.cancelled
            if (!wasCancelled) {
                if (success) {
                    val speedMBs = if (elapsed > 0) lastFileSize / 1024.0 / 1024.0 / (elapsed / 1000.0) else 0.0
                    Log.d(TAG, "HTTP transfer complete: $filename in ${elapsed}ms (%.2f MB/s)".format(speedMBs))
                    addActivity(applicationContext, ActivityItem("file_sent", filename, System.currentTimeMillis()))
                    statsStore.recordFileSent(lastFileSize)
                    // Complete notification
                    val doneNotif = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                        .setContentTitle(getString(com.airbridge.R.string.notification_title_file_sent))
                        .setContentText(filename)
                        .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                        .setOngoing(false)
                        .setContentIntent(openIntent)
                        .setAutoCancel(true)
                        .build()
                    manager.notify(transferNotifId, doneNotif)
                } else {
                    Log.e(TAG, "HTTP transfer failed: $filename")
                    val failNotif = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                        .setContentTitle(getString(com.airbridge.R.string.notification_title_file_error))
                        .setContentText(filename)
                        .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                        .setOngoing(false)
                        .setContentIntent(openIntent)
                        .setAutoCancel(true)
                        .build()
                    manager.notify(transferNotifId, failNotif)
                }
            } else {
                manager.cancel(transferNotifId)
            }

            transferProgress.value = null
            transferFileName.value = null
            transferSpeedBps.value = 0
            transferEtaSeconds.value = 0
          } finally {
              outgoingTransfers.remove(transferId)
          }
        }
    }

    // --- Ping ---

    fun sendPing() {
        if (webSocketClient.isConnected) {
            val msg = Message.Ping()
            webSocketClient.send(msg)
            addActivity(applicationContext, ActivityItem("ping", "Ping", System.currentTimeMillis()))
            Log.d(TAG, "Sent ping")
        }
    }

    // --- Pairing ---

    fun sendPairRequest(deviceName: String, publicKey: String, pairingToken: String) {
        val msg = Message.PairRequest(
            deviceName = deviceName,
            publicKey = publicKey,
            pairingToken = pairingToken
        )
        webSocketClient.send(msg)
        Log.d(TAG, "Sent PairRequest as $deviceName")
    }

    // --- Notification helpers ---

    // MARK: - Ring (znajdź telefon)

    private var ringPlayer: android.media.MediaPlayer? = null
    private var ringVibrator: android.os.Vibrator? = null
    private var savedAlarmVolume: Int? = null
    private val ringHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val ringStopRunnable = Runnable { stopRinging() }

    /**
     * Głośny alarm na STREAM_ALARM (omija tryb cichy) + wibracje, auto-stop po 30 s.
     *
     * Odtwarzamy przez [android.media.MediaPlayer], NIE przez RingtoneManager:
     * `Ringtone.stop()` na zapętlonym alarmie potrafi nie zatrzymać dźwięku na
     * One UI (Samsung), więc przycisk „Zatrzymaj" był nieskuteczny. MediaPlayer
     * daje deterministyczne stop()/release().
     */
    /** Take the headphones over from the Mac: ask it to release, wait for the
     *  confirmation, then connect locally. [trigger] records who asked for it
     *  (manual button — including a confirmed ask-first prompt — or a
     *  Move-back request) so the cooldown timestamps behave correctly. */
    private fun takeoverHeadphones(trigger: HandoffTrigger) {
        val address = headphonePrefs().getString("headphone_address", null)
        if (address == null || !headphoneHandoffEnabled()) {
            // The button may still be visible (stale state) even though the
            // local config no longer supports a takeover — surface that via
            // the existing FAILED-phase error text instead of a silent no-op.
            Log.w(TAG, "Headphone takeover requested but not configured (address=$address, enabled=${headphoneHandoffEnabled()})")
            failHandoff()
            return
        }
        if (!isConnected.value) {
            // The handoff UI is gone once disconnected — nothing to show, but
            // leave a trace (a stale notification action can still land here).
            Log.w(TAG, "Headphone takeover requested while disconnected — ignored")
            return
        }
        if (headphoneHandoffPhase.value == HandoffPhase.IN_PROGRESS) return
        headphoneHandoffPhase.value = HandoffPhase.IN_PROGRESS
        val pending = CompletableDeferred<Message.HeadphoneReleaseResponse>()
        pendingRelease = pending
        webSocketClient.send(Message.HeadphoneReleaseRequest(address))
        serviceScope.launch {
            val startedAt = android.os.SystemClock.elapsedRealtime()
            val response = withTimeoutOrNull(10_000L) { pending.await() }
            pendingRelease = null
            val connected = response?.ok == true && headphoneManager.takeover(address)
            // The release+connect round-trip can finish in ~100 ms; a conflated
            // StateFlow would then skip IN_PROGRESS in the UI entirely and the
            // button would never visibly enter the transfer state. Hold the
            // phase for a beat so the loader and success choreography can play.
            val elapsedMs = android.os.SystemClock.elapsedRealtime() - startedAt
            if (elapsedMs < 900L) kotlinx.coroutines.delay(900L - elapsedMs)
            if (connected) {
                headphoneHandoffPhase.value = HandoffPhase.IDLE
                val now = android.os.SystemClock.elapsedRealtime()
                lastHandoffAtMs = now
                if (trigger == HandoffTrigger.MANUAL) lastManualHandoffAtMs = now
            } else {
                Log.w(TAG, "Headphone takeover failed (releaseOk=${response?.ok}, error=${response?.error})")
                failHandoff()
            }
        }
    }

    /** Posted when local playback starts while the Mac holds idle headphones.
     *  This is a question, not an action: nothing moves until the user taps
     *  the Switch action, which fires the same manual takeover the Home
     *  button uses. */
    /**
     * The Mac asked for a scan or a photo: open the capture screen straight
     * away. Starting an activity from the background needs the "display over
     * other apps" access the app already asks for; if the screen still did not
     * come up (access withdrawn, phone locked), a notification offers it instead.
     */
    /** The Mac asks for the clipboard: what [ClipboardReader] can get, or why it cannot. */
    private suspend fun answerClipboardRequest(requestId: String) {
        val read = clipboardReader.read()
        val clip = read as? ClipboardRead.Text
        Log.i(TAG, "Clipboard asked for by the Mac: ${read.wire}")
        webSocketClient.send(Message.ClipboardResponse(requestId, read.wire, clip?.text, clip?.sensitive == true))
        if (clip != null) recordClipboardSent(clip.text, keepText = !clip.sensitive)
    }

    /** [keepText] false: a password counts as sent, but its text is not kept in the history. */
    private fun recordClipboardSent(text: String, keepText: Boolean = true) {
        // One timestamp ties the activity row to its text, which stays in memory only.
        val now = System.currentTimeMillis()
        if (keepText) ClipboardHistory.add(text, ClipboardSource.PHONE, now)
        addActivity(applicationContext, ActivityItem("clipboard_sent", "", now))
        statsStore.recordClipboardSync()
        Log.d(TAG, "Sent clipboard to Mac (${text.length} chars)")
    }

    /**
     * With access to all files the photo goes without asking, as Android's own
     * sheet would not appear either. Otherwise an invisible activity shows that
     * sheet, which Android only lets through while the app is on screen or may
     * display over other apps.
     */
    private fun deletePhoto(photoId: String, uri: Uri) {
        if (com.airbridge.files.StorageAccess.hasAllFiles(this)) {
            try {
                val deleted = contentResolver.delete(uri, null, null) > 0
                reportGalleryDelete(photoId, deleted, if (deleted) null else "delete_failed")
                return
            } catch (e: SecurityException) {
                Log.w(TAG, "Deleting $uri needs the user's consent", e)
            } catch (e: Exception) {
                Log.w(TAG, "Deleting $uri failed", e)
                reportGalleryDelete(photoId, false, "delete_failed")
                return
            }
        }
        startActivity(Intent(this, com.airbridge.ui.GalleryDeleteActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(com.airbridge.ui.GalleryDeleteActivity.EXTRA_PHOTO_ID, photoId)
            putExtra(com.airbridge.ui.GalleryDeleteActivity.EXTRA_URI, uri)
        })
    }

    private fun openCapture(requestId: String, scan: Boolean) {
        // Neither path can reach the user: say so at once, so the Mac stops
        // waiting instead of showing a request that never arrives. The Mac
        // already greys the commands out from DeviceInfo.captureReady; this
        // covers a request sent before it learned of a changed permission.
        if (!com.airbridge.device.DeviceInfoProvider.canReachUserForCapture(this)) {
            Log.w(TAG, "Capture request refused: no overlay access and notifications are off")
            serviceScope.launch { webSocketClient.send(Message.CaptureCancelled(requestId)) }
            return
        }
        val intent = com.airbridge.capture.CaptureActivity.intent(this, requestId, scan)
        try {
            startActivity(intent)
        } catch (e: Exception) {
            Log.w(TAG, "Capture screen could not be started directly", e)
        }
        serviceScope.launch {
            kotlinx.coroutines.delay(1_500)
            if (com.airbridge.capture.CaptureActivity.started) return@launch
            val tap = android.app.PendingIntent.getActivity(
                this@AirbridgeService, CAPTURE_PROMPT_NOTIFICATION_ID, intent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
            )
            val notification = Notification.Builder(this@AirbridgeService, CHANNEL_FILES_ID)
                .setSmallIcon(com.airbridge.R.drawable.ic_notification)
                .setContentTitle(getString(if (scan) com.airbridge.R.string.capture_prompt_scan else com.airbridge.R.string.capture_prompt_photo))
                .setContentText(getString(com.airbridge.R.string.capture_prompt_text))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .setTimeoutAfter(120_000L)
                .build()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(CAPTURE_PROMPT_NOTIFICATION_ID, notification)
        }
    }

    private fun postHeadphonePromptNotification() {
        val takeoverIntent = android.app.PendingIntent.getService(
            this, HEADPHONE_PROMPT_NOTIFICATION_ID,
            Intent(this, AirbridgeService::class.java).apply { action = ACTION_HEADPHONE_TAKEOVER },
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val switchAction = Notification.Action.Builder(
            null as android.graphics.drawable.Icon?,
            getString(com.airbridge.R.string.headphone_prompt_action),
            takeoverIntent
        ).build()
        val notif = Notification.Builder(this, CHANNEL_HEADPHONE_ID)
            .setContentTitle(getString(com.airbridge.R.string.headphone_prompt_title))
            .setContentText(getString(com.airbridge.R.string.headphone_prompt_text_phone))
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .setContentIntent(openAppPendingIntent())
            .addAction(switchAction)
            .setAutoCancel(true)
            .setTimeoutAfter(10_000L)
            .build()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
            .notify(HEADPHONE_PROMPT_NOTIFICATION_ID, notif)
    }

    private fun startRinging() {
        if (ringPlayer?.isPlaying == true) return
        try {
            val audio = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
            savedAlarmVolume = audio.getStreamVolume(android.media.AudioManager.STREAM_ALARM)
            audio.setStreamVolume(
                android.media.AudioManager.STREAM_ALARM,
                audio.getStreamMaxVolume(android.media.AudioManager.STREAM_ALARM),
                0
            )
            val uri = android.media.RingtoneManager.getActualDefaultRingtoneUri(this, android.media.RingtoneManager.TYPE_ALARM)
                ?: android.media.RingtoneManager.getActualDefaultRingtoneUri(this, android.media.RingtoneManager.TYPE_RINGTONE)
                ?: android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_NOTIFICATION)
            ringPlayer = android.media.MediaPlayer().apply {
                setAudioAttributes(
                    android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_ALARM)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                setDataSource(this@AirbridgeService, uri)
                isLooping = true
                setOnErrorListener { _, _, _ -> stopRinging(); true }
                prepare()
                start()
            }
            startVibration()
            showRingNotification()
            ringHandler.removeCallbacks(ringStopRunnable)
            ringHandler.postDelayed(ringStopRunnable, 30_000)
            Log.d(TAG, "PhoneRing: started")
        } catch (e: Exception) {
            Log.e(TAG, "startRinging failed", e)
            stopRinging()
        }
    }

    private fun startVibration() {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as android.os.VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as android.os.Vibrator
        }
        ringVibrator = vibrator
        val effect = android.os.VibrationEffect.createWaveform(longArrayOf(0, 600, 400), 0)
        vibrator.vibrate(effect)
    }

    private fun stopRinging() {
        val wasRinging = ringPlayer != null || savedAlarmVolume != null
        ringHandler.removeCallbacks(ringStopRunnable)
        try { ringPlayer?.stop() } catch (_: Exception) {}
        try { ringPlayer?.release() } catch (_: Exception) {}
        ringPlayer = null
        try { ringVibrator?.cancel() } catch (_: Exception) {}
        ringVibrator = null
        savedAlarmVolume?.let { vol ->
            try {
                val audio = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                audio.setStreamVolume(android.media.AudioManager.STREAM_ALARM, vol, 0)
            } catch (_: Exception) {}
        }
        savedAlarmVolume = null
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(RING_NOTIFICATION_ID)
        // Powiadom Maca, że dzwonek ucichł (przycisk na telefonie, auto-stop po 30 s
        // lub żądanie z Maca) — żeby przycisk w pasku menu wrócił do „Zadzwoń".
        if (wasRinging) {
            try { webSocketClient.send(Message.PhoneRingStop) } catch (_: Exception) {}
        }
        Log.d(TAG, "PhoneRing: stopped")
    }

    private fun showRingNotification() {
        val stopPI = android.app.PendingIntent.getService(
            this, RING_NOTIFICATION_ID,
            Intent(this, AirbridgeService::class.java).apply { action = ACTION_STOP_RING },
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val stopAction = Notification.Action.Builder(
            null as android.graphics.drawable.Icon?,
            getString(com.airbridge.R.string.notification_ring_stop), stopPI
        ).build()
        val notif = Notification.Builder(this, CHANNEL_FILES_ID)
            .setContentTitle(getString(com.airbridge.R.string.notification_ring_title))
            .setContentText(getString(com.airbridge.R.string.notification_ring_text))
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_ALARM)
            .setContentIntent(stopPI)
            .addAction(stopAction)
            .build()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(RING_NOTIFICATION_ID, notif)
    }

    private fun createNotificationChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val serviceChannel = NotificationChannel(
            CHANNEL_ID,
            getString(com.airbridge.R.string.channel_service_name),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = getString(com.airbridge.R.string.channel_service_desc)
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        val fileChannel = NotificationChannel(
            CHANNEL_FILES_ID,
            getString(com.airbridge.R.string.channel_files_name),
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = getString(com.airbridge.R.string.channel_files_desc)
        }
        // IMPORTANCE_HIGH: this notification asks a time-sensitive question
        // ("switch the headphones now?") that the ask-first design depends
        // on the user actually seeing, so it needs the heads-up banner.
        val headphoneChannel = NotificationChannel(
            CHANNEL_HEADPHONE_ID,
            getString(com.airbridge.R.string.channel_headphone_name),
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = getString(com.airbridge.R.string.channel_headphone_desc)
        }
        manager.createNotificationChannel(serviceChannel)
        manager.createNotificationChannel(fileChannel)
        manager.createNotificationChannel(headphoneChannel)
        // Retire the stuck-on-LOW channel so users are not left with a dead
        // duplicate entry in the system notification settings.
        manager.deleteNotificationChannel(CHANNEL_HEADPHONE_ID_LEGACY)
        // The quiet transfers channel existed only for the Atol island, which
        // is gone; drop it from the system settings where it was created.
        manager.deleteNotificationChannel("airbridge_files_quiet")
    }

    private fun openAppPendingIntent(): android.app.PendingIntent =
        android.app.PendingIntent.getActivity(
            this, 0,
            android.content.Intent(this, com.airbridge.ui.MainActivity::class.java).apply {
                flags = android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            android.app.PendingIntent.FLAG_IMMUTABLE
        )

    /** Ongoing progress notification for one file fetched from the Files tab. */
    private fun postMacDownloadNotification(notifId: Int, name: String, percent: Int) {
        val notification = buildTransferProgressNotification(
            title = getString(com.airbridge.R.string.notification_title_receiving, connectedDeviceName.value ?: "Mac"),
            text = "$name · ${percentText(percent)}",
            percent = percent
        )
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(notifId, notification)
    }

    /**
     * A file transfer in progress, as a Live Update (Android 16+): promoted to
     * the top of the shade and the lock screen, with the percentage in a status
     * bar chip. A transfer is user-started, ongoing and has a clear end, which
     * is what Live Updates are for; once it ends, the finished or failed state
     * is posted as an ordinary notification in its place.
     *
     * The progress takes the system's colours: the app's accent on Android 16,
     * the semantic "informational" colour on Android 17, which also keeps it
     * readable in light and dark themes alike.
     */
    private fun buildTransferProgressNotification(
        title: String,
        text: String,
        percent: Int,
        contentIntent: android.app.PendingIntent = openAppPendingIntent(),
    ): Notification {
        val clamped = percent.coerceIn(0, 100)
        val builder = Notification.Builder(this, CHANNEL_FILES_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            // Live Updates arrived in Android 16 QPR1 (36.1).
            if (Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1) {
                builder
                    .setRequestPromotedOngoing(true)
                    // The chip shows text only when it fits whole; "100%" does.
                    .setShortCriticalText(percentText(clamped))
            }
            builder.style = Notification.ProgressStyle().apply {
                progress = clamped
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.CINNAMON_BUN) {
                    progressSegments = listOf(
                        Notification.ProgressStyle.Segment(100)
                            .setSemanticStyle(Notification.SEMANTIC_STYLE_INFO)
                    )
                }
            }
        } else {
            builder.setProgress(100, clamped, false)
        }
        return builder.build()
    }

    private fun buildNotification(title: String, text: String): Notification =
        Notification.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(com.airbridge.R.drawable.ic_notification)
            .setOngoing(true)
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setContentIntent(openAppPendingIntent())
            .build()

    private fun startForegroundWithNotification(title: String, text: String) {
        val notification = buildNotification(title, text)
        startForeground(
            NOTIFICATION_ID,
            notification,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        )
    }

}

enum class HandoffPhase { IDLE, IN_PROGRESS, FAILED }

/** Who asked for a headphone takeover — drives cooldown bookkeeping.
 *  AUTO is unused now that the auto-switch engine only ever prompts
 *  (see [AirbridgeService.postHeadphonePromptNotification]); confirming the
 *  prompt fires a MANUAL takeover, same as the Home button. */
enum class HandoffTrigger { MANUAL, AUTO, MOVE_BACK }
