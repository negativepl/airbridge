import SwiftUI
import AirbridgeSecurity
import Protocol

struct SettingsView: View {
    @AppStorage(DiagnosticsUnlock.key) private var diagnosticsUnlocked = false
    let connectionService: ConnectionService
    let pairingService: PairingService
    let hotkeyService: GlobalHotkeyService
    let notificationService: NotificationService
    let updateService: UpdateService
    let bluetoothAudio: BluetoothAudioService

    @State private var viewModel: SettingsViewModel
    @State private var pairedAudio: [BluetoothAudioService.PairedAudioDevice] = []
    @AppStorage("launchAtLogin") private var launchAtLogin = false
    @AppStorage("playSound") private var playSound = true
    @AppStorage("clipboardReceipt") private var clipboardReceipt = true
    @AppStorage(IslandShelfSettings.enabledKey) private var shelfEnabled = true
    @AppStorage(ClipboardHistory.enabledKey) private var clipboardHistoryEnabled = true
    @AppStorage(IslandBasket.enabledKey) private var basketEnabled = true
    @AppStorage(BrowserPicker.preferenceKey) private var linkBrowser = BrowserPicker.inUse
    @AppStorage("showInDock") private var showInDock = false
    @AppStorage(ConnectionService.showIncomingCallsKey) private var showIncomingCalls = true
    @AppStorage("downloadFolder") private var downloadFolder = FileTransferService.defaultDownloadFolder
    @State private var showPairing = false
    @State private var showNotificationApps = false
    /// The shortcut being recorded, one at a time.
    @State private var recordedShortcut: GlobalHotkeyService.Action?
    @State private var shortcutMonitor: Any?
    @State private var refusedShortcut: GlobalHotkeyService.Action?
    /// The shortcuts live in the defaults: this redraws their rows.
    @State private var shortcutRevision = 0
    @State private var host = HostWindow()
    @State private var launchAtLoginError: String?

    init(connectionService: ConnectionService, pairingService: PairingService, hotkeyService: GlobalHotkeyService, notificationService: NotificationService, updateService: UpdateService, bluetoothAudio: BluetoothAudioService) {
        self.connectionService = connectionService
        self.pairingService = pairingService
        self.hotkeyService = hotkeyService
        self.notificationService = notificationService
        self.updateService = updateService
        self.bluetoothAudio = bluetoothAudio
        self._viewModel = State(initialValue: SettingsViewModel(
            connectionService: connectionService,
            pairingService: pairingService
        ))
    }

