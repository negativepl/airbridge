import SwiftUI
import Mirror

/// Mirror tab: start/stop screen sharing, the live interactive stream, and the
/// sharing settings. Replaces needing the separate Mirror window for the common
/// case (the standalone window scene still exists for pop-out use).
struct MirrorTabView: View {
    let mirrorService: MirrorService
    let connectionService: ConnectionService

    @Environment(\.dismissWindow) private var dismissWindow
    @State private var host = HostWindow()
    /// Indent of the options under a "Heading:" row, as System Settings.
    private static let subIndent: CGFloat = 20

    var body: some View {
        Group {
            if !connectionService.isConnected {
                ContentUnavailableView {
                    Label("Not Connected", systemImage: "wifi.slash")
                } description: {
                    Text("Connect to your phone to share screens.")
                }
            } else if mirrorService.isStreaming {
                if mirrorService.presentedInWindow {
                    poppedOutView
                } else {
                    streamView
                }
            } else {
                startView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.airbridgeQuick, value: mirrorService.isStreaming)
    }

    private var poppedOutView: some View {
        ContentUnavailableView {
            Label("Sharing in a Separate Window",
                  systemImage: "macwindow.on.rectangle")
        } description: {
            Text("The phone's screen is showing in its own window.")
        } actions: {
            Button("Show Here") { dismissWindow(id: "mirror") }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Live stream

    private var streamView: some View {
        ZStack {
            Color.black
            MirrorRendererView(streamFactory: mirrorService.makeSampleBufferStream)
        }
        // Controls (stats + stop) live in the window toolbar so they never
        // cover the streamed image — see MainWindow.
    }

    // MARK: - Start / settings

    /// The three modes as System Settings lays out a pane: a grouped form,
    /// one section per mode with its Start button, the one setting people
    /// understand on show and the encoder's knobs under "Advanced" (Sidecar
    /// shows none of them).
    private var startView: some View {
        Form {
            if !missingPermissions.isEmpty {
                Section {
                    PermissionRows(kinds: missingPermissions)
                } header: {
                    Text("Permissions for Sharing the Mac's Screen")
                }
            }

            modeSection(
                slot: .forward,
                icon: "iphone.gen3.radiowaves.left.and.right",
                title: String(localized: "Phone Screen on Mac"),
                subtitle: String(localized: "Show the phone's screen on your Mac."),
                action: { start() }
            ) {
                Picker("Resolution", selection: scaleBinding(.forward, choices: [1.0, 0.75, 0.5])) {
                    Text("Full").tag(1.0)
                    Text("75%").tag(0.75)
                    Text("50%").tag(0.5)
                }
            }

            modeSection(
                slot: .reverseMirror,
                icon: "macbook.and.iphone",
                title: String(localized: "Mac Screen on Phone"),
                subtitle: String(localized: "Mirror this Mac's main screen."),
                needsScreenRecording: true,
                action: { startReverse(mode: 0) }
            ) {
                EmptyView()
            }

            modeSection(
                slot: .reverseVirtual,
                icon: "rectangle.portrait.on.rectangle.portrait.angled",
                title: String(localized: "Phone as Second Display"),
                subtitle: String(localized: "An extra desktop shaped to the phone's screen."),
                needsScreenRecording: true,
                action: { startReverse(mode: 1) }
            ) {
                // Named as in System Settings › Displays.
                Picker("Interface Size", selection: scaleBinding(.reverseVirtual, choices: [0.8, 1.0, 1.4])) {
                    Text("Larger Text").tag(0.8)
                    Text("Default").tag(1.0)
                    Text("More Space").tag(1.4)
                }
            }
        }
        .formStyle(.grouped)
        .background(WindowAccessor { [host] window in host.window = window })
        .task { await PermissionCenter.shared.watch(in: host) }
    }

    /// What the phone still cannot do with this Mac's screen.
    private var missingPermissions: [PermissionRows.Kind] {
        let center = PermissionCenter.shared
        var kinds: [PermissionRows.Kind] = []
        if center.screenRecording == .missing || center.screenRecording == .needsRelaunch { kinds.append(.screenRecording) }
        if center.control == .missing || center.control == .limited { kinds.append(.control) }
        return kinds
    }

    /// One mode: icon, name and a line of explanation with Start on the
    /// right, its own settings below, the encoder's under "Advanced".
    private func modeSection<Settings: View>(
        slot: MirrorSlot,
        icon: String,
        title: String,
        subtitle: String,
        needsScreenRecording: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder settings: () -> Settings
    ) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).foregroundStyle(.secondary)
                }
                Spacer()
                if mirrorService.reverseSlot == slot {
                    Button("Stop") { mirrorService.endReverseMirror() }
                        .help("Stop sharing")
                } else {
                    Button("Start", action: action)
                        .buttonStyle(.borderedProminent)
                        // The phone shows one of the Mac's two modes at a time.
                        .disabled(needsScreenRecording && (missingPermissions.contains(.screenRecording) || mirrorService.isReverseStreaming))
                }
            }
            .padding(.vertical, 4)
            settings()
            // The encoder's settings as System Settings groups related
            // options: a "Heading:" row with the options indented below it.
            Text("Advanced:")
            Picker(selection: fpsBinding(slot)) {
                Text("30").tag(30)
                Text("60").tag(60)
                // The Mac side captures at 60 Hz at most (the virtual
                // display runs at 60 Hz), so only the phone's screen can
                // be sent faster.
                if slot == .forward { Text("120").tag(120) }
            } label: {
                Text("Frame rate").padding(.leading, Self.subIndent)
            }
            Picker(selection: bitrateBinding(slot)) {
                Text("Automatic").tag(0)
                Text("8 Mb/s").tag(8_000_000)
                Text("12 Mb/s").tag(12_000_000)
                Text("20 Mb/s").tag(20_000_000)
                Text("30 Mb/s").tag(30_000_000)
                Text("40 Mb/s").tag(40_000_000)
            } label: {
                Text("Bitrate").padding(.leading, Self.subIndent)
            }
            Toggle(isOn: hevcBinding(slot)) {
                Text("HEVC (H.265) codec").padding(.leading, Self.subIndent)
            }
        }
    }

    // MARK: - Per-slot quality bindings

    private func fpsBinding(_ slot: MirrorSlot) -> Binding<Int> {
        Binding(
            get: { mirrorService.quality(slot).fps },
            set: { var q = mirrorService.quality(slot); q.fps = $0; mirrorService.setQuality(slot, q) }
        )
    }
    /// 0 = Auto; otherwise the manual bitrate in bps.
    private func bitrateBinding(_ slot: MirrorSlot) -> Binding<Int> {
        Binding(
            get: { let q = mirrorService.quality(slot); return q.bitrateAuto ? 0 : q.bitrateBps },
            set: { newVal in
                var q = mirrorService.quality(slot)
                if newVal == 0 { q.bitrateAuto = true }
                else { q.bitrateAuto = false; q.bitrateBps = newVal }
                mirrorService.setQuality(slot, q)
            }
        )
    }
    /// Snaps the stored scale to the nearest picker value, so a value that was
    /// not written by this picker (an older build, a hand-edited default)
    /// still selects a segment.
    private func scaleBinding(_ slot: MirrorSlot, choices: [Double]) -> Binding<Double> {
        Binding(
            get: {
                let stored = mirrorService.quality(slot).resolutionScale
                return choices.min { abs($0 - stored) < abs($1 - stored) } ?? stored
            },
            set: { var q = mirrorService.quality(slot); q.resolutionScale = $0; mirrorService.setQuality(slot, q) }
        )
    }
    private func hevcBinding(_ slot: MirrorSlot) -> Binding<Bool> {
        Binding(
            get: { mirrorService.quality(slot).useHEVC },
            set: { var q = mirrorService.quality(slot); q.useHEVC = $0; mirrorService.setQuality(slot, q) }
        )
    }

    // MARK: - Actions

    private func start() {
        guard let token = connectionService.currentPairingTokenString() else { return }
        Task { try? await connectionService.broadcast(.mirrorStartRequest(token: token)) }
    }

    private func startReverse(mode: Int) {
        guard let token = connectionService.currentPairingTokenString() else { return }
        Task { try? await connectionService.broadcast(.reverseMirrorStart(token: token, mode: mode)) }
    }
}
