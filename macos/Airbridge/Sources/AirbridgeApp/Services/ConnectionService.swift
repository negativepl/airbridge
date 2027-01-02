import Foundation
import Synchronization
import Network
import os
// SecIdentity is immutable and thread-safe but not marked Sendable in the SDK;
// @preconcurrency downgrades the (false-positive) actor-crossing diagnostics.
@preconcurrency import Security
import SwiftUI
import AppKit
import Protocol
import AirbridgeSecurity
import Clipboard
import Networking
import Pairing

/// Delegate protocol for services that handle specific message types.
@MainActor
protocol MessageHandler: AnyObject {
    func handleMessage(_ message: Message)
    /// Variant carrying the originating connection — implemented by handlers
    /// that must reply to (or key state by) the sending device.
    func handleMessage(_ message: Message, from connectionId: String)
}

extension MessageHandler {
    func handleMessage(_ message: Message, from connectionId: String) {
        handleMessage(message)
    }
}

/// Implemented by handlers whose in-flight request state is keyed to the
/// active device (Gallery, SMS, Files). Called whenever `activeDeviceId`
/// changes — a manual switch, the active device dropping (silent re-target
/// to another phone), or a full disconnect — so stale loading state from the
/// previous device never blocks or mislabels the next one.
@MainActor
protocol ActiveDeviceObserver: AnyObject {
    func activeDeviceChanged()
}

/// Manages WebSocket + HTTP server lifecycle, Bonjour advertisement,
/// authentication, and message routing to registered handlers.
/// Machine-readable connection state. Views must branch on this instead of
/// string-matching `statusMessage`, which is display-only text.
enum ConnectionPhase: Equatable {
    /// Server is starting or restarting (launch, reconnect, network change).
    case starting
    /// Server is advertising and waiting for the phone to connect.
    case listening
    /// A paired phone is connected and authenticated.
    case connected
    /// User disconnected manually; waiting for an explicit reconnect.
    case disconnected
    /// Server was stopped (app quitting or mid-restart).
    case stopped
    /// Server failed to start.
    case error
}

enum HeadphoneHandoffPhase: Equatable { case idle, inProgress, failed }

/// Why a headphone handoff was initiated — drives cooldown bookkeeping.
/// There is no `.auto` case: the auto-switch engine only ever shows the
/// ask-first island prompt (`ConnectionService.confirmHeadphoneSwitch`),
/// which fires a `.manual` takeover once the user confirms — the same path
/// the Home button uses.
enum HandoffTrigger { case manual, moveBack }

/// Last headphone state the phone reported.
struct PhoneHeadphoneState: Equatable {
    let connected: Bool
    let address: String
    let name: String
    let audioActive: Bool?
}

@Observable
@MainActor
final class ConnectionService {

    // MARK: - Observable State

    private let log = Logger(subsystem: "com.airbridge.macos", category: "Connection")

    /// Single source of truth for live phone connections. The legacy scalar
    /// properties below are computed views over this so existing consumers
    /// (menu bar, view models, upload validation) keep working unchanged.
    private(set) var connectedDevices: [ConnectedDevice] = []

    /// The device the single-device UI surfaces (menu bar, legacy reads) fall
    /// back to — the most recently added connection.
    var primaryDevice: ConnectedDevice? { connectedDevices.last }

    /// The phone that device-specific actions target (Gallery, Files, SMS, file
    /// send, ring). With multiple phones connected, the user picks it; with one,
    /// it is simply that one.
    private(set) var activeDeviceId: String?
    var activeDevice: ConnectedDevice? {
        connectedDevices.first { $0.connectionId == activeDeviceId } ?? primaryDevice
    }

    func setActiveDevice(_ connectionId: String) {
        guard connectedDevices.contains(where: { $0.connectionId == connectionId }) else { return }
        updateActiveDeviceId(connectionId)
    }

    /// Single funnel for `activeDeviceId` mutations — notifies device-scoped
    /// handlers when the value actually changes so they can drop in-flight
    /// state that belonged to the previous device.
    private func updateActiveDeviceId(_ newId: String?) {
        guard newId != activeDeviceId else { return }
        activeDeviceId = newId
        for handler in [galleryHandler, smsHandler, filesHandler] {
            (handler as? ActiveDeviceObserver)?.activeDeviceChanged()
        }
    }

    /// Send a message only to the active device. No-op when none is connected.
    func sendToActive(_ message: Message) async throws {
        #if DEBUG
        if DemoMode.isEnabled { DemoPhone.shared.respond(to: message); return }
        #endif
        guard let id = activeDevice?.connectionId else { return }
        try await server.sendTo(message, connectionId: id)
    }

    var isConnected: Bool { !connectedDevices.isEmpty }
    var connectedDeviceName: String { primaryDevice?.name ?? "" }
    var deviceInfo: DeviceInfo? { primaryDevice?.deviceInfo }
    /// The active phone can bring a scan or photo request to the user. An
    /// older phone, or one not reported yet, counts as able.
    var phoneCanCapture: Bool { activeDevice?.deviceInfo?.captureReady ?? true }
    /// The active phone takes several files under one batch offer (one
    /// question for all of them). Older phones get one offer per file.
    var phoneTakesBatchOffers: Bool { activeDevice?.deviceInfo?.batchOffers ?? false }
    /// The phone's wallpaper (JPEG) for the Home hero, à la Phone Link.
    var phoneWallpaper: Data? { primaryDevice?.wallpaper }
    var connectedClientIP: String? { primaryDevice?.clientIP }
    private(set) var statusMessage: String = "Idle"
    /// Kept in sync with every `statusMessage`/`isConnected` change.
    private(set) var phase: ConnectionPhase = .starting
    /// The user disconnected the phone here: the server stays off, so the phone
    /// cannot come back by itself, until `reconnect()`.
    private(set) var manuallyDisconnected: Bool = false
    /// Czy telefon aktualnie dzwoni (sterowanie przyciskiem „Zadzwoń/Zatrzymaj" w pasku menu).
    /// Dotyczy aktywnego telefonu: inny dzwoni dalej na swojej stronie.
    var isRinging: Bool { activeDevice.map { ringing.contains($0.publicKey) } ?? false }
    /// Dzwoniące telefony według klucza, bo ponowne połączenie zmienia connectionId.
    private var ringing: Set<String> = []

    // MARK: - Dependencies