    var body: some View {
        let vm = viewModel
        // System Settings' layout: a grouped form, a section per topic with
        // its explanation in the footer, standard controls.
        Form {
            pairedDevicesSection(vm)
            generalSection
            permissionsSection
            PhoneAccessoriesSection(connectionService: connectionService)
            headphoneSection
            notificationsSection
            clipboardSection
            quickDropSection
            IslandSettingsSection()
            fileTransferSection
            if diagnosticsUnlocked {
                diagnosticsSection
            }
            AboutSection(updateService: updateService, phoneAppVersion: connectionService.deviceInfo?.appVersion)
        }
        .formStyle(.grouped)
        .onAppear {
            pairingService.refreshPairedDevices()
        }
        .onDisappear {
            // Leaving the view mid-recording must always remove the local
            // NSEvent monitor, or it would keep intercepting key events.
            endRecordingShortcut()
        }
        .onChange(of: connectionService.pairingRevision) { _, _ in
            pairingService.refreshPairedDevices()
        }
        .onChange(of: connectionService.isConnected) { _, _ in
            pairingService.refreshPairedDevices()
        }
        .background(WindowAccessor { [host] window in host.window = window })
        .task { await PermissionCenter.shared.watch(in: host) }
        // The shortcut is off while a new one is recorded, so a recording left
        // behind in the background ends.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            endRecordingShortcut()
        }
        .sheet(isPresented: $showPairing) {
            PairingView(pairingService: pairingService, connectionService: connectionService, isPresented: $showPairing)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
            if note.object as? String == "settings-apps" { showNotificationApps = true }
        }
        #endif
        .sheet(isPresented: $showNotificationApps) {
            NotificationAppsSheet(notificationService: notificationService)
        }
    }

    private var permissionsSection: some View {
        Section {
            PermissionRows()
        } header: {
            sectionHeader(L10n.isPL ? "Uprawnienia" : "Permissions",
                          L10n.isPL ? "Wszystkie są opcjonalne. Możesz je zmienić w dowolnym momencie w Ustawieniach systemowych."
                                    : "All of them are optional. You can change them at any time in System Settings.")
        }
    }

    private func pairedDevicesSection(_ vm: SettingsViewModel) -> some View {
        Section {
            if vm.pairedDevices.isEmpty {
                Text(L10n.noDevicePaired).foregroundStyle(.secondary)
            } else {
                ForEach(vm.pairedDevices, id: \.publicKeyBase64) { device in
                    // An explicit row, not LabeledContent: its label aligns the
                    // button to the first text line, so a picture taller than
                    // the text pushed "Remove…" up off the row's center.
                    HStack(spacing: 10) {
                        // The wallpaper is known only while the phone is connected.
                        DeviceAvatar(
                            wallpaper: connectionService.connectedDevices
                                .first { $0.publicKey == device.publicKeyBase64 }?.wallpaper,
                            size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.deviceName)
                            Text(L10n.isPL ? "Sparowano \(device.pairedAt.formatted(date: .long, time: .omitted))"
                                           : "Paired \(device.pairedAt.formatted(date: .long, time: .omitted))")
                                // System subheadline, as Form gives the
                                // second line of every other row here.
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button(L10n.isPL ? "Usuń…" : "Remove…", role: .destructive) {
                            vm.unpairDevice(publicKey: device.publicKeyBase64)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            Text(L10n.isPL ? "Sparowane urządzenia" : "Paired Devices")
        } footer: {
            HStack {
                Spacer()
                Button(L10n.isPL ? "Dodaj urządzenie…" : "Add Device…") { showPairing = true }
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            Toggle(L10n.isPL ? "Pokazuj powiadomienia z telefonu" : "Show notifications from the phone", isOn: Binding(
                get: { notificationService.enabled },
                set: { on in
                    notificationService.setEnabled(on)
                    // Turning it on is the moment to ask; a refusal is shown,
                    // with the way back, under Permissions.
                    if on, PermissionCenter.shared.notifications == .notAsked {
                        PermissionCenter.shared.requestNotifications()
                    }
                }
            ))
            Toggle(isOn: $showIncomingCalls) {
                Text(L10n.isPL ? "Pokazuj połączenia przychodzące" : "Show incoming calls")
                Text(L10n.isPL ? "Wyspa z rozmówcą oraz przyciskami Odbierz i Odrzuć, gdy telefon dzwoni."
                               : "An island with the caller and Answer and Decline buttons while the phone rings.")
            }
            if !notificationService.knownApps.isEmpty {
                // The apps live in their own sheet. As rows of this form, which
                // is not lazy, some eighty switches were laid out again on
                // every step of a scroll, and the whole page scrolled slowly.
                LabeledContent {
                    Button(L10n.isPL ? "Wybierz…" : "Choose…") { showNotificationApps = true }
                        .disabled(!notificationService.enabled)
                } label: {
                    Text(L10n.isPL ? "Aplikacje" : "Apps").dimmed(!notificationService.enabled)
                    NotificationAppsSummary(notificationService: notificationService)
                        .dimmed(!notificationService.enabled)
                }
            }
        } header: {
            sectionHeader(L10n.isPL ? "Powiadomienia" : "Notifications",
                          notificationService.knownApps.isEmpty
                              ? (L10n.isPL ? "Aplikacje pojawią się tutaj, gdy telefon przyśle od nich powiadomienia."
                                     : "Apps appear here once the phone sends their notifications.")
                              : (L10n.isPL ? "Powiadomienia pojawiają się na bieżąco, gdy telefon je otrzymuje."
                                     : "Notifications appear live, as the phone receives them."))
        }
    }

    /// An app icon at menu size; NSWorkspace hands it out at 32 pt.
    private static func menuIcon(for appURL: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private var generalSection: some View {
        Section {
            Toggle(L10n.launchAtLogin, isOn: Binding(
                get: { launchAtLogin },
                set: { newValue in
                    do {
                        try LaunchAtLogin.setEnabled(newValue)
                        launchAtLogin = newValue
                        launchAtLoginError = nil
                    } catch {
                        // Nie udawaj, że działa: zostaw przełącznik w starym stanie
                        // (get zwróci niezmienione `launchAtLogin`) i pokaż powód.
                        launchAtLoginError = error.localizedDescription
                    }
                }
            ))
            Toggle(L10n.isPL ? "Dźwięk po odebraniu" : "Sound on receive", isOn: $playSound)
            Picker(L10n.linkBrowserSetting, selection: $linkBrowser) {
                Text(L10n.linkBrowserInUse).tag(BrowserPicker.inUse)
                Text(L10n.linkBrowserSystemDefault).tag(BrowserPicker.systemDefault)
                Divider()
                ForEach(BrowserPicker.installedBrowsers()) { browser in
                    Label {
                        Text(browser.name)
                    } icon: {
                        Image(nsImage: Self.menuIcon(for: browser.url))
                    }
                    .tag(browser.id)
                }
            }
            Toggle(L10n.isPL ? "Pokaż w Docku" : "Show in Dock", isOn: Binding(
                get: { showInDock },
                set: { newValue in
                    showInDock = newValue
                    NSApp.setActivationPolicy(newValue ? .regular : .accessory)
                }
            ))
        } header: {
            Text(L10n.general)
        } footer: {
            if let launchAtLoginError {
                Text(L10n.isPL ? "Nie udało się ustawić autostartu: \(launchAtLoginError)"
                               : "Couldn't set launch at login: \(launchAtLoginError)")
                    .foregroundStyle(.red)
            }
        }
    }

    private var headphoneSection: some View {
        Section {
            Toggle(L10n.isPL ? "Przełączanie słuchawek" : "Headphone handoff", isOn: Binding(
                get: { bluetoothAudio.enabled },
                set: { bluetoothAudio.enabled = $0 }
            ))
            if bluetoothAudio.enabled {
                Picker(L10n.isPL ? "Słuchawki" : "Headphones", selection: Binding(
                    get: { bluetoothAudio.selectedAddress ?? "" },
                    set: { address in
                        bluetoothAudio.selectedAddress = address.isEmpty ? nil : address
                        bluetoothAudio.selectedName =
                            pairedAudio.first(where: { $0.address == address })?.name
                    }
                )) {
                    Text(L10n.isPL ? "Nie wybrano" : "Not Selected").tag("")
                    ForEach(pairedAudio) { device in
                        Text(device.name).tag(device.address)
                    }
                }
                Toggle(L10n.isPL ? "Proponuj przełączanie" : "Suggest switching", isOn: Binding(
                    get: { bluetoothAudio.autoSwitchEnabled },
                    set: { bluetoothAudio.autoSwitchEnabled = $0 }
                ))
            }
        } header: {
            sectionHeader(L10n.isPL ? "Słuchawki" : "Headphones",
                          bluetoothAudio.enabled
                              ? (L10n.isPL ? "Słuchawki muszą być sparowane z tym Makiem i z telefonem. Proponowanie przełączania pyta przed przeniesieniem słuchawek na urządzenie, które zaczyna odtwarzać."
                                     : "The headphones must be paired with this Mac and the phone. Suggest switching asks before moving them to the device that starts playing.")
                              : (L10n.isPL ? "Przenosi słuchawki Bluetooth między telefonem a tym Makiem."
                                     : "Moves Bluetooth headphones between the phone and this Mac."))
        }
        // Reading the headphones makes macOS ask for Bluetooth, so only once the
        // user has turned the feature on.
        .task(id: bluetoothAudio.enabled) {
            if bluetoothAudio.enabled { pairedAudio = await BluetoothAudioService.pairedAudioDevices() }
        }
    }

    private var clipboardSection: some View {
        Section {
            shortcutRow(L10n.phonePasteShortcut,
                        caption: PermissionCenter.shared.allowsControl ? nil : L10n.phonePasteCopiesOnly,
                        for: .phonePaste)
            Toggle(L10n.clipboardReceiptSetting, isOn: $clipboardReceipt)
        } header: {
            sectionHeader(L10n.clipboardSection, L10n.clipboardSectionFooter)
        }
    }

    /// A shortcut with its buttons, and under it why a new one was refused.
    @ViewBuilder
    private func shortcutRow(_ title: String, caption: String? = nil, for action: GlobalHotkeyService.Action) -> some View {
        let isRecording = recordedShortcut == action
        LabeledContent {
            HStack(spacing: 10) {
                if isRecording {
                    Text(L10n.pressNewShortcut).foregroundStyle(.secondary)
                } else {
                    Text(GlobalHotkeyService.display(action)).monospaced()
                }
                Button(isRecording ? (L10n.isPL ? "Anuluj" : "Cancel") : L10n.change) {
                    if isRecording { endRecordingShortcut() } else { startRecordingShortcut(action) }
                }
                if action.isCustom {
                    Button(L10n.resetToDefault) {
                        endRecordingShortcut()
                        refusedShortcut = hotkeyService.resetToDefault(action) ? nil : action
                        shortcutRevision += 1
                    }
                }
            }
            .id(shortcutRevision)
        } label: {
            Text(title)
            if let caption { Text(caption) }
        }
        // Two actions on the same keys: only from a shortcut saved before the
        // second action existed.
        if refusedShortcut == action || GlobalHotkeyService.isTaken(action.shortcut, by: action) {
            Text(L10n.isPL ? "Ten skrót jest już używany przez AirBridge, system lub inną aplikację. Wybierz inny."
                           : "This shortcut is already used by AirBridge, the system or another app. Choose a different one.")
                .foregroundStyle(.red)
        }
    }

    private var quickDropSection: some View {
        Section {
            Toggle(L10n.shelfSetting, isOn: $shelfEnabled)
                .onChange(of: shelfEnabled) { _, enabled in
                    IslandShelfTrigger.shared.refresh()
                    if !enabled {
                        ClipboardHistory.shared.clear()
                        IslandBasket.shared.hide()
                    }
                }
            Toggle(isOn: $clipboardHistoryEnabled) {
                Text(L10n.clipboardHistorySetting).dimmed(!shelfEnabled)
                Text(L10n.clipboardHistorySettingCaption).dimmed(!shelfEnabled)
            }
            .disabled(!shelfEnabled)
            .onChange(of: clipboardHistoryEnabled) { _, enabled in
                // Off means gone, not hidden: nothing is kept that is not shown.
                if !enabled { ClipboardHistory.shared.clear() }
                // The notch's wings change with it.
                IslandShelfTrigger.shared.refresh()
            }
            Toggle(isOn: $basketEnabled) {
                Text(L10n.basketSetting).dimmed(!shelfEnabled)
                Text(L10n.basketSettingCaption).dimmed(!shelfEnabled)
            }
            .disabled(!shelfEnabled)
            .onChange(of: basketEnabled) { _, enabled in
                if !enabled { IslandBasket.shared.hide() }
            }
            shortcutRow(L10n.isPL ? "Skrót" : "Shortcut", for: .quickDrop)
        } header: {
            sectionHeader(L10n.quickDropShortcut, L10n.shelfSettingFooter)
        }
    }

    private var fileTransferSection: some View {
        Section {
            LabeledContent(L10n.isPL ? "Folder pobierania" : "Download Folder") {
                HStack(spacing: 10) {
                    Text(downloadFolder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button(L10n.change) { chooseDownloadFolder() }
                }
            }
        } header: {
            sectionHeader(L10n.fileTransfer,
                          L10n.receivedFilesSaved)
        }
    }

    private var diagnosticsSection: some View {
        Section {
            LabeledContent(L10n.isPL ? "Raport diagnostyczny" : "Diagnostic Report") {
                Button(L10n.isPL ? "Zapisz…" : "Save…") { saveDiagnosticReport() }
            }
            LabeledContent(L10n.isPL ? "Sekcja diagnostyki" : "Diagnostics Section") {
                Button(L10n.isPL ? "Ukryj" : "Hide") { diagnosticsUnlocked = false }
            }
        } header: {
            sectionHeader(L10n.isPL ? "Diagnostyka" : "Diagnostics",
                          L10n.isPL
                              ? "Raport to plik tekstowy z wersją aplikacji, stanem połączenia i ostatnimi wpisami dziennika. Zostaje na tym Macu i nie jest nigdzie wysyłany. Aby przywrócić ukrytą sekcję, kliknij siedem razy numer wersji w sekcji O aplikacji."
                              : "The report is a text file with the app version, connection state and recent log entries. It stays on this Mac and is not uploaded. To bring the hidden section back, click the version number in About seven times.")
        }
    }

    /// A section header as System Settings draws one: the title, and under it
    /// the section's description in secondary text, above the rows instead
    /// of in a footer below them.
    private func sectionHeader(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(description)
                .font(.subheadline)
                .fontWeight(.regular)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveDiagnosticReport() {
        let report = DiagnosticReportService.makeReport(connectionService: connectionService)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = DiagnosticReport.suggestedFileName()
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { downloadFolder = url.path }
    }

    private func startRecordingShortcut(_ action: GlobalHotkeyService.Action) {
        endRecordingShortcut()
        recordedShortcut = action
        refusedShortcut = nil
        // Otherwise pressing a current shortcut would run it.
        hotkeyService.stop()
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53, modifiers.isEmpty {   // Escape
                endRecordingShortcut()
                return nil
            }
            // The hot key takes the keys away from every app, so ⌘W or ⌘A
            // alone must not become one.
            guard GlobalHotkeyService.isAllowed(modifiers) else {
                if modifiers.contains(.command) { endRecordingShortcut() }
                return event
            }
            if !hotkeyService.change(action, keyCode: event.keyCode, modifiers: modifiers) { refusedShortcut = action }
            endRecordingShortcut()
            return nil
        }
    }

    private func endRecordingShortcut() {
        recordedShortcut = nil
        guard let monitor = shortcutMonitor else { return }
        NSEvent.removeMonitor(monitor)
        shortcutMonitor = nil
        // The saved shortcuts: the new one, or the old one after a cancel.
        hotkeyService.start()
    }
}

private extension View {
    /// The text of a row whose control is unavailable. A form disables the
    /// control alone and leaves its label at full strength, so the row looks
    /// available; System Settings dims the text with it.
    func dimmed(_ isDimmed: Bool) -> some View {
        opacity(isDimmed ? 0.4 : 1)
    }
}

/// "Włączone: 62 z 80", counted over the apps the phones have reported. A view
/// of its own: a switch flipped in the sheet updates this line, not the page.
private struct NotificationAppsSummary: View {
    let notificationService: NotificationService

    var body: some View {
        let known = notificationService.knownApps.keys
        let on = known.count { !notificationService.disabledApps.contains($0) }
        Text(L10n.isPL ? "Włączone: \(on) z \(known.count)" : "\(on) of \(known.count) on")
    }
}
