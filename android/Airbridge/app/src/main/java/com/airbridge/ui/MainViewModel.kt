package com.airbridge.ui

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.lifecycle.AndroidViewModel
import com.airbridge.pairing.PairingFailure
import com.airbridge.pairing.PairingPayload
import com.airbridge.pairing.PairingState
import com.airbridge.protocol.ContentType
import com.airbridge.service.ActivityItem
import com.airbridge.service.AirbridgeService
import com.airbridge.stats.Stats
import kotlinx.coroutines.flow.StateFlow

class MainViewModel(application: Application) : AndroidViewModel(application) {

    // Observe shared state from service
    val isConnected: StateFlow<Boolean> = AirbridgeService.isConnected
    val connectedDeviceName: StateFlow<String?> = AirbridgeService.connectedDeviceName
    val connectedHost: StateFlow<String?> = AirbridgeService.connectedHost
    val connectedSince: StateFlow<Long?> = AirbridgeService.connectedSince
    val recentActivity: StateFlow<List<ActivityItem>> = AirbridgeService.recentActivity
    val stats: StateFlow<Stats> = AirbridgeService.statsFlow
    val transferProgress: StateFlow<Float?> = AirbridgeService.transferProgress
    val transferTotalBytes: StateFlow<Long> = AirbridgeService.transferTotalBytes
    val transferFileName: StateFlow<String?> = AirbridgeService.transferFileName
    val transferSpeedBps: StateFlow<Long> = AirbridgeService.transferSpeedBps
    val transferEtaSeconds: StateFlow<Int> = AirbridgeService.transferEtaSeconds
    val transferSpeedHistory: StateFlow<List<Float>> = AirbridgeService.transferSpeedHistory
    val transferIsSending: StateFlow<Boolean> = AirbridgeService.transferIsSending

    // Mac Files Browser state
    val macFilesEntries = AirbridgeService.macFilesEntries
    val macFilesPath = AirbridgeService.macFilesPath
    val macFilesNeedsPermission = AirbridgeService.macFilesNeedsPermission
    val macFilesLoading = AirbridgeService.macFilesLoading
    val macFilesLoadedPath = AirbridgeService.macFilesLoadedPath
    val macFilesThumbnails = AirbridgeService.macFilesThumbnails
    val macFolderStats = AirbridgeService.macFolderStats
    val macDownloadedNames = AirbridgeService.macDownloadedNames
    val macDownloadProgress = AirbridgeService.macDownloadProgress
    val macDownloadFailedNames = AirbridgeService.macDownloadFailedNames

    // Headphone handoff
    val macHeadphoneState = AirbridgeService.macHeadphoneState
    val headphoneHandoffPhase = AirbridgeService.headphoneHandoffPhase

