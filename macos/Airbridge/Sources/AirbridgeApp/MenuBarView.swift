import SwiftUI
import Protocol

struct MenuBarView: View {
    let connectionService: ConnectionService
    let clipboardService: ClipboardService
    let updateService: UpdateService
    let bluetoothAudio: BluetoothAudioService
    let fileTransferService: FileTransferService
    @Environment(\.openWindow) private var openWindow
    @State private var showHandoffSuccess = false
    @State private var showUpToDateBeat = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title row, like the Bluetooth and Wi-Fi menus in Control Center.
            Text("AirBridge")
                .font(.ab(.subheadline, weight: .bold))
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 6)

            phoneSection

            MenuDivider()

            if connectionService.isConnected {
                if connectionService.isRinging {
                    MenuRow(title: L10n.isPL ? "Zatrzymaj dzwonienie" : "Stop Ringing") {
                        connectionService.stopRingPhone()
                    }
                } else {
                    MenuRow(title: ringTitle) {
                        connectionService.ringPhone()
                    }
                }
                MenuRow(title: L10n.captureScan, disabled: !connectionService.phoneCanCapture) {
                    fileTransferService.requestCapture(.scan)
                }
                MenuRow(title: L10n.capturePhoto, disabled: !connectionService.phoneCanCapture) {
                    fileTransferService.requestCapture(.photo)
                }
                if !connectionService.phoneCanCapture {
                    // Why the two rows above are greyed out, aligned with their titles.
                    Text(L10n.captureNeedsPermission)
                        .font(.ab(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 2)
                        .frame(width: 260, alignment: .leading)
                }
                MenuDivider()
            }

            // The update row exists only while the update server does; a row
            // that is always greyed out says nothing.
            if UpdateService.isAvailable {
                MenuRow(title: updateRowTitle, loading: updateService.phase == .checking) {
                    switch updateService.phase {
                    case .idle, .failed, .upToDate:
                        Task { await updateService.checkForUpdates() }
                    case .available:
                        openMainWindow()
                    case .checking, .downloading, .installing:
                        break
                    }
                }
                .onChange(of: updateService.phase) { _, new in
                    if new == .upToDate {
                        showUpToDateBeat = true
                        Task {
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            showUpToDateBeat = false
                        }
                    }
                }
                MenuDivider()
            }

            // Settings in a group of its own; opening and quitting the app
            // close the menu, as in the system's own menu bar extras.
            MenuRow(title: L10n.isPL ? "Ustawienia…" : "Settings…") {
                openMainWindow()
                NotificationCenter.default.post(name: .airbridgeShowSettings, object: nil)
            }
            MenuDivider()
            MenuRow(title: L10n.openAirbridge) {
                openMainWindow()
            }
            MenuRow(title: L10n.quit) {
                clipboardService.stopMonitoring()
                Task {
                    await connectionService.stopServer()
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .padding(.vertical, 6)
        // Size to content like a native NSMenu: the frame goes FIRST so it only
        // raises the floor, then fixedSize collapses the whole stack to its ideal
        // (content) width.
        .frame(minWidth: 260)
        .fixedSize(horizontal: true, vertical: false)
        // No row/layout animations on purpose: native menus never animate
        // their items. State changes swap content instantly.
        .onChange(of: connectionService.headphoneHandoffPhase) { old, new in
            if old == .inProgress && new == .idle {
                showHandoffSuccess = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    showHandoffSuccess = false
                }
            }
        }
    }

    // MARK: - Phone section

    /// The phone (or phones), its watch and the headphones as device rows, the way the
    /// Bluetooth menu lists devices: a round icon, the name, one line of state.
    @ViewBuilder
    private var phoneSection: some View {
        MenuSectionHeader(title: L10n.isPL ? "Telefon" : "Phone")

        let devices = connectionService.connectedDevices
        if connectionService.manuallyDisconnected {
            DeviceRow(systemImage: "smartphone",
                      active: false,
                      title: L10n.isPL ? "Rozłączono" : "Disconnected",
                      subtitle: L10n.isPL ? "Połącz ponownie, aby wznowić" : "Reconnect to resume")
            MenuRow(title: L10n.reconnect) { connectionService.reconnect() }
        } else if devices.isEmpty {
            DeviceRow(systemImage: "smartphone",
                      active: false,
                      title: L10n.notConnected,
                      subtitle: L10n.isPL ? "Otwórz AirBridge na telefonie" : "Open AirBridge on the phone")
        } else {
            let activeId = connectionService.activeDeviceId
            ForEach(devices) { device in
                DeviceRow(systemImage: "smartphone",
                          active: true,
                          title: menuDeviceName(device),
                          subtitle: batterySubtitle(device.deviceInfo),
                          checked: devices.count > 1 && device.connectionId == activeId,
                          onSelect: devices.count > 1
                              ? { connectionService.setActiveDevice(device.connectionId) }
                              : nil)
            }
        }

        // What is connected to the active phone (not to this Mac), with the
        // battery it reports to the phone over Bluetooth.
        let info = (devices.first { $0.connectionId == connectionService.activeDeviceId } ?? devices.first)?.deviceInfo
        // The headphones that move between the devices have their own row below.
        let ownRow = showsHeadphones ? headphoneName : nil
        ForEach(PhoneAccessories.shared.visible(of: info).filter { $0.name != ownRow }) { accessory in
            DeviceRow(systemImage: accessory.kind.symbol,
                      active: true,
                      title: accessory.name,
                      // Connected to the phone, not to this Mac: said in the line.
                      subtitle: L10n.isPL ? "\(accessory.percent)%, połączono z telefonem" : "\(accessory.percent)%, connected to the phone")
        }

        // The headphones as a device, and right under them the move as a
        // plain menu item.
        if showsHeadphones {
            let onPhone = connectionService.phoneHeadphoneState?.connected == true
            let onMac = bluetoothAudio.selectedConnected
            let phase = connectionService.headphoneHandoffPhase
            // Only the phone reads their battery, so only while they are there.
            let battery = PhoneAccessories.shared.all(of: info).first { $0.name == headphoneName }?.percent
            DeviceRow(systemImage: "earbuds",
                      active: onMac || showHandoffSuccess,
                      title: headphoneName,
                      subtitle: onPhone && !showHandoffSuccess
                          ? (battery.map { L10n.isPL ? "\($0)%, na telefonie" : "\($0)%, on the phone" }
                             ?? (L10n.isPL ? "Na telefonie" : "On the phone"))
                          : (L10n.isPL ? "Na tym Macu" : "On this Mac"))
            if !showHandoffSuccess {
                MenuRow(title: headphoneActionTitle(onPhone: onPhone, phase: phase),
                        loading: phase == .inProgress) {
                    guard phase != .inProgress else { return }
                    if onPhone || phase == .failed {
                        connectionService.takeoverHeadphones()
                    } else {
                        connectionService.sendHeadphonesToPhone()
                    }
                }
            }
        }
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    /// "78%", "78%, ładowanie" or "78%, do pełna za 33 min".
    private func batterySubtitle(_ info: DeviceInfo?) -> String {
        guard let info else { return L10n.isPL ? "Połączono" : "Connected" }
        guard info.batteryCharging else { return "\(info.batteryPercent)%" }
        if info.chargeTimeRemainingMs > 0 {
            let t = formatChargeTime(info.chargeTimeRemainingMs, isPL: L10n.isPL)
            return L10n.isPL ? "\(info.batteryPercent)%, do pełna za \(t)" : "\(info.batteryPercent)%, full in \(t)"
        }
        return L10n.isPL ? "\(info.batteryPercent)%, ładowanie" : "\(info.batteryPercent)%, charging"
    }

    private var showsHeadphones: Bool {
        connectionService.isConnected && bluetoothAudio.enabled
            && (connectionService.phoneHeadphoneState?.connected == true || bluetoothAudio.selectedConnected
                || connectionService.headphoneHandoffPhase != .idle || showHandoffSuccess)
    }

    private var headphoneName: String {
        if let n = connectionService.phoneHeadphoneState?.name, !n.isEmpty { return n }
        if let n = bluetoothAudio.selectedName, !n.isEmpty { return n }
        return L10n.isPL ? "Słuchawki" : "Headphones"
    }

    private func headphoneActionTitle(onPhone: Bool, phase: HeadphoneHandoffPhase) -> String {
        switch phase {
        case .inProgress: return L10n.isPL ? "Przełączanie…" : "Switching…"
        case .failed: return L10n.isPL ? "Nie udało się przełączyć, spróbuj ponownie" : "Couldn’t switch, try again"
        default: break
        }
        return onPhone ? (L10n.isPL ? "Przełącz na Maca" : "Switch to Mac")
                       : (L10n.isPL ? "Przełącz na telefon" : "Switch to Phone")
    }

    /// Marketing name from device info ("Galaxy Z Fold7") with a fallback to the
    /// pairing name before device_info arrives.
    private func menuDeviceName(_ device: ConnectedDevice) -> String {
        if let n = device.deviceInfo?.name, !n.isEmpty { return n }
        return device.name
    }

    /// Ring action names the active device when more than one is connected, so it
    /// is clear which phone will ring.
    private var ringTitle: String {
        if connectionService.connectedDevices.count > 1, let active = connectionService.activeDevice {
            let name = menuDeviceName(active)
            return L10n.isPL ? "Zadzwoń: \(name)" : "Ring \(name)"
        }
        return L10n.isPL ? "Zadzwoń na telefon" : "Ring phone"
    }

    private var updateRowTitle: String {
        switch updateService.phase {
        case .checking:
            return L10n.isPL ? "Sprawdzanie aktualizacji…" : "Checking for updates…"
        case .upToDate where showUpToDateBeat:
            return L10n.isPL ? "Aplikacja jest aktualna" : "App is up to date"
        case .available(let manifest):
            return L10n.isPL ? "Dostępna aktualizacja \(manifest.version)" : "Update \(manifest.version) available"
        case .downloading, .installing:
            return L10n.isPL ? "Instalowanie aktualizacji…" : "Installing update…"
        case .failed:
            return L10n.isPL ? "Sprawdzanie nie powiodło się. Spróbuj ponownie." : "Check failed. Try again."
        default:
            return L10n.isPL ? "Sprawdź aktualizacje" : "Check for updates"
        }
    }

}

extension Notification.Name {
    /// Posted by the menu bar's "Settings…" item: the main window shows its
    /// Settings tab.
    static let airbridgeShowSettings = Notification.Name("airbridgeShowSettings")
    /// Selects a main-window tab by `NavigationItem` raw value (the object).
    static let airbridgeSelectTab = Notification.Name("airbridgeSelectTab")
    /// Debug builds: a named action for screen recordings ("gallery-open").
    static let airbridgeDebugAction = Notification.Name("airbridgeDebugAction")
}

/// Small grey section title, as in the Control Center menus ("Devices").
private struct MenuSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.ab(.caption, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 2)
    }
}

