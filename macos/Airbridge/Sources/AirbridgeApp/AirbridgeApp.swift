import SwiftUI
import AppKit
import Protocol

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let showInDock = UserDefaults.standard.bool(forKey: "showInDock")
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)

        // Uzgodnij autostart z realnym stanem systemu: self-signed cdhash zmienia
        // się co build, więc rejestracja login itemu gubi się przy podmianie
        // bundla. Jeśli user chce autostart, a system go nie ma — rejestruj ponownie.
        LaunchAtLogin.reconcileOnLaunch()

        // Półka pod notchem: monitory wskaźnika i panele-strażniki per ekran.
        IslandShelfTrigger.shared.refresh()
        #if DEBUG
        IslandDebugRecorder.start()
        #endif
    }
}


@main
struct AirbridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var connectionService: ConnectionService
    @State private var clipboardService: ClipboardService
    @State private var fileTransferService: FileTransferService
    @State private var pairingService: PairingService
    @State private var galleryService: GalleryService
    @State private var smsService: SmsService
    @State private var filesBrowserService: FilesBrowserService
    @State private var notificationService: NotificationService
    @State private var hotkeyService: GlobalHotkeyService
    @State private var mirrorService: MirrorService
    @State private var updateService: UpdateService
    @State private var bluetoothAudioService: BluetoothAudioService

    init() {
        // Jeśli AirBridge już działa (np. LaunchServices odpalił drugą kopię po
        // kliknięciu powiadomienia), aktywuj istniejącą instancję i zakończ tę —
        // ZANIM wystartują serwery, inaczej drugi proces zbinduje port 8765 i
        // poleci `NWError 48 Address already in use`.
        InstanceGuard.terminateIfAlreadyRunning()

        UserDefaults.standard.register(defaults: ["playSound": true])
        #if DEBUG
        // The demo copy has its own, empty defaults: skip the onboarding.
        if DemoMode.isEnabled { UserDefaults.standard.register(defaults: ["onboardingCompleted": true]) }
        #endif

        let connection = ConnectionService()
        let clipboard = ClipboardService()
        let fileTransfer = FileTransferService()
        let pairing = PairingService()
        let gallery = GalleryService()
        let sms = SmsService()
        let filesBrowser = FilesBrowserService()
        let notifications = NotificationService()
        let hotkey = GlobalHotkeyService()

        let mirror = MirrorService(mirrorTokenValidator: { [weak pairing] token in pairing?.isValidMirrorToken(token) ?? false })
        let update = UpdateService()

        clipboard.configure(connectionService: connection)
        fileTransfer.configure(connectionService: connection)
        pairing.configure(connectionService: connection)
        gallery.configure(connectionService: connection)
        sms.configure(connectionService: connection)
        notifications.configure(connectionService: connection)
        filesBrowser.configure(connectionService: connection, fileTransferService: fileTransfer)
        hotkey.configure(connectionService: connection, fileTransferService: fileTransfer)
        TransferPopup.shared.configure(connectionService: connection, fileTransferService: fileTransfer, clipboardService: clipboard)
        #if DEBUG
        IslandDebugRecorder.simulate = { [weak fileTransfer] kind in fileTransfer?.debugSimulate(kind) }
        DebugSnapshot.islandDemo = { [weak fileTransfer] in fileTransfer?.debugSimulate("demo") }
        #endif
        connection.registerHandlers(clipboard: clipboard, fileTransfer: fileTransfer, gallery: gallery, sms: sms, files: filesBrowser, notifications: notifications)
        connection.mirrorService = mirror
        connection.pairingService = pairing
        connection.fileTransferService = fileTransfer

        let bluetoothAudio = BluetoothAudioService()
        connection.bluetoothAudio = bluetoothAudio
        let handoffNotifier = HandoffNotifier()
        connection.handoffNotifier = handoffNotifier
        notifications.configureHandoff(handoffNotifier)
        bluetoothAudio.onStateChanged = { [weak connection] connected, address, name in
            guard let connection, bluetoothAudio.enabled else { return }
            Diag.log("Headphone", "mac state changed: connected=\(connected) (\(name))")
            Task { try? await connection.server.broadcast(
                .headphoneState(connected: connected, address: address, name: name, audioActive: bluetoothAudio.systemAudioActive)) }
        }
        bluetoothAudio.onAudioActivityChanged = { [weak connection] active in
            guard let connection, bluetoothAudio.enabled, let address = bluetoothAudio.selectedAddress else { return }
            Diag.log("Headphone", "mac audio activity changed: \(active)")
            Task { try? await connection.server.broadcast(
                .headphoneState(connected: bluetoothAudio.selectedConnected, address: address, name: bluetoothAudio.selectedName ?? address, audioActive: active)) }
            if active {
                connection.autoSwitchIfAppropriate()
            }
        }
        bluetoothAudio.startMonitoring()

        _connectionService = State(initialValue: connection)
        _clipboardService = State(initialValue: clipboard)
        _fileTransferService = State(initialValue: fileTransfer)
        _pairingService = State(initialValue: pairing)
        _galleryService = State(initialValue: gallery)
        _smsService = State(initialValue: sms)
        _filesBrowserService = State(initialValue: filesBrowser)
        _notificationService = State(initialValue: notifications)
        _hotkeyService = State(initialValue: hotkey)
        _mirrorService = State(initialValue: mirror)
        _updateService = State(initialValue: update)
        _bluetoothAudioService = State(initialValue: bluetoothAudio)

        if !DemoMode.isEnabled {
            Task { @MainActor in
                // The mirror listener needs the TLS identity before it starts;
                // ConnectionService owns the TLSIdentityManager.
                connection.provideMirrorTLSIdentity()
                try? await mirror.start()
                connection.startServer()
            }
        }
        clipboard.startMonitoring()
        #if DEBUG
        Task { @MainActor in
            DebugSnapshot.menuContent = {
                AnyView(MenuBarView(connectionService: connection, clipboardService: clipboard, updateService: update,
                                    bluetoothAudio: bluetoothAudio, fileTransferService: fileTransfer))
            }
            DebugSnapshot.start()
            if DemoMode.isEnabled {
                DemoPhone.shared.start(connection: connection, pairing: pairing)
            }
        }
        #endif
        // hotkey.start() is called from body .onAppear to avoid blocking init

        // Set app icon from bundled icns
        if let iconURL = AppResources.bundle.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    @AppStorage("onboardingCompleted") private var onboardingCompleted = false

    /// Tekst baterii w ikonie paska menu. Przy ładowaniu ze znanym czasem
    /// dokłada pozostały czas do pełna, np. „⚡85%, 45 min".
    private func menuBarBatteryText(_ info: DeviceInfo) -> String {
        let base = "\(info.batteryCharging ? "⚡" : "")\(info.batteryPercent)%"
        if info.batteryCharging, info.chargeTimeRemainingMs > 0 {
            return "\(base), \(formatChargeTime(info.chargeTimeRemainingMs, isPL: L10n.isPL))"
        }
        return base
    }

    var body: some Scene {
        Window("AirBridge", id: "main") {
            Group {
                if onboardingCompleted {
                    MainWindow(
                        connectionService: connectionService,
                        clipboardService: clipboardService,
                        fileTransferService: fileTransferService,
                        pairingService: pairingService,
                        galleryService: galleryService,
                        smsService: smsService,
                        filesBrowserService: filesBrowserService,
                        notificationService: notificationService,
                        hotkeyService: hotkeyService,
                        mirrorService: mirrorService,
                        updateService: updateService,
                        bluetoothAudioService: bluetoothAudioService
                    )
                    .onAppear { hotkeyService.start() }
                } else {
                    OnboardingView(
                        pairingService: pairingService,
                        connectionService: connectionService,
                        hotkeyService: hotkeyService,
                        notificationService: notificationService,
                        onComplete: { onboardingCompleted = true }
                    )
                    .frame(minWidth: 900, minHeight: 700)
                }
            }
        }
        // Sidebar plus the width of a grouped form: the Home and Settings pages
        // fill it without empty bands on both sides, as in System Settings.
        .defaultSize(width: 920, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            // Remove "New Window" and related document commands we don't use.
            CommandGroup(replacing: .newItem) { }

            // File ▸ scan or photo with the phone, next to import/export like
            // the system's own "Import from iPhone" commands.
            CommandGroup(after: .importExport) {
                // Greyed out while the phone cannot reach the user with the
                // request (no overlay access and notifications off).
                Button(L10n.captureScan) { fileTransferService.requestCapture(.scan) }
                    .disabled(!connectionService.isConnected || !connectionService.phoneCanCapture)
                Button(L10n.capturePhoto) { fileTransferService.requestCapture(.photo) }
                    .disabled(!connectionService.isConnected || !connectionService.phoneCanCapture)
            }

            // Replace Apple menu → About with our custom SwiftUI About window
            // (a Window scene registered below with id "about"). Openable via
            // the openWindow environment action, which must be captured inside
            // a SwiftUI View — hence the AboutMenuButton wrapper.
            CommandGroup(replacing: .appInfo) {
                AboutMenuButton()
            }

            // Replace the default Help menu (which shows "Help isn't available
            // for AirBridge") with a single link to the GitHub repo — actual
            // documentation lives there.
            CommandGroup(replacing: .help) {
                Button(L10n.isPL ? "Pomoc AirBridge" : "AirBridge Help") {
                    if let url = URL(string: "https://github.com/negativepl/airbridge") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button(L10n.isPL ? "Zgłoś problem" : "Report an Issue") {
                    if let url = URL(string: "https://github.com/negativepl/airbridge/issues") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }

        // Custom About window — minimalist SwiftUI replacement for the stock
        // Aqua-style `orderFrontStandardAboutPanel`. Fixed size, non-resizable,
        // opened from Apple menu or MenuBarExtra.
        Window("AirBridge", id: "about") {
            AboutWindowView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        // Mirror window — shows the live screen stream from the paired phone.
        // Opened programmatically when a mirror session starts.
        Window(L10n.isPL ? "Udostępnianie ekranu AirBridge" : "AirBridge Screen Sharing", id: "mirror") {
            MirrorWindow(mirrorService: mirrorService)
        }
        .defaultSize(width: 540, height: 900)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarView(connectionService: connectionService, clipboardService: clipboardService, updateService: updateService, bluetoothAudio: bluetoothAudioService, fileTransferService: fileTransferService)
        } label: {
            if connectionService.isConnected, let info = connectionService.deviceInfo {
                Label {
                    Text(menuBarBatteryText(info))
                } icon: {
                    Image(systemName: "macbook.and.iphone")
                }
            } else {
                Image(systemName: "macbook.and.iphone")
                    .opacity(connectionService.isConnected ? 1 : 0.5)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Small wrapper to expose `@Environment(\.openWindow)` inside a
/// `CommandGroup`, which otherwise has no SwiftUI environment.
private struct AboutMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(L10n.isPL ? "O aplikacji AirBridge" : "About AirBridge") {
            openWindow(id: "about")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