    /// Demo mode keeps its invented pairing in memory, never on disk.
    @ObservationIgnored let keyManager = DemoMode.isEnabled ? KeyManager.ephemeral() : KeyManager.persistent()
    /// Owns the persistent self-signed TLS identity served by all listeners.
    @ObservationIgnored private let tlsIdentityManager = TLSIdentityManager()
    @ObservationIgnored private var _pairingManager: PairingManager?
    var pairingManager: PairingManager {
        if let pm = _pairingManager { return pm }
        let pm = PairingManager(keyManager: keyManager)
        _pairingManager = pm
        return pm
    }
    @ObservationIgnored let server: WebSocketServer
    @ObservationIgnored let httpServer = HttpUploadServer(port: 8766)
    /// Thread-safe mirror of `connectedClientIP` readable from the HTTP
    /// server's actor context (the sender validator closure).
    @ObservationIgnored private let allowedUploadSender = AllowedSenderStore()
    var mirrorService: MirrorService?
    var pairingService: PairingService?
    /// Typed ref so a dropped connection can dismiss an orphaned incoming-file popup.
    var fileTransferService: FileTransferService?
    var bluetoothAudio: BluetoothAudioService?
    /// Unused on the success path now that auto-switch only ever shows the
    /// ask-first island prompt (never switches silently); kept so
    /// `clearDelivered()` can still clean up a stale "switched to Mac"
    /// notification a user might have delivered from a previous build.
    var handoffNotifier: HandoffNotifier?
    /// Last headphone state the phone reported (nil until it says anything).
    var phoneHeadphoneState: PhoneHeadphoneState?
    var headphoneHandoffPhase: HeadphoneHandoffPhase = .idle
    /// Drives the island's ask-first prompt state (`TransferPopupState.headphonePrompt`).
    /// Observed by `TransferPopupView`; set/cleared only from this file.
    var headphonePromptVisible = false

    /// A call ringing on the phone, shown on the island with Answer / Decline.
    struct IncomingCall: Equatable {
        let callId: String
        let caller: String
        let canAnswer: Bool
        let canDecline: Bool
        let connectionId: String
    }
    /// Answered from this Mac: the call goes on on the phone, and the island
    /// keeps it (time and End) until the phone reports it over.
    struct ActiveCall: Equatable {
        let callId: String
        let caller: String
        let connectionId: String
        let startedAt: Date
        let headphonesMoved: Bool
    }
    var incomingCall: IncomingCall?
    var activeCall: ActiveCall?
    @ObservationIgnored private var handoffTimeoutTask: Task<Void, Never>?
    /// Auto-clears a `.failed` handoff back to `.idle` (see `markHandoffFailed`).
    @ObservationIgnored private var handoffFailedResetTask: Task<Void, Never>?
    /// How long the `.failed` phase stays visible before returning to `.idle`.
    /// Internal so tests can shrink it.
    @ObservationIgnored var handoffFailedResetNanos: UInt64 = 5_000_000_000
    @ObservationIgnored private var pendingHandoffTrigger: HandoffTrigger = .manual
    @ObservationIgnored private var headphonePromptAutoHideTask: Task<Void, Never>?
    /// Cooldowns so auto-switch doesn't fight a handoff that just happened —
    /// 20 s after ANY handoff, 30 s after a manually-triggered one. Move-back
    /// bypasses both (it isn't gated by `autoSwitchIfAppropriate`) and re-arms
    /// them like any other successful handoff.
    @ObservationIgnored private var lastHandoffAt: Date = .distantPast
    @ObservationIgnored private var lastManualHandoffAt: Date = .distantPast
    /// Min gap between ask-first prompts, and de-dup while one is showing
    /// (a shown prompt auto-hides after 10 s, well inside this window).
    @ObservationIgnored private var lastPromptAt: Date = .distantPast
    private let macFilesService = MacFilesService()
    private var serverStarted = false
    @ObservationIgnored private var pathMonitor: NetworkChangeMonitor?

    init(port: UInt16 = 8765) {
        server = WebSocketServer(port: port)
    }

    // MARK: - Message Handlers

    private var clipboardHandler: MessageHandler?
    @ObservationIgnored private var macInfoTask: Task<Void, Never>?
    private var fileTransferHandler: MessageHandler?
    private var galleryHandler: MessageHandler?
    private var smsHandler: MessageHandler?
    private var filesHandler: MessageHandler?
    private var notificationHandler: MessageHandler?
    var liveUpdates: PhoneLiveUpdates?

    func registerHandlers(
        clipboard: MessageHandler,
        fileTransfer: MessageHandler,
        gallery: MessageHandler,
        sms: MessageHandler,
        files: MessageHandler,
        notifications: MessageHandler
    ) {
        self.clipboardHandler = clipboard
        self.fileTransferHandler = fileTransfer
        self.galleryHandler = gallery
        self.smsHandler = sms
        self.filesHandler = files
        self.notificationHandler = notifications
    }

    // MARK: - Server Lifecycle

    func startServer() {
        Task { await startServerNow() }
    }

    private func startServerNow() async {
        // Demo mode has no network: its phone is DemoPhone.
        guard !DemoMode.isEnabled, !serverStarted else { return }
        serverStarted = true
        statusMessage = String(localized: "Starting…")
        phase = .starting
        startDeviceInfoPolling()
        startWallpaperWatch()

        do {
            macFilesService.configure(server: server, uploadServer: httpServer)
            // Only currently connected (paired + authenticated) phones may talk to
            // the upload server; with no phone connected, the set is empty → reject
            // all. Installed before start() so there is no allow-all window.
            let allowed = allowedUploadSender
            await httpServer.setSenderValidator { remoteHost in
                let normalized = HttpUploadServer.normalizeHost(remoteHost)
                return allowed.hosts.contains { HttpUploadServer.normalizeHost($0) == normalized }
            }
            try await goOnline()
            statusMessage = String(localized: "Waiting for connection")
            phase = .listening
        } catch {
            statusMessage = String(localized: "Server failed: \(error.localizedDescription)")
            phase = .error
            serverStarted = false
        }
    }

    /// Opens the listeners and announces this Mac on the network. Tests replace
    /// it, so that a real phone does not find them.
    @ObservationIgnored lazy var goOnline: @MainActor () async throws -> Void = { [weak self] in
        guard let self else { return }
        try await httpServer.start(tlsIdentity: tlsIdentityManager.identity())
        try await advertiseServer()
        keyManager.migrateFromSingleDevice()
        startNetworkMonitor()
    }