private struct MenuDivider: View {
    var body: some View {
        Divider()
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
    }
}

/// A device in the menu, laid out like a Bluetooth-menu device: a round icon
/// (accent when it is connected here), the name and one line of state, and an
/// optional small capsule button at the end.
private struct DeviceRow: View {
    let systemImage: String
    let active: Bool
    let title: String
    let subtitle: String
    var checked: Bool = false
    var busy: Bool = false
    var actionTitle: String? = nil
    var action: () -> Void = {}
    /// Makes the whole row selectable (several phones: pick the active one).
    var onSelect: (() -> Void)? = nil

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary)))
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.ab(.subheadline))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.ab(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 12)
            if busy {
                ProgressView().controlSize(.mini)
            } else if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            } else if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(onSelect != nil && isHovered ? Color.primary.opacity(0.08) : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
        .onTapGesture { onSelect?() }
    }
}

/// A plain menu item: text only, hover fill like the system menu extras
/// (Wi-Fi, Bluetooth, Control Center) on Tahoe.
private struct MenuRow: View {
    let title: String
    /// A small spinner at the end while the row's action runs.
    var loading: Bool = false
    /// Greyed out like a disabled menu item: no hover, no press, no action.
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.ab(.subheadline))
                .foregroundStyle(disabled ? .tertiary : .primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if loading {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(backgroundFill)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 6)
        .onHover { isHovered = disabled ? false : $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !disabled { isPressed = true } }
                .onEnded { _ in
                    isPressed = false
                    if !disabled { action() }
                }
        )
        .accessibilityAddTraits(disabled ? [] : .isButton)
    }

    private var backgroundFill: Color {
        if disabled { return .clear }
        if isPressed { return Color.primary.opacity(0.14) }
        if isHovered { return Color.primary.opacity(0.08) }
        return .clear
    }
}
