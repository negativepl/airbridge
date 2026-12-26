#if DEBUG
import AppKit
import Synchronization
import ScreenCaptureKit
import SwiftUI
import CoreImage
import QuartzCore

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

    /// A demo copy works behind the desktop picture: checking the interface
    /// must never take the screen or the keyboard from whoever is working on
    /// this Mac. `-AirbridgeDemoFront YES` shows it as a normal app, for
    /// screenshots that need an active window. Start it with `open -g -j -n`,
    /// hidden, so it does not flash before the window is moved.
    static let isBackstage = DemoMode.isEnabled && !UserDefaults.standard.bool(forKey: "AirbridgeDemoFront")

    /// Behind the desktop picture.
    static let backstageLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)

    private static func goBackstage() {
        NSApp.setActivationPolicy(.prohibited)
        // Drawn in the colors of the window in use, though it never is.
        let always: @convention(block) (AnyObject) -> Bool = { _ in true }
        for name in ["hasKeyAppearance", "_hasKeyAppearance", "hasMainAppearance", "_hasMainAppearance", "_hasActiveAppearance", "_hasActiveControls"] {
            guard let method = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(always))
        }
        Task { @MainActor in
            while mainWindowEvenHidden() == nil { try? await Task.sleep(for: .milliseconds(20)) }
            for window in NSApp.windows where window.canBecomeMain {
                window.level = backstageLevel
                window.ignoresMouseEvents = true
                window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
            }
            NSApp.unhideWithoutActivation()
            mainWindowEvenHidden()?.orderBack(nil)
        }
    }

    private static func mainWindowEvenHidden() -> NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    /// In front and key, so the window is drawn active; a backstage copy stays put.
    private static func showMainWindow() {
        guard !isBackstage else { return }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow()?.makeKeyAndOrderFront(nil)
    }

    static func start() {
        if isBackstage { goBackstage() }
        DistributedNotificationCenter.default().addObserver(
            forName: requestName, object: nil, queue: .main
        ) { note in
            let target = note.object as? String ?? "home"
            Diag.log("Snapshot", "request \(target)")
            Task { @MainActor in await handle(target) }
        }
    }

    private static func handle(_ target: String) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if target == "menu" {
            await captureMenu()
            return
        }
        // "stage:<scene>": the island or the widget on a demo desktop.
        if target.hasPrefix("stage:") {
            await DemoStage.capture(String(target.dropFirst(6)))
            return
        }
        // "island": the island under the notch with a transfer in progress.
        if target == "island" {
            islandDemo?()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if let panel = TransferPopup.shared.debugPanel { await capture(panel, name: "island") }
            return
        }
        // "island-clipboard": the island's clipboard history.
        if target == "island-clipboard" {
            TransferPopup.shared.showShelf(on: NSScreen.main, tab: .clipboard)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if let panel = TransferPopup.shared.debugPanel { await capture(panel, name: "island-clipboard") }
            TransferPopup.shared.closeShelf()
            return
        }
        // "shot:<name>": the main window as it is, or its open sheet.
        if target.hasPrefix("shot:") {
            showMainWindow()
            try? await Task.sleep(nanoseconds: 400_000_000)
            if let main = mainWindow() { await capture(main.attachedSheet ?? main, name: String(target.dropFirst(5))) }
            return
        }
        // "popover:<name>": the popover open over the main window.
        if target.hasPrefix("popover:") {
            if let popover = mainWindow()?.childWindows?.last(where: \.isVisible) {
                await capture(popover, name: String(target.dropFirst(8)))
            }
            return
        }
        // "appearance:dark" or "appearance:light".
        if target.hasPrefix("appearance:") {
            NSApp.appearance = NSAppearance(named: target.hasSuffix("dark") ? .darkAqua : .aqua)
            return
        }
        // "size:<width>x<height>": resizes the main window.
        if target.hasPrefix("size:") {
            let size = target.dropFirst(5).split(separator: "x").compactMap { Double($0) }
            if size.count == 2 { mainWindow()?.setContentSize(NSSize(width: size[0], height: size[1])) }
            return
        }
        // "scroll:<0…1>": scrolls the main window's tallest scroll view.
        if target.hasPrefix("scroll:"), let fraction = Double(target.dropFirst(7)) {
            func scrollViews(_ view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
            }
            let all = mainWindow()?.contentView.map(scrollViews) ?? []
            guard let scroll = all.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }),
                  let document = scroll.documentView else { return }
            let y = (document.frame.height - scroll.contentView.bounds.height) * fraction
            scroll.contentView.scroll(to: CGPoint(x: 0, y: document.isFlipped ? y : document.frame.height - y))
            scroll.reflectScrolledClipView(scroll.contentView)
            return
        }
        // "action:gallery-open" — runs a debug action without capturing.
        if target.hasPrefix("action:") {
            NotificationCenter.default.post(name: .airbridgeDebugAction, object: String(target.dropFirst(7)))
            return
        }
        // "rec:<name>:<action>:<ms>" — records the main window at 60 fps while
        // the action runs: /tmp/airbridge-snap/rec-<name>/f000.png …
        if target.hasPrefix("rec:") {
            let parts = target.split(separator: ":").map(String.init)
            guard parts.count == 4, let ms = Int(parts[3]) else { return }
            await record(name: parts[1], action: parts[2], milliseconds: ms)
            return
        }
        NotificationCenter.default.post(name: .airbridgeSelectTab, object: target)
        showMainWindow()
        try? await Task.sleep(nanoseconds: 700_000_000)
        if let main = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }) {
            await capture(main, name: target)
        }
    }

    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    private static func record(name: String, action: String, milliseconds: Int) async {
        showMainWindow()
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard let window = mainWindow() else {
            Diag.log("Snapshot", "record \(name): no main window (" + NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") visible=\($0.isVisible)" }.joined(separator: ", ") + ")")
            return
        }
        let folder = directory.appendingPathComponent("rec-\(name)")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return }
            let config = SCStreamConfiguration()
            config.width = Int(scWindow.frame.width)
            config.height = Int(scWindow.frame.height)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.showsCursor = false
            config.queueDepth = 8
            let recorder = FrameRecorder()
            let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: scWindow), configuration: config, delegate: nil)
            try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
            try await stream.startCapture()
            try? await Task.sleep(nanoseconds: 200_000_000)
            recorder.mark("action")
            NotificationCenter.default.post(name: .airbridgeDebugAction, object: action)
            try? await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
            try await stream.stopCapture()
            recorder.write(to: folder)
        } catch {
            Diag.log("Snapshot", "record failed: \(error)")
        }
    }

    /// Puts a transfer on the island; provided by the app (it owns the services).
    static var islandDemo: (() -> Void)?

    /// The menu bar extra's own view, provided by the app (it owns the services).
    static var menuContent: (() -> AnyView)?

    /// A MenuBarExtra window cannot be opened from code, so the same view is
    /// shown in a temporary panel on the menu material, near the status item.
    private static func captureMenu() async {
        guard let panel = menuPanel() else { return }
        panel.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 600_000_000)
        await capture(panel, name: "menu")
        panel.orderOut(nil)
    }

    static func menuPanel() -> NSPanel? {
        guard let menuContent else { return nil }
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
        return panel
    }

    private static func capture(_ window: NSWindow, name: String) async {
        let url = directory.appendingPathComponent("\(name).png")
        // The demo copy has no screen recording grant (ScreenCaptureKit
        // would ask for one); its own windows it may read without one.
        if DemoMode.isEnabled {
            guard let image = ownWindowImage(window) else {
                Diag.log("Snapshot", "own-window capture of \(name) failed")
                return
            }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            return
        }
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
extension DebugSnapshot {
    /// CGWindowListCreateImage, looked up at run time: the SDK no longer
    /// exposes it, but the window server still composites an app's own
    /// window for it (materials and all) without a screen recording grant.
    private typealias WindowImageFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// Several of the app's own windows, front to back, as they look together
    /// in [frame] (screen coordinates).
    static func ownWindowsImage(_ windows: [NSWindow], in frame: NSRect) -> CGImage? {
        typealias ArrayFunction = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let symbol = dlsym(handle, "CGWindowListCreateImageFromArray") else { return nil }
        let create = unsafeBitCast(symbol, to: ArrayFunction.self)
        var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        guard let array = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        let height = NSScreen.screens.first?.frame.height ?? 0
        let rect = CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
        return create(rect, array, 1 << 3)?.takeRetainedValue()
    }

    static func ownWindowImage(_ window: NSWindow) -> CGImage? {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: WindowImageFunction.self)
        let listOption: UInt32 = 1 << 3          // kCGWindowListOptionIncludingWindow
        let imageOptions: UInt32 = (1 << 0) | (1 << 3)   // BoundsIgnoreFraming | BestResolution
        return create(.null, listOption, UInt32(window.windowNumber), imageOptions)?.takeRetainedValue()
    }
}