    fun startService() {
        // The demo build shows a fake Mac and never starts discovery or networking.
        if (com.airbridge.BuildConfig.DEMO) return
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_START_DISCOVERY
        }
        getApplication<Application>().startForegroundService(intent)
    }

    /**
     * Nudge the service to re-run discovery when the app returns to the
     * foreground. The service ignores it while connected, so this is a no-op in
     * the common case and an instant recovery when a background discovery had
     * gone stale (missed network edge). Cheaper than waiting for the watchdog.
     */
    fun rediscover() {
        if (com.airbridge.BuildConfig.DEMO) return
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_REDISCOVER
        }
        getApplication<Application>().startForegroundService(intent)
    }

    fun stopService() {
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_DISCONNECT
        }
        getApplication<Application>().startService(intent)
    }

    fun takeoverHeadphones() {
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_HEADPHONE_TAKEOVER
        }
        getApplication<Application>().startForegroundService(intent)
    }

    fun disconnect() {
        stopService()
    }

    fun reconnect() {
        startService()
    }

    fun sendClipboard(text: String) {
        AirbridgeService.sendClipboardToMac(ContentType.PLAIN_TEXT, text)
    }

    fun sendPing() {
        AirbridgeService.sendPing()
    }

    fun cancelTransfer() {
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_CANCEL_TRANSFER
        }
        getApplication<Application>().startService(intent)
    }

    fun sendFile(uri: Uri) {
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_SEND_FILE
            data = uri
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        getApplication<Application>().startService(intent)
    }

    // Mac Files Browser actions

    fun openMacFolder(
        path: String,
        sortBy: String = "name",
        sortDir: String = "asc",
        foldersFirst: Boolean = true,
        query: String = ""
    ) = AirbridgeService.requestMacFilesList(path, 0, sortBy, sortDir, foldersFirst, query)

    fun requestMacThumb(path: String) = AirbridgeService.requestMacFileThumbnail(path)

    fun requestMacStats(path: String) = AirbridgeService.requestMacFolderStats(path)

    fun downloadMacFile(path: String) = AirbridgeService.downloadMacFile(path)

    val macPreview = AirbridgeService.macPreview
    fun previewMacFile(path: String, share: Boolean = false) {
        // No service in the demo build: DemoApp answers the request itself.
        if (com.airbridge.BuildConfig.DEMO) {
            macPreview.value = AirbridgeService.Companion.MacPreview(path, path.substringAfterLast('/'), share = share)
            return
        }
        AirbridgeService.previewMacFile(path, share)
    }
    fun closeMacPreview() = AirbridgeService.closeMacPreview()
    fun saveMacPreview() = AirbridgeService.saveMacPreview()

    fun uploadToMac(uri: Uri, destinationDir: String) {
        val intent = Intent(getApplication(), AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_SEND_FILE
            putExtra(AirbridgeService.EXTRA_FILE_URI, uri)
            putExtra(AirbridgeService.EXTRA_DESTINATION_DIR, destinationDir)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        getApplication<Application>().startService(intent)
    }

    /**
     * Pairs with the Mac whose QR code was scanned. How it goes is reported
     * through [AirbridgeService.pairingState]. The Mac is stored only once it
     * has accepted this phone (AirbridgeService, PairResponse).
     */
    fun handlePairingPayload(payload: PairingPayload) {
        val context = getApplication<Application>()

        // A QR with no TLS fingerprint comes from a pre-TLS Mac app. Both apps
        // ship together — refuse instead of pairing without a pin.
        if (payload.certFingerprint.isBlank()) {
            Log.e("MainViewModel", "Pairing QR has no cert_fingerprint — Mac app is outdated, refusing to pair")
            AirbridgeService.pairingState.value = PairingState.Failed(PairingFailure.MAC_OUTDATED)
            return
        }

        val phonePublicKey = try {
            com.airbridge.security.KeyManager(context).getRawPublicKeyBase64()
        } catch (e: Exception) {
            Log.e("MainViewModel", "This phone's pairing key is unavailable", e)
            AirbridgeService.pairingState.value = PairingState.Failed(PairingFailure.NO_KEY)
            return
        }

        // Sent once the WebSocket connects. The Mac's key from the QR is
        // carried along so the service can verify that the PairResponse
        // presents the same key (MITM protection during pairing).
        AirbridgeService.pairingState.value = PairingState.InProgress
        AirbridgeService.scannedPairRequest = AirbridgeService.PendingPairRequest(
            deviceName = android.os.Build.MODEL,
            phonePublicKeyBase64 = phonePublicKey,
            pairingToken = payload.pairingToken,
            expectedMacPublicKeyBase64 = payload.publicKey,
            certFingerprint = payload.certFingerprint
        )

        val intent = Intent(context, AirbridgeService::class.java).apply {
            action = AirbridgeService.ACTION_CONNECT
            putExtra(AirbridgeService.EXTRA_HOST, payload.host)
            putExtra(AirbridgeService.EXTRA_PORT, payload.port)
            putExtra(AirbridgeService.EXTRA_CERT_FINGERPRINT, payload.certFingerprint)
        }
        context.startForegroundService(intent)
    }
}
