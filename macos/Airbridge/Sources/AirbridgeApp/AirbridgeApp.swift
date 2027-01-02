import SwiftUI
import AppKit
import Protocol

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Finder's "Send to Phone"; made with the services in `AirbridgeApp.init`.
    @MainActor static var finderSend: FinderSendService?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // An ordinary app, which macOS itself brings to the front when the user
        // opens it, and not when it starts at login. Hiding the Dock icon gives
        // that up, so it is taken back if macOS had granted it.
        if !UserDefaults.standard.bool(forKey: "showInDock") {
            let openedByUser = NSApp.isActive
            NSApp.setActivationPolicy(.accessory)
            if openedByUser { NSApp.activate(ignoringOtherApps: true) }
        }

        // Uzgodnij autostart z realnym stanem systemu: self-signed cdhash zmienia
        // się co build, więc rejestracja login itemu gubi się przy podmianie
        // bundla. Jeśli user chce autostart, a system go nie ma — rejestruj ponownie.
        LaunchAtLogin.reconcileOnLaunch()

        // Półka pod notchem: monitory wskaźnika i panele-strażniki per ekran.
        IslandShelfTrigger.shared.refresh()
        #if DEBUG
        IslandDebugRecorder.start()
        #endif

        PermissionCenter.shared.start()

        FolderArchive.removeLeftovers()
        Self.finderSend?.register()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // System Settings reopens an app from the Dock itself. A second open from
        // here would leave its own, seconds later, to cover what the user is
        // doing by then. A menu bar app is not always reopened, though.
        if NSApp.activationPolicy() == .accessory, AppRelauncher.isQuitFromSystemSettings {
            AppRelauncher.openAgainAfterExit()
        }
        return .terminateNow
    }
}


