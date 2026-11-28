#if DEBUG
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Debug-only screenshots of the app's own windows, for checking UI changes
/// without granting screen recording to a terminal. Triggered from the shell:
///
///     swift scripts/snap.swift home        # main window on the Home tab
///     swift scripts/snap.swift menu        # the menu bar extra
///
/// Images land in /tmp/airbridge-snap. Captured with ScreenCaptureKit under
/// the app's own screen recording permission (the mirror needs it anyway), so
/// materials and vibrancy look exactly as on screen.
@MainActor
enum DebugSnapshot {
    static let requestName = Notification.Name("com.airbridge.debug.snapshot")
    static let directory = URL(fileURLWithPath: "/tmp/airbridge-snap")

    static func start() {
        DistributedNotificationCenter.default().addObserver(
            forName: requestName, object: nil, queue: .main
        ) { note in
            let target = note.object as? String ?? "home"
            Task { @MainActor in await handle(target) }
        }
    }

    private static func handle(_ target: String) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if target == "menu" {
            await captureMenu()
            return
        }
        NotificationCenter.default.post(name: .airbridgeSelectTab, object: target)
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(nanoseconds: 700_000_000)
        if let main = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }) {
            await capture(main, name: target)
        }
    }

    /// The menu bar extra's own view, provided by the app (it owns the services).
    static var menuContent: (() -> AnyView)?

    /// A MenuBarExtra window cannot be opened from code, so the same view is
    /// shown in a temporary panel on the menu material, near the status item.
    private static func captureMenu() async {
        guard let menuContent else { return }
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        let hosting = NSHostingView(rootView: menuContent())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        let size = hosting.fittingSize
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let panel = NSPanel(contentRect: NSRect(x: screen.maxX - size.width - 20, y: screen.maxY - size.height - 8,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.contentView = effect
        panel.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 600_000_000)
        await capture(panel, name: "menu")
        panel.orderOut(nil)
    }

    private static func capture(_ window: NSWindow, name: String) async {
        let url = directory.appendingPathComponent("\(name).png")
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                Diag.log("Snapshot", "window \(window.windowNumber) not shareable")
                return
            }
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            config.width = Int(scWindow.frame.width * 2)
            config.height = Int(scWindow.frame.height * 2)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            try rep.representation(using: .png, properties: [:])?.write(to: url)
        } catch {
            Diag.log("Snapshot", "capture failed: \(error)")
        }
    }
}
#endif

