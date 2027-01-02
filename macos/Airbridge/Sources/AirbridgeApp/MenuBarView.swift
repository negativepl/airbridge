import LiveActivityUI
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

            let live = PhoneLiveUpdates.shared.listed
            if !live.isEmpty {
                MenuSectionHeader(title: String(localized: "Live Activities"))
                ForEach(live) { LiveUpdateRow(update: $0.update) }
                MenuDivider()
            }

            if connectionService.isConnected {
                if connectionService.isRinging {
                    MenuRow(title: String(localized: "Stop Ringing")) {
                        connectionService.stopRingPhone()
                    }
                } else {
                    MenuRow(title: ringTitle) {
                        connectionService.ringPhone()
                    }
                }
                MenuRow(title: L10n.captureScan, disabled: !connectionService.phoneCanCapture) {
                    MenuBarMenu.close()
                    fileTransferService.requestCapture(.scan)
                }
                MenuRow(title: L10n.capturePhoto, disabled: !connectionService.phoneCanCapture) {
                    MenuBarMenu.close()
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

            // Settings in a group of its own. Items that go on elsewhere close
            // the menu, as in any menu; it stays for those that show their
            // result in it (ringing, the headphones' move, the active phone).
            MenuRow(title: String(localized: "Settings…")) {
                MainWindow.request(.settings)
                openMainWindow()
            }
            MenuDivider()
            MenuRow(title: L10n.openAirbridge) {
                openMainWindow()
            }
            MenuRow(title: L10n.quit) {
                MenuBarMenu.close()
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
        MenuSectionHeader(title: String(localized: "Phone"))

        let devices = connectionService.connectedDevices
        if connectionService.manuallyDisconnected {
            DeviceRow(systemImage: "smartphone",
                      active: false,
                      title: String(localized: "Disconnected"),
                      subtitle: String(localized: "Reconnect to resume"))
            MenuRow(title: L10n.reconnect) { connectionService.reconnect() }
        } else if devices.isEmpty {
            DeviceRow(systemImage: "smartphone",
                      active: false,
                      title: L10n.notConnected,
                      subtitle: String(localized: "Open AirBridge on the phone"))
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
                      subtitle: String(localized: "\(accessory.percent)%, connected to the phone"))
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
                          ? (battery.map { String(localized: "\($0)%, on the phone") }
                             ?? String(localized: "On the phone"))
                          : String(localized: "On this Mac"))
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
        MenuBarMenu.close()
        // First, so the window takes the keyboard once: opened before, it
        // lost it again to the closing menu, and its sidebar icons blinked twice.
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }

    /// "78%", "78%, ładowanie" or "78%, do pełna za 33 min".
    private func batterySubtitle(_ info: DeviceInfo?) -> String {
        guard let info else { return String(localized: "Connected") }
        guard info.batteryCharging else { return info.batteryPercent.formatted(.percent) }
        if info.chargeTimeRemainingMs > 0 {
            let t = formatChargeTime(info.chargeTimeRemainingMs)
            return String(localized: "\(info.batteryPercent)%, full in \(t)")
        }
        return String(localized: "\(info.batteryPercent)%, charging")
    }

    private var showsHeadphones: Bool {
        connectionService.isConnected && bluetoothAudio.enabled
            && (connectionService.phoneHeadphoneState?.connected == true || bluetoothAudio.selectedConnected
                || connectionService.headphoneHandoffPhase != .idle || showHandoffSuccess)
    }

    private var headphoneName: String {
        if let n = connectionService.phoneHeadphoneState?.name, !n.isEmpty { return n }
        if let n = bluetoothAudio.selectedName, !n.isEmpty { return n }
        return String(localized: "Headphones")
    }

    private func headphoneActionTitle(onPhone: Bool, phase: HeadphoneHandoffPhase) -> String {
        switch phase {
        case .inProgress: return String(localized: "Switching…")
        case .failed: return String(localized: "Couldn’t switch, try again")
        default: break
        }
        return onPhone ? String(localized: "Switch to Mac")
                       : String(localized: "Switch to Phone")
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
            return String(localized: "Ring \(name)")
        }
        return String(localized: "Ring phone")
    }

    private var updateRowTitle: String {
        switch updateService.phase {
        case .checking:
            return String(localized: "Checking for updates…")
        case .upToDate where showUpToDateBeat:
            return String(localized: "App is up to date")
        case .available(let manifest):
            return String(localized: "Update \(manifest.version) available")
        case .downloading, .installing:
            return String(localized: "Installing update…")
        case .failed:
            return String(localized: "Check failed. Try again.")
        default:
            return String(localized: "Check for updates")
        }
    }

}

extension Notification.Name {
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
/// (accent when it is connected here), the name and one line of state.
private struct DeviceRow: View {
    let systemImage: String
    let active: Bool
    let title: String
    let subtitle: String
    var checked: Bool = false
    /// Makes the whole row selectable (several phones: pick the active one).
    var onSelect: (() -> Void)? = nil

    var body: some View {
        if let onSelect {
            Button(action: onSelect) { content }
                .buttonStyle(MenuRowStyle())
                .accessibilityAddTraits(checked ? .isSelected : [])
        } else {
            content
                .padding(.horizontal, MenuRowStyle.margin)
                .accessibilityElement(children: .combine)
        }
    }

    private var content: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary)))
                .accessibilityHidden(true)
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
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }
}

/// A delivery, ride or timer under way on the phone, where the system does
/// not show it in the menu bar itself.
private struct LiveUpdateRow: View {
    let update: LiveUpdate

    var body: some View {
        let state = PhoneActivityState(update)
        HStack(spacing: 8) {
            PhoneAppIconView(package: update.packageName, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(update.title.isEmpty ? update.appName : update.title)
                        .font(.ab(.subheadline))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if case .timer = state.brief {
                        PhoneActivityBrief(state: state).font(.ab(.caption)).foregroundStyle(.secondary)
                    }
                }
                Text(update.text.isEmpty ? update.appName : update.text)
                    .font(.ab(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let progress = state.progress {
                    ProgressView(value: progress).controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 8 + MenuRowStyle.margin)
        .padding(.vertical, 3)
        // The menu is as wide as its content; this one is not its measure.
        .frame(width: 260)
        .accessibilityElement(children: .combine)
    }
}

/// A plain menu item: text only.
struct MenuRow: View {
    let title: String
    /// A small spinner at the end while the row's action runs.
    var loading: Bool = false
    /// Greyed out like a disabled menu item: no hover, no press, no action.
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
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
        }
        .buttonStyle(MenuRowStyle())
        .disabled(disabled)
    }
}

/// A button drawn as an item of the system menu extras (Wi-Fi, Bluetooth,
/// Control Center): filled under the pointer, a shade darker while pressed.
private struct MenuRowStyle: ButtonStyle {
    static let margin: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            configuration.label
                .background(shape.fill(Color.primary.opacity(fill)))
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .onHover { isHovered = $0 }
                .padding(.horizontal, MenuRowStyle.margin)
        }

        private var fill: Double {
            guard isEnabled else { return 0 }
            return configuration.isPressed ? 0.14 : isHovered ? 0.08 : 0
        }
    }
}