    /// (Re)start the WebSocket listener and (re)register the Bonjour service so
    /// it advertises on the Mac's current network address.
    private func advertiseServer() async throws {
        let httpPort = await httpServer.actualPort ?? 8766
        let deviceName = Host.current().localizedName ?? "Mac"
        let identity = try keyManager.getOrCreateIdentity()
        let fingerprint = keyManager.fingerprintOf(identity.publicKeyBase64)
        let mPort = mirrorService?.actualPort
        let tlsIdentity = try tlsIdentityManager.identity()
        let certFingerprint = try tlsIdentityManager.certificateFingerprint()
        try await server.start(tlsIdentity: tlsIdentity, bonjourName: deviceName, httpPort: httpPort, mirrorPort: mPort, publicKeyFingerprint: fingerprint, certFingerprint: certFingerprint)
        await configureServerCallbacks()
    }

    /// Lowercase SHA-256 hex over the Mac's TLS certificate DER — embedded in
    /// the pairing QR code so the phone can pin it.
    func tlsCertificateFingerprint() throws -> String {
        try tlsIdentityManager.certificateFingerprint()
    }

    private func startNetworkMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NetworkChangeMonitor { [weak self] in
            Task { @MainActor in self?.handleNetworkChange() }
        }
        pathMonitor = monitor
        monitor.start()
    }

    // Serializes server restarts: only one runs at a time. A restart request
    // arriving mid-restart collapses into a single catch-up pass (no queue).
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored private var restartPending = false
    @ObservationIgnored private var fullRestartRequested = false

    /// Brings the server to the state wanted now: off after a manual
    /// disconnect, otherwise restarted (`full`) or announced again.
    private func requestRestart(full: Bool) {
        if full { fullRestartRequested = true }
        if isRestarting {
            restartPending = true
            return
        }
        isRestarting = true
        Task {
            await runRestartCatchingUp {
                if manuallyDisconnected {
                    // An upload under way may finish; a new one is refused,
                    // as no phone is connected.
                    await server.stop()
                    if manuallyDisconnected { showDisconnected() }
                } else if fullRestartRequested {
                    fullRestartRequested = false
                    await stopServer()
                    try? await Task.sleep(for: .milliseconds(500))
                    // Disconnected meanwhile: the next pass takes over.
                    if !manuallyDisconnected { await startServerNow() }
                } else if serverStarted {
                    await advertiseAgain()
                }
            }
        }
    }

    /// Runs one restart `pass`, then repeats it as long as another restart
    /// request (network change / reconnect) arrived mid-pass, so no request
    /// is ever dropped. Callers must set `isRestarting = true` before
    /// spawning the task that awaits this.
    private func runRestartCatchingUp(_ pass: @MainActor () async -> Void) async {
        defer { isRestarting = false }
        repeat {
            restartPending = false
            await pass()
        } while restartPending
    }

    /// The Mac moved to a different network: re-advertise Bonjour on the new IP
    /// so the phone can rediscover us. The phone is the side that reconnects.
    private func handleNetworkChange() {
        log.notice("handleNetworkChange: serverStarted=\(self.serverStarted, privacy: .public) manuallyDisconnected=\(self.manuallyDisconnected, privacy: .public) isRestarting=\(self.isRestarting, privacy: .public)")
        Diag.log("Connection", "handleNetworkChange: serverStarted=\(serverStarted) manuallyDisconnected=\(manuallyDisconnected) isRestarting=\(isRestarting) wasConnected=\(isConnected)")
        guard serverStarted, !manuallyDisconnected else { return }
        statusMessage = String(localized: "Network changed. Re-advertising…")
        phase = .starting
        requestRestart(full: false)
    }

    /// The new network address, with the servers left as they are otherwise.
    private func advertiseAgain() async {
        log.notice("network change: stopping + re-advertising server")
        await server.stop()
        // Reset connection state before trying to come back up, so the UI
        // never shows "Connected" on a dead server if advertising fails.
        resetConnectionState()
        do {
            try await advertiseServer()
            Diag.log("Connection", "re-advertise OK — listening, waiting for phone to reconnect")
            statusMessage = String(localized: "Waiting for connection")
            phase = .listening
        } catch {
            Diag.log("Connection", "re-advertise FAILED: \(error.localizedDescription)")
            statusMessage = String(localized: "Server failed: \(error.localizedDescription)")
            phase = .error
        }
    }

    /// Stops both servers and returns only after their listeners have fully
    /// released their ports, so a follow-up start can re-bind immediately.
    func stopServer() async {
        pathMonitor?.stop()
        pathMonitor = nil
        resetConnectionState()
        statusMessage = String(localized: "Stopped")
        phase = .stopped
        serverStarted = false
        await server.stop()
        await httpServer.stop()
    }

    func reconnect() {
        manuallyDisconnected = false
        requestRestart(full: true)
    }

    /// Drops the phone and turns the server off. Closing the connections alone
    /// is not enough: the phone reconnects by itself within a moment.
    func disconnect() {
        Diag.log("Connection", "disconnected by the user")
        manuallyDisconnected = true
        mirrorService?.endAllSharing()
        fileTransferService?.dropQueuedSends()
        // The server reports nothing for connections it closes itself.
        connectedDevices.map(\.connectionId).forEach(handleClientDisconnected)
        resetConnectionState()
        showDisconnected()
        requestRestart(full: false)
    }

    private func showDisconnected() {
        statusMessage = String(localized: "Disconnected")
        phase = .disconnected
    }

    private func resetConnectionState() {
        connectedDevices.removeAll()
        refreshAllowedUploadHosts()
        ensureActiveDeviceValid()
    }

    // MARK: - Broadcasting

    func broadcast(_ message: Message) async throws {
        guard !DemoMode.isEnabled else { return }
        try await server.broadcast(message)
    }

    func sendTo(_ message: Message, connectionId: String) async throws {
        guard !DemoMode.isEnabled else { return }
        try await server.sendTo(message, connectionId: connectionId)
    }

    /// Tells the phones about a setting of this Mac they go by (what happens to
    /// a shared link), without waiting for them to ask.
    func sendMacInfo() {
        macInfoTask?.cancel()
        let phones = connectedDevices.map(\.connectionId)
        guard !phones.isEmpty, !DemoMode.isEnabled else { return }
        macInfoTask = Task.detached(priority: .utility) { [server] in
            let info = MacSystemInfo.collect()
            for phone in phones where !Task.isCancelled {
                try? await server.sendTo(.macInfoResponse(info: info), connectionId: phone)
            }
        }
    }

    /// Poproś telefon o świeże DeviceInfo (np. cyklicznie, dla stanu ładowania na żywo).
    func requestDeviceInfo() {
        Task { try? await server.broadcast(.deviceInfoRequest) }
    }

    /// Globalna pętla odświeżania DeviceInfo (bateria itp.) co 15 s, niezależna od
    /// otwartego okna — żeby pasek menu miał aktualny stan także przy zamkniętym oknie.
    private var deviceInfoPollTask: Task<Void, Never>?
    private func startDeviceInfoPolling() {
        deviceInfoPollTask?.cancel()
        deviceInfoPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self else { return }
                if self.isConnected {
                    try? await self.server.broadcast(.deviceInfoRequest)
                }
            }
        }
    }

    /// Wallpaper watch. The phone pulls the wallpaper once on connect; a change
    /// on the Mac has to be pushed. macOS writes every wallpaper change to
    /// ~/Library/Application Support/com.apple.wallpaper/Store, so a file-system
    /// event source on that directory is the signal: no polling, nothing runs
    /// until the wallpaper actually changes. Debounced, because a change lands
    /// as a few writes.
    private var wallpaperWatchSource: DispatchSourceFileSystemObject?
    private var wallpaperPushTask: Task<Void, Never>?
    private func startWallpaperWatch() {
        wallpaperWatchSource?.cancel()
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store")
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .extend], queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleWallpaperPush() }
        source.setCancelHandler { close(fd) }
        source.resume()
        wallpaperWatchSource = source
    }

    private func scheduleWallpaperPush() {
        wallpaperPushTask?.cancel()
        wallpaperPushTask = Task { [weak self] in
            // Let the new wallpaper render before capturing it.
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, !Task.isCancelled, self.isConnected else { return }
            let image = await MacSystemInfo.wallpaperJPEGBase64()
            try? await self.server.broadcast(.macWallpaperResponse(imageBase64: image))
        }
    }

    /// Zadzwoń na telefon (głośny alarm) / zatrzymaj dzwonienie.
    @ObservationIgnored private var ringResets: [String: Task<Void, Never>] = [:]

    /// Asks the phone to take the headphones back from this Mac.
    func sendHeadphonesToPhone() {
        Task { try? await sendToActive(.headphoneTakeoverRequest) }
    }

    func ringPhone() {
        guard let phone = activeDevice?.publicKey else { return }
        ringing.insert(phone)
        Task { try? await sendToActive(.phoneRing) }
        // Telefon sam wycisza się po 30 s — zsynchronizuj przycisk nawet gdyby
        // potwierdzenie PhoneRingStop nie dotarło.
        ringResets[phone]?.cancel()
        ringResets[phone] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.ringing.remove(phone)
        }
    }

    func stopRingPhone() {
        guard let phone = activeDevice?.publicKey else { return }
        ringEnded(phone)
        Task { try? await sendToActive(.phoneRingStop) }
    }

    /// Telefon zgłosił, że dzwonek ucichł (przycisk na telefonie / auto-stop).
    func handlePhoneRingStopped(connectionId: String) {
        guard let phone = connectedDevices.first(where: { $0.connectionId == connectionId })?.publicKey else { return }
        ringEnded(phone)
    }

    private func ringEnded(_ phone: String) {
        ringing.remove(phone)
        ringResets.removeValue(forKey: phone)?.cancel()
    }

    // MARK: - Headphone Handoff

    /// Phone asked us to release the headphones so it can take them.
    private func handleHeadphoneReleaseRequest(address: String, from connectionId: String) {
        let address = BluetoothAudioService.canonicalAddress(address)
        guard let ba = bluetoothAudio, ba.enabled, ba.selectedAddress == address else {
            Task { try? await server.sendTo(
                .headphoneReleaseResponse(ok: false, error: "not_configured"),
                connectionId: connectionId) }
            return
        }
        Task {
            let ok = await ba.release()
            try? await server.sendTo(
                .headphoneReleaseResponse(ok: ok, error: ok ? nil : "release_failed"),
                connectionId: connectionId)
            // The phone just took the headphones over — this is a completed
            // handoff in the other direction, so it still arms the cooldown.
            if ok {
                self.lastHandoffAt = Date()
                // Stale "switched to Mac" notification (if any) no longer
                // applies — the phone just took them back.
                self.handoffNotifier?.clearDelivered()
            }
        }
    }

    /// Mac-initiated takeover: ask the phone to release, then connect locally.
    /// `trigger` is bookkeeping only — cooldowns are enforced by
    /// `autoSwitchIfAppropriate`, not here, so `.moveBack` callers bypass them
    /// simply by calling this directly.
    func takeoverHeadphones(trigger: HandoffTrigger = .manual) {
        guard headphoneHandoffPhase != .inProgress else { return }
        guard let ba = bluetoothAudio, ba.enabled, let address = ba.selectedAddress else {
            // The button can outlive the configuration (stale UI state) —
            // surface a failure instead of silently ignoring the click.
            Diag.log("Headphone", "takeover requested but handoff is not configured")
            markHandoffFailed()
            return
        }
        headphoneHandoffPhase = .inProgress
        pendingHandoffTrigger = trigger
        Task { try? await sendToActive(.headphoneReleaseRequest(address: address)) }
        handoffTimeoutTask?.cancel()
        handoffTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.headphoneHandoffPhase == .inProgress {
                Diag.log("Headphone", "takeover timed out waiting for the phone's release response")
                self.markHandoffFailed()
            }
        }
    }

    /// Transition to `.failed` and auto-return to `.idle` after a short beat:
    /// the failure stays visible (Home error text, menu bar row) but never
    /// lingers as stale state. Internal so tests can drive it directly.
    func markHandoffFailed() {
        headphoneHandoffPhase = .failed
        handoffFailedResetTask?.cancel()
        handoffFailedResetTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.handoffFailedResetNanos)
            guard !Task.isCancelled, self.headphoneHandoffPhase == .failed else { return }
            self.headphoneHandoffPhase = .idle
        }
    }

    /// Ask-first engine: called on the rising edge of `bluetoothAudio`'s
    /// system audio activity. Never switches silently — instead it shows the
    /// island's headphone prompt (`headphonePromptVisible`) so the user can
    /// confirm the takeover with one click, only when the phone isn't already
    /// the one playing through them and outside the post-handoff/prompt
    /// cooldown windows. Skips the prompt entirely while the island is busy
    /// with a file transfer — those take priority over the question.
    func autoSwitchIfAppropriate() {
        guard let ba = bluetoothAudio, ba.enabled, ba.autoSwitchEnabled,
              isConnected,
              phoneHeadphoneState?.connected == true,
              // Deliberately NOT gated on the phone's audioActive: activity
              // signals linger after playback stops and were blocking the
              // prompt. Ask-first makes the question cheap — the user decides.
              headphoneHandoffPhase != .inProgress,
              !headphonePromptVisible,
              !isTransferPopupBusy(),
              Date().timeIntervalSince(lastHandoffAt) > 20,
              Date().timeIntervalSince(lastManualHandoffAt) > 30,
              Date().timeIntervalSince(lastPromptAt) > 30
        else { return }
        showHeadphonePrompt()
    }

    /// Whether the island is currently occupied by a file-transfer state
    /// (incoming offer, waiting for accept, rejected, or actively
    /// transferring) — those take priority over the ask-first prompt.
    private func isTransferPopupBusy() -> Bool {
        guard let fts = fileTransferService else { return false }
        return fts.hasIncomingOffer || fts.isWaitingForAccept || fts.isRejected || fts.fileTransferProgress > 0
    }

    /// Show the island's ask-first prompt and arm its own 10 s auto-hide.
    private func showHeadphonePrompt() {
        lastPromptAt = Date()
        headphonePromptVisible = true
        TransferPopup.shared.show()
        headphonePromptAutoHideTask?.cancel()
        headphonePromptAutoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.hideHeadphonePrompt()
        }
    }

    /// Clears the prompt AND puts the island window away — without the hide
    /// the popup falls back to the idle "drop file here" state and lingers
    /// on screen. A transfer that grabbed the popup meanwhile keeps it.
    private func hideHeadphonePrompt() {
        headphonePromptVisible = false
        if !isTransferPopupBusy() {
            TransferPopup.shared.hide(delay: 0)
        }
    }

    // MARK: - Calls

    /// UserDefaults key of the Settings switch for the incoming-call island (on by default).
    static let showIncomingCallsKey = "showIncomingCalls"

    private func handleIncomingCall(_ call: IncomingCall) {
        guard UserDefaults.standard.object(forKey: Self.showIncomingCallsKey) as? Bool ?? true else {
            Diag.log("Call", "ringing, island turned off in Settings")
            return
        }
        let isNew = incomingCall?.callId != call.callId
        Diag.log("Call", "ringing (answer=\(call.canAnswer), decline=\(call.canDecline), new=\(isNew))")
        incomingCall = call
        TransferPopup.shared.show()
        if isNew { playCallSound() }
    }

    /// The phone reports the call over (declined, missed, or a call in progress hung up).
    private func handleCallEnded(callId: String) {
        if incomingCall?.callId == callId {
            Diag.log("Call", "stopped ringing")
            incomingCall = nil
        } else if activeCall?.callId == callId {
            Diag.log("Call", "ended")
            activeCall = nil
        } else {
            return
        }
        hideIslandUnlessBusy()
    }

    /// The phone reports the ringing call answered. Answered on the phone
    /// itself, the island just goes away: the call is in the user's hand.
    private func handleCallActive(callId: String) {
        guard incomingCall?.callId == callId else { return }
        Diag.log("Call", "answered on the phone")
        incomingCall = nil
        hideIslandUnlessBusy()
    }

    /// Island "Answer": the phone answers, so the call continues on the
    /// phone. Headphones on this Mac move to the phone with it.
    func answerCall() {
        guard let call = incomingCall else { return }
        let moveHeadphones = bluetoothAudio?.enabled == true && bluetoothAudio?.selectedConnected == true
        send(.callAction(callId: call.callId, answer: true, moveHeadphones: moveHeadphones), to: call.connectionId)
        incomingCall = nil
        activeCall = ActiveCall(callId: call.callId, caller: call.caller, connectionId: call.connectionId,
                                startedAt: Date(), headphonesMoved: moveHeadphones)
    }

    /// Island "End" on a call answered here: the phone hangs it up.
    func endCall() {
        guard let call = activeCall else { return }
        send(.callAction(callId: call.callId, answer: false, moveHeadphones: false), to: call.connectionId)
        activeCall = nil
        hideIslandUnlessBusy()
    }

    /// Island "Decline": the phone presses its own Decline button.
    func declineCall() {
        guard let call = incomingCall else { return }
        send(.callAction(callId: call.callId, answer: false, moveHeadphones: false), to: call.connectionId)
        incomingCall = nil
        hideIslandUnlessBusy()
    }

    private func send(_ message: Message, to connectionId: String) {
        Task { try? await server.sendTo(message, connectionId: connectionId) }
    }

    /// Puts the island away unless a transfer or another prompt still needs it.
    private func hideIslandUnlessBusy() {
        if !isTransferPopupBusy() && !headphonePromptVisible {
            TransferPopup.shared.hide(delay: 0)
        }
    }

    private func playCallSound() {
        guard UserDefaults.standard.bool(forKey: "playSound") else { return }
        NSSound(named: "Submarine")?.play()
    }

    /// User tapped "Switch" on the island prompt — same manual takeover the
    /// Home button uses.
    func confirmHeadphoneSwitch() {
        headphonePromptAutoHideTask?.cancel()
        headphonePromptAutoHideTask = nil
        hideHeadphonePrompt()
        takeoverHeadphones()
    }

    /// User tapped "Not now" (or the prompt auto-hid) — dismiss without
    /// switching.
    func dismissHeadphonePrompt() {
        headphonePromptAutoHideTask?.cancel()
        headphonePromptAutoHideTask = nil
        hideHeadphonePrompt()
    }

    private func handleHeadphoneReleaseResponse(ok: Bool, error: String?) {
        guard headphoneHandoffPhase == .inProgress else { return }
        handoffTimeoutTask?.cancel()
        let trigger = pendingHandoffTrigger
        guard ok, let ba = bluetoothAudio else {
            Diag.log("Headphone", "release refused by phone: \(error ?? "unknown")")
            markHandoffFailed()
            return
        }
        Task {
            let connected = await ba.takeover()
            if connected {
                self.headphoneHandoffPhase = .idle
            } else {
                Diag.log("Headphone", "local takeover failed after the phone released")
                self.markHandoffFailed()
            }
            guard connected else { return }
            self.lastHandoffAt = Date()
            switch trigger {
            case .manual:
                self.lastManualHandoffAt = Date()
            case .moveBack:
                // Move-back is a manual action too — re-arm both cooldowns so
                // the auto-switch engine doesn't immediately fight it.
                self.lastManualHandoffAt = Date()
            }
        }
    }

    // MARK: - Device Bookkeeping

    /// Add a new connection or update the existing one for `connectionId`.
    func upsertDevice(connectionId: String, publicKey: String, name: String, clientIP: String? = nil) {
        if let idx = connectedDevices.firstIndex(where: { $0.connectionId == connectionId }) {
            connectedDevices[idx].name = name
            if let clientIP { connectedDevices[idx].clientIP = clientIP }
        } else {
            // A device is identified by its pairing public key, not by the
            // socket: a quick reconnect authenticates on a new connection
            // while the stale one may still be tracked, and the same phone
            // would show up twice in the device switcher. Drop stale entries,
            // close their sockets, and carry over deviceInfo/wallpaper so the
            // label does not degrade to the pairing name until the next poll.
            let stale = connectedDevices.filter { $0.publicKey == publicKey }
            connectedDevices.removeAll { $0.publicKey == publicKey }
            for entry in stale {
                let staleId = entry.connectionId
                Diag.log("Connection", "dropping stale connection \(staleId) — device re-authenticated as \(connectionId)")
                Task { await server.disconnectClient(staleId) }
            }
            connectedDevices.append(ConnectedDevice(
                connectionId: connectionId, publicKey: publicKey,
                name: name, clientIP: clientIP,
                deviceInfo: stale.last?.deviceInfo, wallpaper: stale.last?.wallpaper))
        }
        refreshAllowedUploadHosts()
        ensureActiveDeviceValid()
    }

    /// Attach the phone-reported device info to its connection entry.
    func setDeviceInfo(_ info: DeviceInfo, for connectionId: String) {
        if let idx = connectedDevices.firstIndex(where: { $0.connectionId == connectionId }) {
            connectedDevices[idx].deviceInfo = info
        }
    }

    /// Syncs the set of IPs allowed to upload to the currently connected devices.
    private func refreshAllowedUploadHosts() {
        allowedUploadSender.hosts = Set(connectedDevices.compactMap { $0.clientIP })
    }

    /// Keeps `activeDeviceId` pointing at a live device: defaults to the most
    /// recent connection when unset, and re-targets when the active one drops.
    private func ensureActiveDeviceValid() {
        if let id = activeDeviceId, connectedDevices.contains(where: { $0.connectionId == id }) { return }
        updateActiveDeviceId(connectedDevices.last?.connectionId)
    }

    /// Bumped whenever the paired-device list changes from the network side
    /// (a phone unpaired us), so Settings can refresh its list.
    private(set) var pairingRevision: Int = 0

    /// The phone removed this Mac from its paired devices: forget the phone here
    /// too and drop its connection.
    private func handleUnpair(from connectionId: String) {
        guard let device = connectedDevices.first(where: { $0.connectionId == connectionId }) else { return }
        Diag.log("Pairing", "\(device.name) unpaired us — removing the pairing")
        pairingManager.unpair(publicKey: device.publicKey)
        pairingRevision += 1
        Task { await server.disconnectClient(connectionId) }
        connectedDevices.removeAll { $0.connectionId == connectionId }
        refreshAllowedUploadHosts()
        ensureActiveDeviceValid()
        if connectedDevices.isEmpty {
            statusMessage = String(localized: "Disconnected")
            phase = .disconnected
        }
    }

    /// This Mac removed a phone's pairing: tell the phone (so it forgets us
    /// too) and drop only that phone's connections, leaving others alone.
    func notifyUnpair(publicKey: String) {
        let targets = connectedDevices.filter { $0.publicKey == publicKey }
        connectedDevices.removeAll { $0.publicKey == publicKey }
        refreshAllowedUploadHosts()
        ensureActiveDeviceValid()
        if connectedDevices.isEmpty {
            statusMessage = String(localized: "Disconnected")
            phase = .disconnected
        }
        Task {
            for device in targets {
                try? await server.sendTo(.unpair, connectionId: device.connectionId)
                await server.disconnectClient(device.connectionId)
            }
        }
    }

    /// Bumped on every successful pairing so the pairing UI can advance to the
    /// "Paired!" state even when another device is already connected (in which
    /// case `isConnected` does not transition false→true and would not fire).
    private(set) var pairedSignal: Int = 0
    func bumpPairedSignal() { pairedSignal += 1 }

    // MARK: - Auth Handling

    func handlePairRequest(deviceName: String, publicKey: String, token: String, from connectionId: String) {
        guard !manuallyDisconnected else { return }
        guard pairingManager.validateToken(token) else {
            // The server keeps listening and the phone may simply retry
            // pairing with a fresh token.
            phase = .listening
            statusMessage = String(localized: "Pairing rejected: invalid token")
            // Without an answer the phone could only wait and guess.
            Task {
                try? await server.sendTo(
                    .pairResponse(deviceName: "", publicKey: "", accepted: false, mirrorPort: nil),
                    connectionId: connectionId)
            }
            return
        }

        pairingManager.completePairing(deviceName: deviceName, publicKey: publicKey)
        upsertDevice(
            connectionId: connectionId,
            publicKey: publicKey,
            name: deviceName,
            clientIP: Self.hostPart(ofConnectionId: connectionId)
        )
        statusMessage = String(localized: "Paired with \(deviceName)")
        phase = .connected
        bumpPairedSignal()

        Task {
            await server.markAuthenticated(connectionId)
            do {
                let identity = try keyManager.getOrCreateIdentity()
                let macName = Host.current().localizedName ?? "Mac"
                // The mirror port goes with the answer, as in authResponse:
                // a phone that has just paired has no other source for it.
                let response = Message.pairResponse(
                    deviceName: macName,
                    publicKey: identity.publicKeyBase64,
                    accepted: true,
                    mirrorPort: mirrorService?.actualPort.map { Int($0) }
                )
                try await server.sendTo(response, connectionId: connectionId)
            } catch {
                #if DEBUG
                print("[ConnectionService] Failed to send pair response: \(error)")
                #endif
            }
            // A fresh pairing is a session too: pull the phone's info and
            // wallpaper for the Home card now, as the auth path does.
            await self.requestSessionData(connectionId: connectionId)
        }
    }

    /// What every trusted session start (auth after reconnect, fresh pairing)
    /// asks of the phone: richer device info, the wallpaper, and it tells the
    /// phone the current headphone state.
    private func requestSessionData(connectionId: String) async {
        try? await server.sendTo(.deviceInfoRequest, connectionId: connectionId)
        try? await server.sendTo(.wallpaperRequest, connectionId: connectionId)
        if let ba = bluetoothAudio, ba.enabled, let address = ba.selectedAddress {
            let name = ba.selectedName ?? address
            try? await server.sendTo(
                .headphoneState(connected: ba.selectedConnected, address: address, name: name, audioActive: ba.systemAudioActive),
                connectionId: connectionId)
        }
    }

    func handleAuthRequest(publicKey: String, signature: String, timestamp: Int64, protocolVersion: Int, from connectionId: String) {
        Task {
            // Signal-only for now: log the mismatch but keep accepting. Rejecting
            // is a future decision for when the protocol actually diverges.
            if protocolVersion != ProtocolConstants.version {
                NSLog("[ConnectionService] Protocol version mismatch: phone speaks \(protocolVersion), we speak \(ProtocolConstants.version)")
            }

            guard keyManager.isPairedByKey(publicKey) else {
                try? await server.sendTo(.authResponse(accepted: false, reason: "not_paired", mirrorPort: nil, protocolVersion: ProtocolConstants.version), connectionId: connectionId)
                await server.disconnectClient(connectionId)
                return
            }

            let timestampData = Data("\(timestamp)".utf8)
            guard let sigData = Data(base64Encoded: signature),
                  let valid = try? KeyManager.verify(message: timestampData, signature: sigData, publicKeyBase64: publicKey),
                  valid else {
                try? await server.sendTo(.authResponse(accepted: false, reason: "invalid_signature", mirrorPort: nil, protocolVersion: ProtocolConstants.version), connectionId: connectionId)
                await server.disconnectClient(connectionId)
                return
            }

            let now = Int64(Date().timeIntervalSince1970 * 1000)
            guard abs(now - timestamp) < 30_000 else {
                try? await server.sendTo(.authResponse(accepted: false, reason: "expired", mirrorPort: nil, protocolVersion: ProtocolConstants.version), connectionId: connectionId)
                await server.disconnectClient(connectionId)
                return
            }

            await server.markAuthenticated(connectionId)
            // Hand the phone our mirror server port over the application channel so
            // phone-initiated screen sharing works after every (re)connect — not only
            // right after a fresh Bonjour/NSD resolve (which is one-shot and lost on
            // process restart or WebSocket auto-reconnect).
            let mirrorPort = mirrorService?.actualPort.map { Int($0) }
            try? await server.sendTo(.authResponse(accepted: true, reason: nil, mirrorPort: mirrorPort, protocolVersion: ProtocolConstants.version), connectionId: connectionId)

            guard self.finishSignIn(publicKey: publicKey, connectionId: connectionId) else { return }

            // Device info, wallpaper, headphone state — targeted to this
            // connection so each device gets its own data.
            await self.requestSessionData(connectionId: connectionId)
        }
    }

    /// The phone counts as connected from here on, unless the user has
    /// disconnected it while it was signing in.
    @discardableResult
    func finishSignIn(publicKey: String, connectionId: String) -> Bool {
        guard !manuallyDisconnected else { return false }
        let device = keyManager.getPairedDevices().first { $0.publicKeyBase64 == publicKey }
        upsertDevice(
            connectionId: connectionId,
            publicKey: publicKey,
            name: device?.deviceName ?? String(localized: "Device"),
            clientIP: Self.hostPart(ofConnectionId: connectionId)
        )
        Diag.log("Connection", "phone connected + authenticated: \(device?.deviceName ?? "Device") @ \(Self.hostPart(ofConnectionId: connectionId) ?? "?")")
        statusMessage = String(localized: "Connected to \(connectedDeviceName)")
        phase = .connected
        return true
    }

    // MARK: - Message Routing

    private func handleMessage(_ message: Message, from connectionId: String) {
        switch message {
        case .authRequest(let publicKey, let signature, let timestamp, let protocolVersion):
            handleAuthRequest(publicKey: publicKey, signature: signature, timestamp: timestamp, protocolVersion: protocolVersion, from: connectionId)

        case .pairRequest(let deviceName, let publicKey, let pairingToken):
            handlePairRequest(deviceName: deviceName, publicKey: publicKey, token: pairingToken, from: connectionId)

        default:
            Task {
                let isAuth = await server.isAuthenticated(connectionId)
                guard isAuth else { return }
                await MainActor.run {
                    self.routeAuthenticatedMessage(message, from: connectionId)
                }
            }
        }
    }

    private func routeAuthenticatedMessage(_ message: Message, from connectionId: String) {
        switch message {
        case .clipboardUpdate, .clipboardResponse:
            clipboardHandler?.handleMessage(message)
        case .fileTransferAccept, .fileTransferReject, .fileTransferOffer, .fileTransferCancel, .captureCancelled:
            fileTransferHandler?.handleMessage(message, from: connectionId)
        case .galleryResponse, .galleryThumbnailResponse, .galleryPreviewResponse, .galleryDeleteResponse:
            galleryHandler?.handleMessage(message)
        case .smsConversationsResponse, .smsMessagesResponse, .smsSendResponse:
            smsHandler?.handleMessage(message)
        case .smsChanged:
            // Another phone's messages are not the ones shown.
            if connectionId == activeDevice?.connectionId { smsHandler?.handleMessage(message) }
        case .filesListResponse, .fileThumbnailResponse, .folderStatsResponse, .fileDeleteResponse:
            filesHandler?.handleMessage(message)
        case .notificationPosted:
            notificationHandler?.handleMessage(message)
        case .liveUpdate(let update):
            if let device = device(connectionId) { liveUpdates?.received(update, from: device) }
        case .liveUpdateEnded(let key):
            if let device = device(connectionId) { liveUpdates?.ended(key, from: device) }
        case .deviceInfoResponse(let info):
            setDeviceInfo(info, for: connectionId)
        case .wallpaperResponse(let imageBase64):
            if let idx = connectedDevices.firstIndex(where: { $0.connectionId == connectionId }) {
                connectedDevices[idx].wallpaper = imageBase64.isEmpty ? nil : Data(base64Encoded: imageBase64)
            }
        case .macFilesListRequest, .macFileThumbnailRequest, .macFolderStatsRequest, .macFileDownloadRequest:
            macFilesService.handle(message, connectionId: connectionId)
        case .macInfoRequest:
            // Off the main actor: the free-space query (URL.resourceValues →
            // CacheDelete) blocks for 45-55 ms and froze running animations.
            Task.detached(priority: .utility) { [server] in
                let info = MacSystemInfo.collect()
                try? await server.sendTo(.macInfoResponse(info: info), connectionId: connectionId)
            }
        case .macWallpaperRequest:
            Task {
                let image = await MacSystemInfo.wallpaperJPEGBase64()
                try? await server.sendTo(.macWallpaperResponse(imageBase64: image), connectionId: connectionId)
            }
        case .ping(let timestamp):
            Task { try? await server.broadcast(Message.pong(timestamp: timestamp)) }
        case let .callIncoming(callId, caller, canAnswer, canDecline):
            handleIncomingCall(IncomingCall(callId: callId, caller: caller, canAnswer: canAnswer,
                                            canDecline: canDecline, connectionId: connectionId))
        case let .callActive(callId):
            handleCallActive(callId: callId)
        case let .callEnded(callId):
            handleCallEnded(callId: callId)
        case .phoneRingStop:
            handlePhoneRingStopped(connectionId: connectionId)
        case .unpair:
            handleUnpair(from: connectionId)
        case let .headphoneState(connected, address, name, audioActive):
            Diag.log("Headphone", "phone reports connected=\(connected) (\(name))")
            phoneHeadphoneState = PhoneHeadphoneState(connected: connected, address: address, name: name, audioActive: audioActive)
        case let .headphoneReleaseRequest(address):
            handleHeadphoneReleaseRequest(address: address, from: connectionId)
        case let .headphoneReleaseResponse(ok, error):
            handleHeadphoneReleaseResponse(ok: ok, error: error)
        case .headphoneTakeoverRequest:
            // The phone is asking for the headphones back (its own Move-back
            // notification action) — honor it directly, bypassing cooldowns.
            takeoverHeadphones(trigger: .moveBack)
        default:
            break
        }
    }

    /// The phone behind a connection. Its key stays the same across reconnects.
    private func device(_ connectionId: String) -> String? {
        connectedDevices.first { $0.connectionId == connectionId }?.publicKey
    }

    /// One client dropped (server callback; internal so tests can drive it).
    /// `endpoint` is the connectionId ("host:port") — removes just that device,
    /// leaving any other connected phones intact, and cleans every piece of
    /// state that referenced it.
    func handleClientDisconnected(_ endpoint: String) {
        if let device = device(endpoint) { liveUpdates?.disconnected(device) }
        connectedDevices.removeAll { $0.connectionId == endpoint }
        refreshAllowedUploadHosts()
        ensureActiveDeviceValid()
        // Drop only this device's pending offers — other phones' offers
        // (and their in-flight uploads) stay untouched.
        fileTransferService?.deviceDisconnected(connectionId: endpoint)
        Diag.log("Connection", "client disconnected: \(endpoint) — remaining=\(connectedDevices.count)")
        if connectedDevices.isEmpty {
            // Dismiss any incoming-file popup orphaned by the dropped link.
            fileTransferService?.connectionLost()
            // Stale headphone/handoff state belonged to the phone that just
            // dropped — clear it rather than showing it against nothing.
            phoneHeadphoneState = nil
            handoffTimeoutTask?.cancel()
            handoffFailedResetTask?.cancel()
            headphoneHandoffPhase = .idle
            // A visible ask-first prompt refers to a takeover from the phone
            // that just dropped — dismiss it rather than leaving it dangling.
            dismissHeadphonePrompt()
            // So does a ringing call: nothing could answer it any more.
            if incomingCall != nil || activeCall != nil {
                incomingCall = nil
                activeCall = nil
                hideIslandUnlessBusy()
            }
            if !manuallyDisconnected {
                statusMessage = String(localized: "Waiting for connection")
                phase = .listening
            }
        }
    }

    // MARK: - Server Callbacks

    private func configureServerCallbacks() async {
        let onMessage: @Sendable (Message, String) -> Void = { [weak self] message, connectionId in
            Task { @MainActor in
                self?.handleMessage(message, from: connectionId)
            }
        }
        let onConnect: @Sendable (String) -> Void = { _ in }
        let onDisconnect: @Sendable (String) -> Void = { [weak self] endpoint in
            Task { @MainActor in
                self?.handleClientDisconnected(endpoint)
            }
        }
        await server.setCallbacks(
            onMessage: onMessage,
            onClientConnected: onConnect,
            onClientDisconnected: onDisconnect
        )
        await server.setDiagnostic { Diag.log("WS", $0) }
    }

    // MARK: - Mirror Helpers

    func currentPairingTokenString() -> String? {
        pairingService?.currentTokenData()?.base64EncodedString()
    }

    /// Hands the persistent TLS identity to the mirror service. Must run
    /// BEFORE `mirrorService.start()` — without an identity the mirror server
    /// refuses to start (main channels are unaffected).
    func provideMirrorTLSIdentity() {
        do {
            mirrorService?.tlsIdentity = try tlsIdentityManager.identity()
        } catch {
            NSLog("[ConnectionService] Mirror TLS identity unavailable: \(error)")
        }
    }

    // MARK: - Helpers

    func getConnectedClientIP() -> String? {
        primaryDevice?.clientIP
    }

    /// A connectionId has the form "host:port". For IPv6 the host itself
    /// contains colons ("fe80::1%en0:8765"), so take everything before the
    /// LAST colon instead of splitting on the first one.
    private static func hostPart(ofConnectionId id: String) -> String? {
        guard let idx = id.lastIndex(of: ":") else { return id }
        let host = String(id[..<idx])
        return host.isEmpty ? nil : host
    }

    func getLocalIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            guard addrFamily == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name == "en0" || name == "en1" else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(
                interface.ifa_addr,
                socklen_t(interface.ifa_addr.pointee.sa_len),
                &hostname, socklen_t(hostname.count),
                nil, 0, NI_NUMERICHOST
            ) == 0 {
                address = hostname.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                break
            }
        }
        return address
    }
}

