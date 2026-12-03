import SwiftUI
import Protocol

/// Home: the connected phone, laid out like a device page in System Settings —
/// a grouped `Form` with the device at the top, its details as labeled rows and
/// the connection action under the group. With several phones connected the
/// page is the active one, the phone the toolbar switcher names, and the rest
/// are rows underneath. Only system components: no custom cards, bars or
/// indicators.
struct HomeView: View {
    let connectionService: ConnectionService
    let fileTransferService: FileTransferService
    let pairingService: PairingService
    let bluetoothAudio: BluetoothAudioService

    @State private var viewModel: HomeViewModel
    @State private var showPairing = false
    /// The window hosting this page, held weakly, so the refresh loop can ask
    /// whether that window (not the whole app) is on screen.
    @State private var host = HostWindow()

    init(
        connectionService: ConnectionService,
        fileTransferService: FileTransferService,
        pairingService: PairingService,
        bluetoothAudio: BluetoothAudioService
    ) {
        self.connectionService = connectionService
        self.fileTransferService = fileTransferService
        self.pairingService = pairingService
        self.bluetoothAudio = bluetoothAudio
        self._viewModel = State(initialValue: HomeViewModel(
            connectionService: connectionService,
            fileTransferService: fileTransferService
        ))
    }

    var body: some View {
        let vm = viewModel
        Group {
            if vm.isConnected, !vm.connectedDevices.isEmpty {
                devicesForm(vm)
            } else {
                unavailableView(vm)
            }
        }
        .sheet(isPresented: $showPairing) {
            PairingView(
                pairingService: pairingService,
                connectionService: connectionService,
                isPresented: $showPairing
            )
        }
        .background(WindowAccessor { [host] window in host.window = window })
        .task {
            // Odświeżaj DeviceInfo co 10 s, by stan/czas ładowania był na żywo,
            // ale tylko gdy okno z tą stroną jest na ekranie. Widoczność całej
            // apki nie wystarcza: wyspa pod notchem jest widoczna zawsze, więc
            // przy zamkniętym oknie każde zapytanie budziło telefon na darmo.
            while !Task.isCancelled {
                if connectionService.isConnected, host.isOnScreen {
                    connectionService.requestDeviceInfo()
                }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    // MARK: - Connected

    private func devicesForm(_ vm: HomeViewModel) -> some View {
        // The page follows the active phone, so choosing another one, here or
        // in the toolbar, visibly swaps the whole page instead of moving a
        // checkmark between two identical stacks.
        let active = connectionService.activeDevice
        let others = vm.connectedDevices.filter { $0.connectionId != active?.connectionId }
        return Form {
            if let active {
                Section {
                    deviceHeader(active)
                }
                Section {
                    deviceDetails(active)
                }
            }

            if !others.isEmpty {
                Section {
                    ForEach(others) { device in
                        LabeledContent {
                            Button(L10n.isPL ? "Używaj tego telefonu" : "Use This Phone") {
                                connectionService.setActiveDevice(device.connectionId)
                            }
                        } label: {
                            Text(displayName(device))
                            Text(statusText(device))
                        }
                    }
                } header: {
                    Text(L10n.isPL ? "Pozostałe urządzenia" : "Other Devices")
                } footer: {
                    Text(L10n.isPL
                        ? "Galeria, Pliki, Wiadomości i wysyłanie plików dotyczą wybranego telefonu."
                        : "Gallery, Files, Messages and sending files use the selected phone.")
                }
            }

            if vm.isTransferring {
                Section(L10n.fileTransfer) {
                    transferRow(vm)
                }
            }

            if bluetoothAudio.enabled, headphonesVisible {
                Section {
                    headphonesRow
                } footer: {
                    if connectionService.headphoneHandoffPhase == .failed {
                        Text(L10n.isPL
                            ? "Przeniesienie słuchawek nie powiodło się. Upewnij się, że słuchawki są włączone i sparowane z oboma urządzeniami."
                            : "Headphone handoff failed. Make sure the headphones are on and paired with both devices.")
                            .foregroundStyle(.red)
                    }
                }
            }

            Section {
                if let ip = active?.clientIP {
                    LabeledContent(L10n.isPL ? "Adres IP" : "IP Address", value: ip)
                }
                LabeledContent(L10n.isPL ? "Połączenie" : "Connection") {
                    Button(L10n.disconnect) { vm.disconnect() }
                }
            }
        }
        .formStyle(.grouped)
        .animation(.default, value: active?.connectionId)
    }

    /// The phone itself, laid out like the account row at the top of System
    /// Settings: the wallpaper as a round picture on the left, the name and
    /// the model beside it.
    private func deviceHeader(_ device: ConnectedDevice) -> some View {
        HStack(spacing: 14) {
            DeviceAvatar(wallpaper: device.wallpaper, size: 64)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(device))
                    .font(.title2.weight(.semibold))
                if let info = device.deviceInfo {
                    Text("\(Self.brand(info.manufacturer)) \(info.model), Android \(info.androidVersion)")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        // A different phone is a different header: it cross-fades as a whole
        // instead of morphing one wallpaper and name into the other.
        .id(device.connectionId)
        .transition(.opacity)
    }

    /// Battery and storage as capacity bars, the way System Settings shows
    /// storage: the value in the row, the bar under it.
    @ViewBuilder
    private func deviceDetails(_ device: ConnectedDevice) -> some View {
        if let info = device.deviceInfo {
            capacityRow(L10n.isPL ? "Bateria" : "Battery",
                        value: batteryText(info),
                        fraction: Double(info.batteryPercent) / 100,
                        tint: info.batteryPercent <= 20 && !info.batteryCharging ? .red : nil)
            if info.totalStorageBytes > 0 {
                let used = Double(info.totalStorageBytes - info.freeStorageBytes) / Double(info.totalStorageBytes)
                capacityRow(L10n.isPL ? "Pamięć" : "Storage",
                            value: L10n.isPL
                                ? "\(Self.bytes(info.freeStorageBytes)) wolne z \(Self.bytes(info.totalStorageBytes))"
                                : "\(Self.bytes(info.freeStorageBytes)) available of \(Self.bytes(info.totalStorageBytes))",
                            fraction: used,
                            tint: nil)
            }
        }
    }

    private func capacityRow(_ title: String, value: String, fraction: Double, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(title) {
                Text(value).contentTransition(.numericText())
            }
            ProgressView(value: min(max(fraction, 0), 1))
                .progressViewStyle(.linear)
                .tint(tint)
        }
    }

    private func transferRow(_ vm: HomeViewModel) -> some View {
        ProgressView(value: vm.transferProgress) {
            Text(vm.transferFileName)
                .lineLimit(1)
                .truncationMode(.middle)
        } currentValueLabel: {
            Text([formatSpeed(vm.transferSpeed), formatEta(vm.transferEta)]
                    .filter { !$0.isEmpty }
                    .joined(separator: ", "))
                .contentTransition(.numericText())
        }
    }

    private var headphonesVisible: Bool {
        connectionService.phoneHeadphoneState?.connected == true
            || bluetoothAudio.selectedConnected
            || connectionService.headphoneHandoffPhase != .idle
    }

    /// The headphones by name, where they are now and the move to the other
    /// device.
    private var headphonesRow: some View {
        let onPhone = connectionService.phoneHeadphoneState?.connected == true
        let phase = connectionService.headphoneHandoffPhase
        let toMac = onPhone || phase == .failed
        return LabeledContent {
            HStack(spacing: 10) {
                Text(phase == .inProgress
                     ? (L10n.isPL ? "Przenoszenie…" : "Moving…")
                     : (onPhone ? (L10n.isPL ? "Na telefonie" : "On the phone")
                                : (L10n.isPL ? "Na tym Macu" : "On this Mac")))
                Button(toMac ? (L10n.isPL ? "Przenieś na Maca" : "Move to Mac")
                             : (L10n.isPL ? "Przenieś na telefon" : "Move to Phone")) {
                    if toMac {
                        connectionService.takeoverHeadphones()
                    } else {
                        connectionService.sendHeadphonesToPhone()
                    }
                }
                .disabled(phase == .inProgress)
            }
        } label: {
            Label(headphoneName, systemImage: "earbuds")
        }
    }

    private var headphoneName: String {
        if let n = connectionService.phoneHeadphoneState?.name, !n.isEmpty { return n }
        if let n = bluetoothAudio.selectedName, !n.isEmpty { return n }
        return L10n.isPL ? "Słuchawki" : "Headphones"
    }

    // MARK: - Not connected

    @ViewBuilder
    private func unavailableView(_ vm: HomeViewModel) -> some View {
        if !vm.hasPairedDevices {
            ContentUnavailableView {
                Label(L10n.isPL ? "Brak sparowanych urządzeń" : "No Paired Devices", systemImage: "smartphone")
            } description: {
                Text(L10n.isPL ? "Sparuj telefon, aby rozpocząć." : "Pair your phone to get started.")
            } actions: {
                Button(L10n.pairDevice) { showPairing = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if vm.phase == .disconnected || vm.phase == .error {
            ContentUnavailableView {
                Label(vm.phase == .error ? vm.statusMessage : (L10n.isPL ? "Rozłączono" : "Disconnected"),
                      systemImage: "smartphone.slash")
            } description: {
                Text(L10n.isPL ? "Połącz ponownie, aby wznowić." : "Reconnect to resume.")
            } actions: {
                Button(L10n.reconnect) { vm.reconnect() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView {
                Label(L10n.isPL ? "Szukam telefonu" : "Looking for Your Phone", systemImage: "smartphone")
            } description: {
                VStack(spacing: 12) {
                    Text(L10n.isPL ? "Otwórz AirBridge na telefonie w tej samej sieci Wi-Fi."
                                   : "Open AirBridge on the phone on the same Wi-Fi network.")
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: - Formatting

    private func displayName(_ device: ConnectedDevice) -> String {
        if let name = device.deviceInfo?.name, !name.isEmpty { return name }
        return device.name
    }

    /// "Połączono, 61%": the one line under a phone that is not the active one.
    private func statusText(_ device: ConnectedDevice) -> String {
        let connected = L10n.isPL ? "Połączono" : "Connected"
        guard let info = device.deviceInfo else { return connected }
        return "\(connected), \(info.batteryPercent)%"
    }

    /// "78%", "78%, ładowanie" or "78%, do pełna za 33 min".
    private func batteryText(_ info: DeviceInfo) -> String {
        guard info.batteryCharging else {
            return "\(info.batteryPercent)%"
        }
        var state = L10n.isPL ? "ładowanie" : "charging"
        if info.chargeTimeRemainingMs > 0 {
            let f = DateComponentsFormatter()
            f.unitsStyle = .short
            f.allowedUnits = [.hour, .minute]
            if let left = f.string(from: Double(info.chargeTimeRemainingMs) / 1000) {
                state = L10n.isPL ? "do pełna za \(left)" : "full in \(left)"
            }
        }
        return "\(info.batteryPercent)%, \(state)"
    }

    /// "samsung" → "Samsung": manufacturers report their name in any case.
    private static func brand(_ manufacturer: String) -> String {
        manufacturer.prefix(1).uppercased() + manufacturer.dropFirst()
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func formatSpeed(_ speed: Double) -> String {
        speed > 1024 ? ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s" : ""
    }

    private func formatEta(_ eta: Int) -> String {
        guard eta > 3 else { return "" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .short
        f.allowedUnits = [.minute, .second]
        return f.string(from: Double(eta)) ?? ""
    }
}

/// Weak handle to the window hosting a view, for occlusion checks.
@MainActor
private final class HostWindow {
    weak var window: NSWindow?

    /// True only while the window is open and at least partly visible.
    var isOnScreen: Bool {
        guard let window, window.isVisible else { return false }
        return window.occlusionState.contains(.visible)
    }
}