/// Started by `Main`.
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

        UserDefaults.standard.register(defaults: ["playSound": true, "showInDock": true])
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
        AppDelegate.finderSend = FinderSendService(fileTransferService: fileTransfer) { [weak connection] in connection?.activeDevice?.deviceInfo != nil }
        TransferPopup.shared.configure(connectionService: connection, fileTransferService: fileTransfer, clipboardService: clipboard)
        #if DEBUG
        IslandDebugRecorder.simulate = { [weak fileTransfer] kind in fileTransfer?.debugSimulate(kind) }
        DebugSnapshot.islandDemo = { [weak fileTransfer] in fileTransfer?.debugSimulate("demo") }
        #endif
        // The demo's invented batteries stay out of the real widget.
        if !DemoMode.isEnabled { BatteryWidgetPublisher.shared(for: connection).start() }
        connection.registerHandlers(clipboard: clipboard, fileTransfer: fileTransfer, gallery: gallery, sms: sms, files: filesBrowser, notifications: notifications)
        let live = PhoneLiveUpdates.shared
        live.isAppEnabled = { [weak notifications] in notifications?.disabledApps.contains($0) != true }
        live.onApp = { [weak notifications] in notifications?.noticeApp($0.packageName, name: $0.appName, icon: $0.appIcon) }
        live.announce = { TransferPopup.shared.showLiveUpdate($0) }
        live.refreshNotice = { TransferPopup.shared.refreshLiveUpdate($0) }
        notifications.onAppsChanged = { live.settingsChanged() }
        connection.liveUpdates = live
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { live.screenReturned() }
        }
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

        mirror.onScreenRecordingMissing = { [weak connection, weak notifications] in
            let relaunch = PermissionCenter.shared.screenRecording == .needsRelaunch
            // The phone shows its own text for each of these reasons.
            let reason = relaunch ? "screen_recording_needs_relaunch" : "screen_recording_denied"
            Task { try? await connection?.broadcast(.mirrorError(reason: reason)) }
            // Without notifications the window itself has to say it.
            if PermissionCenter.shared.notifications == .granted {
                notifications?.postScreenRecordingMissing(relaunch: relaunch)
            } else {
                MainWindow.show(.mirror)
            }
        }

        // Appearing on the network makes macOS ask for Local Network access, so
        // a new user first gets to the page that explains it.
        let startNetwork = Self.networkStarter(connection: connection, mirror: mirror)
        _startNetwork = State(initialValue: startNetwork)
        if UserDefaults.standard.bool(forKey: "onboardingCompleted") { startNetwork() }

        // Once the app runs: the shortcut works from launch, in any window state.
        hotkey.onPress = { [weak clipboard] action in
            switch action {
            case .quickDrop: TransferPopup.shared.toggle()
            case .phonePaste: clipboard?.pullFromPhone(pasting: true)
            }
        }
        Task { @MainActor in hotkey.start() }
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
        // Set app icon from bundled icns
        if let iconURL = AppResources.bundle.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    @State private var startNetwork: @MainActor () -> Void

    /// Starts the servers and Bonjour, once however often it is called.
    private static func networkStarter(connection: ConnectionService, mirror: MirrorService) -> @MainActor () -> Void {
        var started = false
        return {
            guard !DemoMode.isEnabled, !started else { return }
            started = true
            Task { @MainActor in
                // The mirror listener needs the TLS identity before it starts;
                // ConnectionService owns the TLSIdentityManager.
                connection.provideMirrorTLSIdentity()
                try? await mirror.start()
                connection.startServer()
            }
        }
    }

    /// Tekst baterii w ikonie paska menu. Przy ładowaniu ze znanym czasem
    /// dokłada pozostały czas do pełna, np. „⚡85%, 45 min".
    private func menuBarBatteryText(_ info: DeviceInfo) -> String {
        let base = "\(info.batteryCharging ? "⚡" : "")\(info.batteryPercent.formatted(.percent))"
        if info.batteryCharging, info.chargeTimeRemainingMs > 0 {
            return "\(base), \(formatChargeTime(info.chargeTimeRemainingMs))"
        }
        return base
    }

    private static let mainWindowSize = CGSize(width: 920, height: 680)

    /// On the way from the onboarding to the main window: neither is shown.
    @State private var isGrowing = false

    /// Leads from the onboarding to the main window: the page fades out
    /// while the window grows, and the main window fades in at its final size.
    /// Growing with the main window inside would lay it out on every frame.
    private func finishOnboarding() async {
        // The pairing sheet closes first; it would slide along otherwise.
        for _ in 0..<20 where Self.mainNSWindow?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard !isGrowing, !onboardingCompleted else { return }
        isGrowing = true
        await Self.growMainWindow()
        onboardingCompleted = true
        // Built unseen first, which takes a moment, so the fade does not skip.
        try? await Task.sleep(for: .milliseconds(20))
        isGrowing = false
        // Only once the onboarding is gone: forgetting the page while it is
        // still up shows the first one again.
        UserDefaults.standard.removeObject(forKey: OnboardingView.pageKey)
    }

    private static var mainNSWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    /// Gives the main window its default size, around its current centre and
    /// within the screen.
    private static func growMainWindow() async {
        guard let window = mainNSWindow else { return }
        let old = window.frame
        var frame = CGRect(x: old.midX - mainWindowSize.width / 2, y: old.midY - mainWindowSize.height / 2,
                           width: mainWindowSize.width, height: mainWindowSize.height)
        if let visible = window.screen?.visibleFrame {
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: true)
            return
        }
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }

    var body: some Scene {
        Window("AirBridge", id: "main") {
            Group {
                if onboardingCompleted {
                    MainWindow(
                        connectionService: connectionService,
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(isGrowing ? 0 : 1)
                    .animation(.easeOut(duration: 0.2), value: isGrowing)
                } else {
                    OnboardingView(
                        pairingService: pairingService,
                        connectionService: connectionService,
                        startNetwork: startNetwork,
                        onComplete: {
                            startNetwork()
                            Task { await finishOnboarding() }
                        }
                    )
                    .opacity(isGrowing ? 0 : 1)
                    .animation(.easeOut(duration: 0.25), value: isGrowing)
                    .allowsHitTesting(!isGrowing)
                    .frame(maxWidth: isGrowing ? .infinity : nil, maxHeight: isGrowing ? .infinity : nil)
                }
            }
        }
        // Sidebar plus the width of a grouped form: the Home and Settings pages
        // fill it without empty bands on both sides, as in System Settings.
        .defaultSize(Self.mainWindowSize)
        // The content sets the limits: the onboarding has one fixed size, so
        // nothing on it is ever cut off, and the main window resizes freely.
        .windowResizability(.contentSize)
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
                Divider()
                // Copied text goes over by itself; this is for what was copied
                // while the phone was away.
                Button(L10n.sendClipboard) { clipboardService.sendCurrentClipboard() }
                    .disabled(!connectionService.isConnected)
                // Copies only: with a menu open there is no other app to paste into.
                Button(L10n.fetchClipboard) { clipboardService.pullFromPhone(pasting: false) }
                    .disabled(!connectionService.isConnected)
            }

            // View ▸ Refresh, ⌘R, for the tab on screen.
            CommandGroup(before: .sidebar) {
                RefreshMenuButton(galleryService: galleryService, filesBrowserService: filesBrowserService,
                                  smsService: smsService)
                Divider()
            }

            // View ▸ Show/Hide Sidebar, with the system's own shortcut.
            SidebarCommands()

            // Replace Apple menu → About with our custom SwiftUI About window
            // (a Window scene registered below with id "about"). Openable via
            // the openWindow environment action, which must be captured inside
            // a SwiftUI View — hence the AboutMenuButton wrapper.
            CommandGroup(replacing: .appInfo) {
                AboutMenuButton()
            }

            // AirBridge ▸ Settings…, ⌘,. The settings are a tab of the main
            // window, so there is no Settings scene to add the item by itself.
            CommandGroup(replacing: .appSettings) {
                SettingsMenuButton()
            }

            // Replace the default Help menu (which shows "Help isn't available
            // for AirBridge") with a single link to the GitHub repo — actual
            // documentation lives there.
            CommandGroup(replacing: .help) {
                Button("AirBridge Help") {
                    if let url = URL(string: "https://github.com/negativepl/airbridge") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Report an Issue") {
                    if let url = URL(string: "https://github.com/negativepl/airbridge/issues") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }

        // About window: the icon, name, version and license. Fixed size, non-resizable,
        // opened from Apple menu or MenuBarExtra.
        Window("AirBridge", id: "about") {
            AboutWindowView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        // Mirror window — shows the live screen stream from the paired phone.
        // Opened programmatically when a mirror session starts.
        Window(String(localized: "AirBridge Screen Sharing"), id: "mirror") {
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
        Button("About AirBridge") {
            openWindow(id: "about")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

private struct SettingsMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false

    var body: some View {
        Button("Settings…") {
            MainWindow.request(.settings)
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",", modifiers: .command)
        .disabled(!onboardingCompleted)
    }
}
