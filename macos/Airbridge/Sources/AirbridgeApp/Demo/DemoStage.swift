#if DEBUG
import AppKit
import SwiftUI
import BatteryWidgetUI

/// The desktop behind the screenshots of things that never appear on their
/// own: the island, the menu and the widget. A window with a wallpaper, a
/// menu bar and the notch goes under them for a moment, so they are captured
/// the way they look on a Mac. Demo mode only:
///
///     swift scripts/snap.swift stage:island-sending
///
/// Each capture holds the app's own windows only, so nothing of the real
/// desktop can get into it.
@MainActor
enum DemoStage {
    /// The scene's height, and its width around the notch.
    private static let islandSize = CGSize(width: 640, height: 290)

    static func capture(_ scene: String) async {
        guard DemoMode.isEnabled, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        switch scene {
        case "wallpaper":
            let stage = window(DemoWallpaper(), size: CGSize(width: 1280, height: 800), screen: screen)
            await shoot([stage], name: scene)
        case "desktop":
            // The Mac as the phone shows it: the main window on the wallpaper.
            let stage = window(DemoDesktop(notch: nil, app: "AirBridge", menus: ["File", "Edit", "View", "Window", "Help"]), size: CGSize(width: 1280, height: 800), screen: screen, level: .normal)
            guard let main = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
            main.setFrameOrigin(CGPoint(x: stage.frame.midX - main.frame.width / 2, y: stage.frame.midY - main.frame.height / 2 - 14))
            main.makeKeyAndOrderFront(nil)
            await shoot([main, stage], name: scene)
        case "menu":
            guard let panel = DebugSnapshot.menuPanel() else { return }
            let stage = window(DemoDesktop(notch: nil, app: nil, showsAirBridge: true), size: CGSize(width: 460, height: panel.frame.height + 74), screen: screen)
            panel.setFrameOrigin(CGPoint(x: stage.frame.midX - panel.frame.width / 2 + 8, y: stage.frame.maxY - 36 - panel.frame.height))
            panel.level = NSWindow.Level(rawValue: stage.level.rawValue + 1)
            panel.orderFrontRegardless()
            await shoot([panel, stage], name: scene)
            panel.orderOut(nil)
        case "widget":
            let stage = window(DemoWidgets(), size: CGSize(width: 640, height: 260), screen: screen)
            await shoot([stage], name: scene)
        case let island where island.hasPrefix("island-"):
            await captureIsland(String(island.dropFirst(7)), name: island, screen: screen)
        default:
            break
        }
    }

    private static func captureIsland(_ kind: String, name: String, screen: NSScreen) async {
        let notch = CGSize(width: screen.frame.width - (screen.auxiliaryTopLeftArea?.width ?? 0) - (screen.auxiliaryTopRightArea?.width ?? 0),
                           height: screen.safeAreaInsets.top)
        let stage = window(DemoDesktop(notch: notch, menus: [], showsClock: false), size: islandSize, screen: screen)
        let popup = TransferPopup.shared
        switch kind {
        case "clipboard": popup.showShelf(on: screen, tab: .clipboard)
        case "shelf":
            ShelfStore.shared.clear()
            ShelfStore.shared.add(sampleFiles())
            popup.showShelf(on: screen, tab: .files)
        case "sending": DebugSnapshot.islandDemo?()
        default:
            if let scenario = IslandPreview(rawValue: kind) {
                popup.preview(scenario)
            } else {
                // The states with no preview in Settings: "island-packing", "island-not-connected".
                IslandDebugRecorder.simulate?(kind)
            }
        }
        if let panel = popup.debugPanel {
            stage.level = NSWindow.Level(rawValue: panel.level.rawValue - 1)
            stage.orderFrontRegardless()
            panel.orderFrontRegardless()
            await shoot([panel, stage], name: name, wait: 1600)
        }
        popup.closeShelf()
        ShelfStore.shared.clear()
        // A simulated state would stay for the next picture.
        if IslandPreview(rawValue: kind) == nil { IslandDebugRecorder.simulate?("reset") }
        popup.hide(delay: 0, force: true)
        try? await Task.sleep(for: .milliseconds(700))
    }

    // MARK: - Windows

