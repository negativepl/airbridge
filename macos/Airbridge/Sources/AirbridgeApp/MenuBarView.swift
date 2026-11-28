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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusIndicator(state: connectionService.isConnected ? .connected : .disconnected, size: 12)
                    .frame(width: 18, alignment: .center)
                if connectionService.isConnected {
                    Text(connectionHeadline)
                        .font(.ab(.subheadline))
                        .lineLimit(1)
                } else {
                    Text(L10n.notConnected).font(.ab(.subheadline)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            let devices = connectionService.connectedDevices
            if !devices.isEmpty {
                Divider()
                    .padding(.horizontal, 8)

                if devices.count > 1 {
                    // Tap a device to make it the active target (ring, send, etc.).
                    // The active one is bold and floated to the top.
                    let activeId = connectionService.activeDeviceId
                    let ordered = devices.filter { $0.connectionId == activeId }
                        + devices.filter { $0.connectionId != activeId }
                    ForEach(ordered) { device in
                        DeviceSelectRow(
                            name: menuDeviceName(device),
                            info: device.deviceInfo,
                            isActive: device.connectionId == activeId,
                            onSelect: { connectionService.setActiveDevice(device.connectionId) }
                        )
                    }
                } else if let info = devices.first?.deviceInfo {
                    BatteryRow(
                        percent: info.batteryPercent,
                        charging: info.batteryCharging,
                        chargeTimeRemainingMs: info.chargeTimeRemainingMs
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                }
            }

            // Headphones belong to the phone's status: right under its battery.
            // One compact row: where they are and the move as a small capsule
            // button at the end.
            if connectionService.isConnected, bluetoothAudio.enabled {
                let onPhone = connectionService.phoneHeadphoneState?.connected == true
                let onMac = bluetoothAudio.selectedConnected
                let phase = connectionService.headphoneHandoffPhase
                if onPhone || onMac || phase != .idle || showHandoffSuccess {
                    HeadphoneRow(
                        title: headphoneRowTitle(onPhone: onPhone, onMac: onMac, phase: phase),
                        busy: phase == .inProgress,
                        actionTitle: onPhone || phase == .failed
                            ? (L10n.isPL ? "Na Maca" : "To Mac")
                            : (onMac && !showHandoffSuccess ? (L10n.isPL ? "Na telefon" : "To phone") : nil)
                    ) {
                        if onPhone || phase == .failed {
                            connectionService.takeoverHeadphones()
                        } else {
                            connectionService.sendHeadphonesToPhone()
                        }
                    }
                }
            }

            Divider()
                .padding(.horizontal, 8)

            if connectionService.isConnected {
                if connectionService.isRinging {
                    MenuRow(title: L10n.isPL ? "Zatrzymaj dzwonienie" : "Stop ringing",
                            systemImage: "bell.slash") {
                        connectionService.stopRingPhone()
                    }
                } else {
                    MenuRow(title: ringTitle,
                            systemImage: "iphone.radiowaves.left.and.right") {
                        connectionService.ringPhone()
                    }
                }

                MenuRow(title: L10n.captureScan, systemImage: "doc.viewfinder",
                        disabled: !connectionService.phoneCanCapture) {
                    fileTransferService.requestCapture(.scan)
                }
                MenuRow(title: L10n.capturePhoto, systemImage: "camera",
                        disabled: !connectionService.phoneCanCapture) {
                    fileTransferService.requestCapture(.photo)
                }
                if !connectionService.phoneCanCapture {
                    // Why the two rows above are greyed out, aligned with their titles.
                    Text(L10n.captureNeedsPermission)
                        .font(.ab(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 40)
                        .padding(.trailing, 14)
                        .padding(.bottom, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()
                    .padding(.horizontal, 8)
            }

            // Updates get their own divider-separated section between the
            // device actions above and the app controls below.
            MenuRow(title: updateRowTitle,
                    systemImage: updateRowIcon,
                    loading: updateService.phase == .checking) {
                switch updateService.phase {
                case .idle, .failed, .upToDate:
                    Task { await updateService.checkForUpdates() }
                case .available:
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                case .checking, .downloading, .installing:
                    break
                }
            }
            .disabled(!UpdateService.isAvailable)
            .opacity(UpdateService.isAvailable ? 1 : 0.45)
            .onChange(of: updateService.phase) { _, new in
                // "Up to date" replaces the row text for a beat, then the row
                // returns to its idle label — same in-place pattern as the
                // headphone handoff, no trailing badges.
                if new == .upToDate {
                    showUpToDateBeat = true
                    Task {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        showUpToDateBeat = false
                    }
                }
            }

            Divider()
                .padding(.horizontal, 8)

            MenuRow(title: L10n.openAirbridge, systemImage: "macwindow") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }

            MenuRow(title: L10n.quit, systemImage: "xmark.circle") {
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
        // (content) width. With the frame outermost it would instead absorb the
        // window's full proposed width clamped to maxWidth — always maximal.
        .frame(minWidth: 220)
        .fixedSize(horizontal: true, vertical: false)
        // No row/layout animations on purpose: native NSMenus never animate
        // their items, and animated inserts inside a fixedSize popover read as
        // the menu "jumping". State changes swap content instantly.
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

    private var connectionHeadline: String {
        let devices = connectionService.connectedDevices
        if devices.count > 1 {
            return L10n.isPL ? "Połączono z \(devices.count) urządzeniami" : "Connected to \(devices.count) devices"
        }
        let name = devices.first.map { menuDeviceName($0) } ?? connectionService.connectedDeviceName
        return "\(L10n.connectedToDevice) \(name)"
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

    /// Update row states replace the row's own text in place (like the
    /// headphone handoff row) — no trailing badges that widen the menu.
    private func headphoneRowTitle(onPhone: Bool, onMac: Bool, phase: HeadphoneHandoffPhase) -> String {
        if showHandoffSuccess { return L10n.isPL ? "Słuchawki na tym Macu" : "Headphones on this Mac" }
        switch phase {
        case .inProgress: return L10n.isPL ? "Przełączanie słuchawek…" : "Switching headphones…"
        case .failed: return L10n.isPL ? "Nie udało się przełączyć" : "Couldn’t switch"
        default: break
        }
        if onPhone { return L10n.isPL ? "Słuchawki na telefonie" : "Headphones on the phone" }
        return L10n.isPL ? "Słuchawki na tym Macu" : "Headphones on this Mac"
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
            return L10n.isPL ? "Sprawdzanie nie powiodło się — spróbuj ponownie" : "Check failed — try again"
        default:
            return L10n.isPL ? "Sprawdź aktualizacje" : "Check for updates"
        }
    }

    private var updateRowIcon: String {
        switch updateService.phase {
        case .upToDate where showUpToDateBeat:
            return "checkmark.circle"
        case .available:
            return "arrow.down.circle"
        default:
            return "arrow.triangle.2.circlepath"
        }
    }
}

/// Selectable device row in the menu popover: battery + name, tap to make active,
/// checkmark on the current target.
private struct DeviceSelectRow: View {
    let name: String
    let info: DeviceInfo?
    let isActive: Bool
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: info.map { menuBatterySymbol($0.batteryPercent) } ?? "iphone")
                .font(.ab(.subheadline))
                .frame(width: 18, alignment: .center)
                .foregroundStyle((info?.batteryCharging ?? false) ? Color.green : Color.primary)
            Text(label)
                .font(.ab(.subheadline, weight: isActive ? .bold : .regular))
                .foregroundStyle(isActive ? .primary : .secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.08) : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
        .onTapGesture { onSelect() }
    }

    private var label: String {
        guard let info else { return name }
        let charge = info.batteryCharging ? (L10n.isPL ? " • ładowanie" : " • charging") : ""
        return "\(name) • \(info.batteryPercent)%\(charge)"
    }
}

private func menuBatterySymbol(_ percent: Int) -> String {
    switch percent {
    case ...10: return "battery.0"
    case ...37: return "battery.25"
    case ...62: return "battery.50"
    case ...87: return "battery.75"
    default:    return "battery.100"
    }
}

/// Wiersz baterii telefonu w rozwijanym menu paska.
private struct BatteryRow: View {
    var deviceName: String? = nil
    let percent: Int
    let charging: Bool
    let chargeTimeRemainingMs: Int64

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.ab(.subheadline))
                .frame(width: 18, alignment: .center)
                .foregroundStyle(charging ? Color.green : Color.primary)
            Text(label)
                .font(.ab(.subheadline))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var label: String {
        // Multi-device rows are prefixed with the (long) device name, so use a
        // compact battery form there — "Name • 95%" — and drop the "Battery" word
        // and the charge-time detail that would otherwise truncate.
        if let deviceName {
            let charge = charging ? (L10n.isPL ? " • ładowanie" : " • charging") : ""
            return "\(deviceName) • \(percent)%\(charge)"
        }
        if charging {
            if chargeTimeRemainingMs > 0 {
                let t = formatChargeTime(chargeTimeRemainingMs, isPL: L10n.isPL)
                return L10n.isPL ? "Bateria \(percent)% • \(t) do pełna" : "Battery \(percent)% • \(t) to full"
            }
            return L10n.isPL ? "Bateria \(percent)% • ładowanie" : "Battery \(percent)% • charging"
        }
        return L10n.isPL ? "Bateria \(percent)%" : "Battery \(percent)%"
    }

    private var symbol: String {
        switch percent {
        case ...10: return "battery.0"
        case ...37: return "battery.25"
        case ...62: return "battery.50"
        case ...87: return "battery.75"
        default:    return "battery.100"
        }
    }
}

/// Native-feeling menu row for MenuBarExtra popover body. Matches the hover
/// treatment of system menu extras (Wi-Fi, Bluetooth, Control Center) on
/// macOS 14+ / Tahoe:
///
/// - Flat by default, no background, no glass tint
/// - Hover: subtle `.primary.opacity(0.08)` fill, foreground unchanged
/// - Pressed: slightly darker `.primary.opacity(0.14)`
/// - cornerRadius 8 — matches the popover's internal content radius
/// - Full-width minus an 8pt horizontal inset so the hover fill sits nicely
///   inside the popover's own rounded border
/// The headphones as one native row: the earbuds glyph, where they are, and
/// the move as a small capsule button
/// (a spinner in its place while switching).
private struct HeadphoneRow: View {
    let title: String
    let busy: Bool
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "earbuds")
                .font(.ab(.subheadline))
                .frame(width: 18, alignment: .center)
            Text(title)
                .font(.ab(.subheadline))
                .lineLimit(1)
            Spacer(minLength: 12)
            if busy {
                ProgressView().controlSize(.mini)
            } else if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }
}

private struct MenuRow: View {
    let title: String
    let systemImage: String
    /// Swap the leading icon for a small spinner in the same 18pt slot, so a
    /// busy row never changes width — only the icon and title change.
    var loading: Bool = false
    /// Greyed out like a disabled menu item: no hover, no press, no action.
    var disabled: Bool = false
    var trailing: () -> AnyView = { AnyView(EmptyView()) }
    let action: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if loading {
                    // .mini is the smallest NATIVE spinner size. It used to be
                    // .small shrunk with scaleEffect(0.7), which squashed the
                    // rendered circle instead of drawing a smaller one.
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: systemImage)
                        .font(.ab(.subheadline))
                        .foregroundStyle(disabled ? .tertiary : .primary)
                }
            }
            .frame(width: 18, height: 18, alignment: .center)
            Text(title)
                .font(.ab(.subheadline))
                .foregroundStyle(disabled ? .tertiary : .primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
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
