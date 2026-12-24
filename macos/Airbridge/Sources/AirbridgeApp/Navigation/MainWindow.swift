import SwiftUI
import Mirror

struct MainWindow: View {
    @State private var selectedTab: NavigationItem = .home

    /// The tab to show once the window is open; see `show(_:)`.
    private static var requestedTab: NavigationItem?

    /// Opens the main window on a tab from code that has no `openWindow`.
    /// Opening a running app is the same as clicking it in the Dock.
    static func show(_ tab: NavigationItem) {
        requestedTab = tab
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        NotificationCenter.default.post(name: .airbridgeSelectTab, object: tab.rawValue)
    }
    @State private var galleryInspector = GalleryInspector()
    @State private var galleryViewer = GalleryViewer()
    @Environment(\.openWindow) private var openWindow

    let connectionService: ConnectionService
    let fileTransferService: FileTransferService
    let pairingService: PairingService
    let galleryService: GalleryService
    let smsService: SmsService
    let filesBrowserService: FilesBrowserService
    let notificationService: NotificationService
    let hotkeyService: GlobalHotkeyService
    let mirrorService: MirrorService
    let updateService: UpdateService
    let bluetoothAudioService: BluetoothAudioService

    var body: some View {
        // A tab switch is instant, so the gallery's Info column goes and comes
        // with its tab instead of sliding over the next one.
        TabView(selection: Binding(get: { selectedTab }, set: { select($0) })) {
            Tab(NavigationItem.home.title, systemImage: "house.fill", value: .home) {
                ScreenContainer(scroll: false) {
                    HomeView(
                        connectionService: connectionService,
                        fileTransferService: fileTransferService,
                        pairingService: pairingService,
                        bluetoothAudio: bluetoothAudioService,
                        galleryService: galleryService,
                        openGallery: { photo in
                            if let photo { galleryViewer.show(photo) } else { galleryViewer.close() }
                            select(.gallery)
                        }
                    )
                }
            }

            Tab(NavigationItem.gallery.title, systemImage: "photo.on.rectangle", value: .gallery) {
                // In a NavigationStack, as Apple's sidebarAdaptable samples: the
                // Info column belongs to the tab (it comes and goes with it),
                // and here it also slides in, which it did not when attached
                // straight to the tab's content (see GalleryInspector).
                NavigationStack {
                    ScreenContainer(scroll: false) {
                        GalleryView(galleryService: galleryService, connectionService: connectionService,
                                    viewer: galleryViewer, inspector: galleryInspector)
                    }
                }
                .inspector(isPresented: $galleryInspector.shown) {
                    PhotoInfo(photo: galleryInspector.photo)
                        .inspectorColumnWidth(min: 240, ideal: 280, max: 360)
                }
            }

            Tab(NavigationItem.files.title, systemImage: "folder.fill", value: .files) {
                ScreenContainer(scroll: false) {
                    FilesBrowserView(filesBrowserService: filesBrowserService, connectionService: connectionService)
                }
            }

            Tab(NavigationItem.messages.title, systemImage: "message.fill", value: .messages) {
                ScreenContainer(scroll: false) {
                    MessagesView(smsService: smsService, connectionService: connectionService)
                }
            }

            Tab(NavigationItem.mirror.title, systemImage: "iphone.gen3.radiowaves.left.and.right", value: .mirror) {
                ScreenContainer(scroll: false) {
                    MirrorTabView(mirrorService: mirrorService, connectionService: connectionService)
                }
            }

            Tab(NavigationItem.settings.title, systemImage: "gearshape.fill", value: .settings) {
                ScreenContainer(scroll: false) {
                    SettingsView(
                        connectionService: connectionService,
                        pairingService: pairingService,
                        hotkeyService: hotkeyService,
                        notificationService: notificationService,
                        updateService: updateService,
                        bluetoothAudio: bluetoothAudioService
                    )
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // The sidebar never gets narrower than its longest tab title, so a
        // label such as "Udostępnianie ekranu" is never cut to "Udostępn…".
        .background(WindowAccessor { window in
            guard window.identifier?.rawValue.hasPrefix("main") == true else { return }
            Self.fitSidebar(in: window)
        })
        // The window keeps room for the sidebar even while it is hidden, so
        // showing it never has to grow a squeezed window in one jump. SwiftUI
        // sets the window's minimum to the detail minimum alone whenever the
        // sidebar hides, so it is raised again as a resize begins.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willStartLiveResizeNotification)) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix("main") == true else { return }
            let minWidth = ScreenMetrics.minDetailWidth + ScreenMetrics.sidebarWidth
            if window.contentMinSize.width < minWidth { window.contentMinSize.width = minWidth }
        }
        // Also while the gallery is not on screen: photo ids are per phone.
        .onChange(of: connectionService.activeDeviceId) { galleryViewer.close() }
        .onAppear {
            if let tab = Self.requestedTab { select(tab) }
            Self.requestedTab = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeShowSettings)) { _ in
            select(.settings)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
            if let action = note.object as? String, action.hasPrefix("tab-"),
               let tab = NavigationItem(rawValue: String(action.dropFirst(4))) { select(tab) }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeSelectTab)) { note in
            if let raw = note.object as? String, let tab = NavigationItem(rawValue: raw) {
                Self.requestedTab = nil
                select(tab)
            }
        }
        .navigationTitle(selectedTab.title)
        // Toolbar holds per-tab ACTIONS only (HIG: toolbars are for verbs, not
        // status). Connection state lives on the Home card + menu bar extra.
        // `.navigationTitle` already installs the window toolbar area, so the
        // Liquid Glass scroll edge effect works on every tab without a filler
        // item here.
        .toolbar {
            // Active-device switcher — drives which phone Gallery/Files/SMS/send
            // target. Trailing edge (right), shown only when more than one phone
            // is connected; with one, everything just targets it.
            if connectionService.connectedDevices.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(connectionService.connectedDevices) { device in
                            Button {
                                connectionService.setActiveDevice(device.connectionId)
                            } label: {
                                if device.connectionId == connectionService.activeDeviceId {
                                    Label(deviceLabel(device), systemImage: "checkmark")
                                } else {
                                    Text(deviceLabel(device))
                                }
                            }
                        }
                    } label: {
                        // Custom label so the value and chevron get real internal
                        // padding instead of hugging the pill edges.
                        HStack(spacing: 6) {
                            Image(systemName: "iphone").foregroundStyle(.secondary)
                            Text(activeDeviceLabel).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }
                    .menuIndicator(.hidden)
                    .help(L10n.isPL ? "Aktywne urządzenie dla galerii, plików, SMS i wysyłki" : "Active device for gallery, files, SMS and sending")
                }
                ToolbarSpacer(.fixed)
            }
            if selectedTab == .mirror && mirrorService.isStreaming {
                // Native toolbar items — macOS sizes, styles and glass-groups
                // them itself (like Notes). No custom glass/frames.
                ToolbarItem(placement: .primaryAction) {
                    Text("\(Int(mirrorService.decodedFramesPerSecond)) FPS · \(String(format: "%.1f", mirrorService.incomingBitrateMbps)) Mbps")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        openWindow(id: "mirror")
                    } label: {
                        Label(L10n.isPL ? "Wydziel okno" : "Pop out", systemImage: "macwindow.on.rectangle")
                    }
                    .help(L10n.isPL ? "Otwórz w osobnym oknie" : "Open in a separate window")
                }
                ToolbarSpacer(.fixed)
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        Task { try? await connectionService.broadcast(.mirrorStop) }
                    } label: {
                        Label(L10n.isPL ? "Zatrzymaj" : "Stop", systemImage: "stop.fill")
                    }
                    .help(L10n.isPL ? "Zatrzymaj udostępnianie" : "Stop sharing")
                }
            }
        }
    }

    /// Raises the sidebar column's minimum width to fit the widest tab title
    /// (icon, gaps and insets included). `TabView(.sidebarAdaptable)` exposes no
    /// width modifier, so this sets it on the split view item AppKit uses.
    private static func fitSidebar(in window: NSWindow) {
        guard let contentView = window.contentView,
              let splitView = firstSplitView(in: contentView),
              let controller = splitView.delegate as? NSSplitViewController,
              let sidebar = controller.splitViewItems.first,
              sidebar.behavior == .sidebar else { return }
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widestTitle = NavigationItem.topItems
            .map { ($0.title as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // Row insets, icon column and the gap after it, measured on macOS 27.
        let needed = (widestTitle + 76).rounded(.up)
        if sidebar.minimumThickness < needed { sidebar.minimumThickness = needed }
        // A width restored from an earlier launch can already be narrower; the
        // new minimum only limits dragging, so widen an open sidebar once here.
        if !sidebar.isCollapsed, let sidebarView = splitView.arrangedSubviews.first,
           sidebarView.frame.width < needed {
            splitView.setPosition(needed, ofDividerAt: 0)
        }
    }

    private static func firstSplitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for sub in view.subviews {
            if let found = firstSplitView(in: sub) { return found }
        }
        return nil
    }

    private func select(_ tab: NavigationItem) {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { selectedTab = tab }
    }

    /// Marketing name ("Galaxy Z Fold7") with a fallback to the pairing name.
    private func deviceLabel(_ device: ConnectedDevice) -> String {
        if let n = device.deviceInfo?.name, !n.isEmpty { return n }
        return device.name
    }

    private var activeDeviceLabel: String {
        connectionService.activeDevice.map { deviceLabel($0) }
            ?? (L10n.isPL ? "Urządzenie" : "Device")
    }
}
