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
    private let sidebar = SidebarColumn.shared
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
            Tab(value: NavigationItem.home) {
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
            } label: {
                Label(NavigationItem.home.title, systemImage: NavigationItem.home.iconName)
            }

            Tab(value: NavigationItem.gallery) {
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
                        .labelStyle(.automatic)
                }
            } label: {
                Label(NavigationItem.gallery.title, systemImage: NavigationItem.gallery.iconName)
            }

            Tab(value: NavigationItem.files) {
                ScreenContainer(scroll: false) {
                    FilesBrowserView(filesBrowserService: filesBrowserService, connectionService: connectionService)
                }
            } label: {
                Label(NavigationItem.files.title, systemImage: NavigationItem.files.iconName)
            }

            Tab(value: NavigationItem.messages) {
                ScreenContainer(scroll: false) {
                    MessagesView(smsService: smsService, connectionService: connectionService)
                }
            } label: {
                Label(NavigationItem.messages.title, systemImage: NavigationItem.messages.iconName)
            }

            Tab(value: NavigationItem.mirror) {
                ScreenContainer(scroll: false) {
                    MirrorTabView(mirrorService: mirrorService, connectionService: connectionService)
                }
            } label: {
                Label(NavigationItem.mirror.title, systemImage: NavigationItem.mirror.iconName)
            }

            Tab(value: NavigationItem.settings) {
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
            } label: {
                Label(NavigationItem.settings.title, systemImage: NavigationItem.settings.iconName)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .labelStyle(SidebarLabelStyle())
        // Its place is taken by SidebarToggle. Only from inside the sidebar
        // does the system give the button up.
        .tabViewSidebarFooter { Color.clear.frame(height: 0).toolbar(removing: .sidebarToggle) }
        .overlay(alignment: .bottomLeading) { SidebarToggle(column: sidebar) }
        .background(WindowAccessor { window in
            guard window.identifier?.rawValue.hasPrefix("main") == true else { return }
            sidebar.adopt(window)
        })
        // The window keeps room for the full sidebar even while it is a strip
        // of icons, so expanding it never has to grow a squeezed window in one
        // jump. SwiftUI sets the minimum on its own, so it is raised again as a
        // resize begins.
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
            if note.object as? String == "sidebar" { sidebar.toggle() }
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
            // Pages without actions of their own keep the window's toolbar too:
            // without any item it goes, and the title and the window's buttons
            // jumped up on Home and Settings.
            ToolbarSpacer(.flexible)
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
                        Label(L10n.isPL ? "Zakończ" : "Stop", systemImage: "stop.fill")
                    }
                    .help(L10n.isPL ? "Zakończ udostępnianie" : "Stop sharing")
                }
            }
        }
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