/// Collects every frame ScreenCaptureKit delivers (only changed frames are
/// delivered, so a gap in the numbering of times means nothing moved).
private final class FrameRecorder: NSObject, SCStreamOutput, Sendable {
    let queue = DispatchQueue(label: "airbridge.debug.recorder")
    private struct Recording {
        var frames: [(time: Double, image: CGImage)] = []
        var marks: [(String, Double)] = []
    }
    private let recording = Mutex(Recording())
    private let context = CIContext()

    func mark(_ label: String) {
        let now = CACurrentMediaTime()
        recording.withLock { $0.marks.append((label, now)) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = sampleBuffer.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let image = context.createCGImage(CIImage(cvPixelBuffer: pixels), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels)))
        else { return }
        let now = CACurrentMediaTime()
        recording.withLock { $0.frames.append((now, image)) }
    }

    func write(to folder: URL) {
        // Drain frames still queued on the stream's output queue first.
        queue.sync {}
        let (frames, marks) = recording.withLock { ($0.frames, $0.marks) }
        do {
            let start = marks.first?.1 ?? frames.first?.time ?? 0
            var index = ""
            for (i, frame) in frames.enumerated() {
                let name = String(format: "f%03d.png", i)
                let rep = NSBitmapImageRep(cgImage: frame.image)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
                index += "\(name) \(Int((frame.time - start) * 1000)) ms\n"
            }
            try? index.write(to: folder.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
        }
    }
}
#endif