    /// Top centre, where the notch is.
    private static func window(_ content: some View, size: CGSize, screen: NSScreen, level: NSWindow.Level = .statusBar) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.level = DebugSnapshot.isBackstage ? NSWindow.Level(rawValue: DebugSnapshot.backstageLevel.rawValue - 1) : level
        window.contentView = NSHostingView(rootView: content.frame(width: size.width, height: size.height).ignoresSafeArea())
        window.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height), display: true)
        window.orderFrontRegardless()
        return window
    }

    /// Captures the windows, front to back, cut to the last one, and takes it away.
    private static func shoot(_ windows: [NSWindow], name: String, wait: Int = 900) async {
        guard let stage = windows.last else { return }
        try? await Task.sleep(for: .milliseconds(wait))
        if let image = DebugSnapshot.ownWindowsImage(windows, in: stage.frame) {
            let url = DebugSnapshot.directory.appendingPathComponent("stage-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        } else {
            Diag.log("Snapshot", "stage capture of \(name) failed")
        }
        stage.orderOut(nil)
    }

    /// Generated files for the shelf, so it shows real thumbnails.
    private static func sampleFiles() -> [URL] {
        let folder = DemoMode.scratchDirectory.appendingPathComponent("shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pictures: [(String, UInt64, DemoImages.Scene, Int)] = [
            ("Lisbon Sunset.jpg", 13, .sea, 1), ("Alpine Lake.jpg", 28, .lake, 2), ("Dunes.jpg", 41, .dunes, 6),
        ]
        return pictures.map { name, seed, scene, palette in
            let url = folder.appendingPathComponent(name)
            try? DemoImages.jpeg(width: 1600, height: 1200, seed: seed, scene: scene, palette: palette)?.write(to: url)
            return url
        }
    }
}

/// Soft colour fields in the hues of the demo Mac's wallpaper on the phone.
struct DemoWallpaper: View {
    var body: some View {
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.55, 0.5], [1, 0.4], [0, 1], [0.45, 1], [1, 1]],
            colors: [
                Color(red: 0.12, green: 0.20, blue: 0.52), Color(red: 0.24, green: 0.35, blue: 0.86), Color(red: 0.45, green: 0.32, blue: 0.80),
                Color(red: 0.22, green: 0.42, blue: 0.93), Color(red: 0.62, green: 0.42, blue: 0.93), Color(red: 0.94, green: 0.46, blue: 0.70),
                Color(red: 0.52, green: 0.36, blue: 0.86), Color(red: 0.97, green: 0.52, blue: 0.58), Color(red: 1.00, green: 0.72, blue: 0.45),
            ])
    }
}

/// The wallpaper with a menu bar on top, and the notch in it.
private struct DemoDesktop: View {
    /// The real time: the clipboard history shows times of day next to it.
    private static let clock: String = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d  h:mm a"
        return formatter.string(from: Date())
    }()

    let notch: CGSize?
    /// The app named in the menu bar; without one only the right side shows.
    var app: String? = "Finder"
    var menus = ["File", "Edit", "View", "Go"]
    /// Left out where the island needs the room.
    var showsClock = true
    /// AirBridge's own icon, with its menu open.
    var showsAirBridge = false

    var body: some View {
        ZStack(alignment: .top) {
            DemoWallpaper()
            HStack(spacing: 18) {
                if let app {
                    Image(systemName: "apple.logo").font(.system(size: 15))
                    Text(app).fontWeight(.bold)
                    ForEach(menus, id: \.self) { Text($0) }
                }
                Spacer()
                if showsAirBridge {
                    Image(systemName: "macbook.and.iphone")
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(.white.opacity(0.25), in: Capsule())
                        .padding(.trailing, -8)
                }
                Image(systemName: "battery.75percent").font(.system(size: 17))
                Image(systemName: "wifi")
                Image(systemName: "switch.2")
                if showsClock { Text(Self.clock).monospacedDigit() }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: notch?.height ?? 30)
            if let notch {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10, style: .continuous)
                    .fill(.black)
                    .frame(width: notch.width, height: notch.height)
            }
        }
    }
}

/// Both sizes of the battery widget on the desktop, drawn with the widget's own view.
private struct DemoWidgets: View {
    private let devices = [
        BatteryDevice(id: "phone", name: DemoPhone.deviceName, kind: .phone, percent: 82),
        BatteryDevice(id: "watch", name: "Pixel Watch 4", kind: .watch, percent: 64),
        BatteryDevice(id: "buds", name: "Pixel Buds Pro 2", kind: .headphones, percent: 90),
        BatteryDevice(id: "pad", name: "Wireless Controller", kind: .gamepad, percent: 15),
    ]

    var body: some View {
        ZStack {
            DemoWallpaper()
            HStack(spacing: 24) {
                widget(BatteryWidgetView(devices: Array(devices.prefix(2)), isWide: false, polish: false), width: 164)
                widget(BatteryWidgetView(devices: devices, isWide: true, polish: false), width: 344)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func widget(_ content: some View, width: CGFloat) -> some View {
        content
            .padding(16)
            .frame(width: width, height: 164)
            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}
#endif