#if DEBUG
// MARK: - Demo mode

extension ConnectionService {
    /// Shows the demo phone as connected, without any socket.
    func demoConnect(connectionId: String, publicKey: String, name: String) {
        upsertDevice(connectionId: connectionId, publicKey: publicKey, name: name, clientIP: "192.168.1.24")
        statusMessage = String(localized: "Connected to \(connectedDeviceName)")
        phase = .connected
    }

    /// A reply from the demo phone, routed as a real phone's would be.
    func demoDeliver(_ message: Message, from connectionId: String) {
        routeAuthenticatedMessage(message, from: connectionId)
    }
}
#endif

// MARK: - AllowedSenderStore

/// Lock-protected set of IPs allowed to upload — one per connected phone. The
/// MainActor-bound `ConnectionService` writes it; the `HttpUploadServer` actor
/// reads it from the sender-validator closure, so it must be `Sendable` and
/// thread-safe.
final class AllowedSenderStore: Sendable {
    private let _hosts = Mutex<Set<String>>([])
    var hosts: Set<String> {
        get { _hosts.withLock { $0 } }
        set { _hosts.withLock { $0 = newValue } }
    }
    func contains(_ host: String) -> Bool {
        _hosts.withLock { $0.contains(host) }
    }
}

#if DEBUG
extension ConnectionService {
    /// How the app looks with no phone (see `IslandDebugRecorder`'s `sim:offline`).
    func debugDisconnectAll() { connectedDevices = [] }
}
#endif
