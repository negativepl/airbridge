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
        // Alerts and other windows opened later stay there too: the normal
        // level means backstage in this copy.
        if let method = class_getInstanceMethod(NSWindow.self, #selector(setter: NSWindow.level)) {
            typealias SetLevel = @convention(c) (NSWindow, Selector, Int) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: SetLevel.self)
            let backstage: @convention(block) (NSWindow, Int) -> Void = { window, level in
                let isNormal = level == NSWindow.Level.normal.rawValue
                original(window, #selector(setter: NSWindow.level), isNormal ? backstageLevel.rawValue : level)
            }
            method_setImplementation(method, imp_implementationWithBlock(backstage))
        }
        Task { @MainActor in
            while mainWindowEvenHidden() == nil { try? await Task.sleep(for: .milliseconds(20)) }
            // Not `canBecomeMain`: no hidden window can.
            for window in NSApp.windows where window.styleMask.contains(.titled) {
                window.level = backstageLevel
                window.ignoresMouseEvents = true
                window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
            }
            NSApp.unhideWithoutActivation()
            // Ordered while the app is still hidden, the window stays away.
            while NSApp.isHidden { try? await Task.sleep(for: .milliseconds(20)) }
            mainWindowEvenHidden()?.orderFrontRegardless()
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
            guard let main = mainWindow() else { return }
            let name = String(target.dropFirst(5))
            // A demo alert is drawn on a glass window of its own, so it is
            // captured together with the window it covers.
            if DemoMode.isEnabled, let sheet = main.attachedSheet {
                let glass = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("GlassEffect") }
                guard let image = ownWindowsImage([sheet] + glass + [main], in: main.frame) else { return }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: directory.appendingPathComponent("\(name).png"))
                return
            }
            await capture(main.attachedSheet ?? main, name: name)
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
        // "key:<name>:<command|shift|none>": a key press in the main window; the names are in press().
        if target.hasPrefix("key:") {
            let parts = target.split(separator: ":").map(String.init)
            if parts.count == 3 { press(parts[1], modifiers: parts[2] == "command" ? .command : parts[2] == "shift" ? .shift : []) }
            return
        }
        // "click:<x>x<y>:<count>:<command|shift|none>": a click in the main window.
        if target.hasPrefix("click:") {
            let parts = target.split(separator: ":").map(String.init)
            let point = parts.count == 4 ? parts[1].split(separator: "x").compactMap { Double($0) } : []
            guard point.count == 2, let count = Int(parts[2]) else { return }
            click(CGPoint(x: point[0], y: point[1]), count: count,
                  modifiers: parts[3] == "command" ? .command : parts[3] == "shift" ? .shift : [])
            return
        }
        // "ax:<name>": what VoiceOver finds in the main window, as text.
        if target.hasPrefix("ax:") {
            var lines: [String] = []
            // SwiftUI's elements answer the accessibility methods without
            // declaring the protocol, so they are asked by name.
            func ask(_ element: NSObject, _ name: String) -> Any? {
                element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
            }
            func walk(_ element: NSObject, _ depth: Int) {
                guard depth < 60 else { return }
                let actions = (ask(element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction])?.map { $0.name } ?? []
                lines.append(String(repeating: " ", count: depth) + [
                    ask(element, "accessibilityRole") as? String, ask(element, "accessibilityLabel") as? String,
                    ask(element, "accessibilityValue").map { "\($0)" },
                    ask(element, "isAccessibilitySelected") as? Bool == true ? "SELECTED" : nil, actions.isEmpty ? nil : "actions=\(actions)",
                ].compactMap { $0 }.joined(separator: " | "))
                (ask(element, "accessibilityChildren") as? [NSObject])?.forEach { walk($0, depth + 1) }
            }
            // SwiftUI builds its elements only once an assistive app has asked.
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            try? await Task.sleep(for: .milliseconds(300))
            if let window = mainWindow() {
                lines.append("first responder: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
                walk(window, 0)
            }
            try? lines.joined(separator: "\n").write(to: directory.appendingPathComponent("\(target.dropFirst(3)).txt"), atomically: true, encoding: .utf8)
            return
        }
        // "menubar:<name>": the app's own menu, first submenu, as text.
        if target.hasPrefix("menubar:") {
            let items = NSApp.mainMenu?.items.first?.submenu?.items ?? []
            try? items.map { "\($0.title) | \($0.keyEquivalent) | \($0.isEnabled)" }.joined(separator: "\n")
                .write(to: directory.appendingPathComponent("\(target.dropFirst(8)).txt"), atomically: true, encoding: .utf8)
            return
        }
        // "alert:<n>": presses the n-th button of the open alert.
        if target.hasPrefix("alert:"), let n = Int(target.dropFirst(6)) {
            func buttons(_ view: NSView) -> [NSButton] {
                (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
            }
            let all = mainWindow()?.attachedSheet?.contentView.map(buttons)?.filter { !$0.isHidden && !$0.title.isEmpty } ?? []
            Diag.log("Snapshot", "alert buttons: \(all.map(\.title))")
            if all.indices.contains(n) { all[n].performClick(nil) }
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

    /// A backstage window is never key, and macOS keeps a plain click on such
    /// a window (⌘-clicks go through) and has no target for menu commands.
    /// From the first click or key press on it says it is key.
    private static let actsAsKeyWindow: Void = {
        guard isBackstage else { return }
        let always: @convention(block) (AnyObject) -> Bool = { _ in true }
        let front: @convention(block) (AnyObject) -> NSWindow? = { _ in
            MainActor.assumeIsolated { mainWindow().map { $0.attachedSheet ?? $0 } }
        }
        // A key nothing takes makes macOS beep, and nobody sees why: log it.
        let quiet: @convention(block) (AnyObject, Selector) -> Void = { _, selector in
            Diag.log("Snapshot", "nothing took \(NSStringFromSelector(selector))")
        }
        for type in [NSResponder.self, NSWindow.self] {
            guard let method = class_getInstanceMethod(type, #selector(NSResponder.noResponder(for:))) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(quiet))
        }
        for name in ["isKeyWindow", "isMainWindow"] {
            guard let method = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(always))
        }
        if let method = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)) {
            method_setImplementation(method, imp_implementationWithBlock(always))
        }
        for name in ["keyWindow", "mainWindow"] {
            guard let method = class_getInstanceMethod(NSApplication.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(front))
        }
    }()

    /// Clicks the main window's content at a point counted from its top left.
    static func click(_ point: CGPoint, count: Int, modifiers: NSEvent.ModifierFlags) {
        actsAsKeyWindow
        guard let window = mainWindow(), let height = window.contentView?.frame.height else { return }
        if isBackstage {
            // The first click on a window that is not in front belongs to it, not to its content.
            let always: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
            var view = window.contentView?.hitTest(CGPoint(x: point.x, y: height - point.y))
            while let current = view {
                if let method = class_getInstanceMethod(type(of: current), #selector(NSView.acceptsFirstMouse(for:))) {
                    method_setImplementation(method, imp_implementationWithBlock(always))
                }
                view = current.superview
            }
        }
        for clickCount in 1...max(count, 1) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: point.x, y: height - point.y), modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseDown ? 1 : 0) else { return }
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    private static func press(_ key: String, modifiers: NSEvent.ModifierFlags) {
        let keys: [String: (String, UInt16)] = ["a": ("a", 0), "escape": ("\u{1b}", 53), "delete": ("\u{7f}", 51), "return": ("\r", 36), "minus": ("-", 27), "r": ("r", 15), "comma": (",", 43), "space": (" ", 49),
                                                "up": ("\u{f700}", 126), "down": ("\u{f701}", 125), "left": ("\u{f702}", 123), "right": ("\u{f703}", 124)]
        actsAsKeyWindow
        guard let window = mainWindow().map({ $0.attachedSheet ?? $0 }), let (characters, code) = keys[key],
              let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        // Through the app's queue, as a real press: handed straight to the
        // window it skips SwiftUI's keyboard shortcuts.
        NSApp.postEvent(event, atStart: false)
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

