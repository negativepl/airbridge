#if DEBUG
import AppKit
import Synchronization
import ScreenCaptureKit
import CoreImage
import QuartzCore

/// Debug-only recording of the strip under the notch (the island and the
/// peek live in their own panels, so DebugSnapshot's window capture misses
/// them). Driven from the shell, under the app's own screen recording grant:
///
///     swift scripts/island.swift rec:<name>:<ms>      # top centre, 60 fps
///     swift scripts/island.swift add:/path/to/file    # put a file on the shelf
///     swift scripts/island.swift open | open:clip     # open the shelf (files / clipboard)
///     swift scripts/island.swift close | toggle       # put the island away / the shortcut
///     swift scripts/island.swift basket:x:y           # the shake basket at a point (top-left)
///     swift scripts/island.swift sim:transfer|sim:failed   # fake island states
///     swift scripts/island.swift sim:offer1|offer2|accept|reject|tick1|tick2|arrive1|arrive2   # the real receive paths
///     swift scripts/island.swift sim:idle|offline|offer:<name>|batch|waiting|capture|headphones|ringing|call|reset   # still states
///     swift scripts/island.swift receipt              # a clipboard receipt, pasteboard untouched
///     swift scripts/island.swift state:<label>        # what the island shows, to stderr
///     swift scripts/island.swift clip:phone:<text>    # a history entry as if from the phone
///     swift scripts/island.swift mouse:glide:x1:y1:x2:y2:ms   # top-left points
///     swift scripts/island.swift mouse:click:x:y
///     swift scripts/island.swift mouse:scroll:x:y:dy  # dy < 0 scrolls down
///     swift scripts/island.swift mouse:drag:x1:y1:x2:y2:ms:holdms
///     swift scripts/island.swift source:/path/to/file # a draggable file at (300, 500)
///
/// Mouse events are posted by the app (it holds Accessibility; a terminal
/// usually does not).
///
/// Frames: /tmp/airbridge-snap/island-<name>/f000.png … + frames.txt (ms).
@MainActor
enum IslandDebugRecorder {
    static let requestName = Notification.Name("com.airbridge.debug.island")

    /// Set by the app (it owns FileTransferService): runs `debugSimulate`.
    static var simulate: ((String) -> Void)?

    static func start() {
        DistributedNotificationCenter.default().addObserver(forName: requestName, object: nil, queue: .main) { note in
            let argument = note.object as? String ?? ""
            Task { @MainActor in await handle(argument) }
        }
    }

    private static func handle(_ argument: String) async {
        if argument.hasPrefix("add:") {
            ShelfStore.shared.add([URL(fileURLWithPath: String(argument.dropFirst(4)))])
        } else if argument == "open" {
            TransferPopup.shared.showShelf(on: NSScreen.main, tab: .files)
        } else if argument == "open:clip" {
            TransferPopup.shared.showShelf(on: NSScreen.main, tab: .clipboard)
        } else if argument.hasPrefix("basket:") {
            // basket:x:y, top-left points like the mouse commands.
            let parts = argument.split(separator: ":").dropFirst().compactMap { Double($0) }
            guard parts.count == 2, let screen = NSScreen.screens.first else { return }
            IslandBasket.shared.show(at: CGPoint(x: parts[0], y: screen.frame.maxY - parts[1]))
        } else if argument == "basket-off" {
            IslandBasket.shared.hide()
        } else if argument == "send" {
            TransferPopup.shared.debugSendShelf()
        } else if argument.hasPrefix("sim:") {
            simulate?(String(argument.dropFirst(4)))
        } else if argument.hasPrefix("clip:phone:") {
            ClipboardHistory.shared.record(.text(String(argument.dropFirst(11))), origin: .phone)
        } else if argument == "close" {
            TransferPopup.shared.closeShelf()
        } else if argument == "toggle" {
            TransferPopup.shared.toggle()
        } else if argument == "receipt" {
            TransferPopup.shared.debugReceipt()
        } else if argument.hasPrefix("state:") {
            FileHandle.standardError.write(Data("STATE \(argument.dropFirst(6)) = \(TransferPopup.shared.debugState), key: \(NSApp.keyWindow?.identifier?.rawValue ?? "other")\n".utf8))
        } else if argument.hasPrefix("preview:") {
            // preview:<IslandPreview>, as the Show button in Settings.
            if let scenario = IslandPreview(rawValue: String(argument.dropFirst(8))) { TransferPopup.shared.preview(scenario) }
        } else if argument.hasPrefix("press:") {
            // press:<right>:<bottom>: a click on the island that many points from
            // its corner, without moving the pointer.
            let n = argument.split(separator: ":").dropFirst().compactMap { Double($0) }
            guard n.count == 2, let panel = TransferPopup.shared.debugPanel else { return }
            let point = CGPoint(x: panel.frame.width / 2 + IslandSettings.shared.width / 2 - n[0], y: panel.frame.height - n[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                panel.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(60))
            }
        } else if argument.hasPrefix("look:") {
            // look:<width>:<glass|darkGlass|black>
            let parts = argument.split(separator: ":").map(String.init)
            guard parts.count == 3, let width = Double(parts[1]) else { return }
            IslandSettings.shared.width = width
            IslandSettings.shared.background = .init(rawValue: parts[2]) ?? .glass
            TransferPopup.shared.settingsChanged(showing: .incomingFile)
        } else if argument == "clear" {
            ShelfStore.shared.clear()
        } else if argument.hasPrefix("mouse:") {
            await mouse(argument.split(separator: ":").dropFirst().map(String.init))
        } else if argument.hasPrefix("source:") {
            showDragSource(URL(fileURLWithPath: String(argument.dropFirst(7))))
        } else if argument == "source-off" {
            dragSource?.orderOut(nil)
            dragSource = nil
        } else if argument.hasPrefix("rec:") {
            let parts = argument.split(separator: ":").map(String.init)
            guard parts.count == 3, let ms = Int(parts[2]) else { return }
            await record(name: parts[1], milliseconds: ms)
        }
    }

    private static var dragSource: NSPanel?

    private static func post(_ type: CGEventType, _ point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    private static func glide(_ type: CGEventType, from a: CGPoint, to b: CGPoint, ms: Double) async {
        let steps = max(Int(ms / 8), 1)
        for i in 0...steps {
            let f = Double(i) / Double(steps)
            post(type, CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    private static func mouse(_ parts: [String]) async {
        guard let kind = parts.first else { return }
        let n = parts.dropFirst().compactMap(Double.init)
        switch kind {
        case "glide" where n.count == 5:
            await glide(.mouseMoved, from: CGPoint(x: n[0], y: n[1]), to: CGPoint(x: n[2], y: n[3]), ms: n[4])
        case "scroll" where n.count == 3:
            post(.mouseMoved, CGPoint(x: n[0], y: n[1]))
            for _ in 0..<10 {
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(n[2] / 10), wheel2: 0, wheel3: 0)?
                    .post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(16))
            }
                case "click" where n.count == 2:
            let p = CGPoint(x: n[0], y: n[1])
            post(.leftMouseDown, p)
            try? await Task.sleep(for: .milliseconds(60))
            post(.leftMouseUp, p)
        case "drag" where n.count == 6:
            let a = CGPoint(x: n[0], y: n[1]), b = CGPoint(x: n[2], y: n[3])
            let lift = CGPoint(x: a.x + 24, y: a.y - 24)
            post(.leftMouseDown, a)
            try? await Task.sleep(for: .milliseconds(150))
            await glide(.leftMouseDragged, from: a, to: lift, ms: 150)
            await glide(.leftMouseDragged, from: lift, to: b, ms: n[4])
            try? await Task.sleep(for: .milliseconds(Int(n[5])))
            post(.leftMouseUp, b)
        default:
            break
        }
    }

    /// A small panel with one file to drag, at (300, 500) top-left points.
    private static func showDragSource(_ url: URL) {
        dragSource?.orderOut(nil)
        guard let screen = NSScreen.main else { return }
        let frame = NSRect(x: 260, y: screen.frame.maxY - 540, width: 80, height: 80)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.contentView = DragSourceView(url: url)
        panel.orderFrontRegardless()
        dragSource = panel
    }

    private static func record(name: String, milliseconds: Int) async {
        let folder = URL(fileURLWithPath: "/tmp/airbridge-snap/island-\(name)")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return }
            let width: CGFloat = 760, height: CGFloat = 330
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: (CGFloat(display.width) - width) / 2, y: 0, width: width, height: height)
            config.width = Int(width * 2)
            config.height = Int(height * 2)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.showsCursor = true
            config.queueDepth = 8
            let recorder = IslandFrameRecorder()
            let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: nil)
            try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
            try await stream.startCapture()
            recorder.markStart()
            try? await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
            try await stream.stopCapture()
            recorder.write(to: folder)
        } catch {
            Diag.log("Island", "record failed: \(error)")
        }
    }
}

private final class DragSourceView: NSView, NSDraggingSource {
    let url: URL
    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSWorkspace.shared.icon(forFile: url.path).draw(in: bounds.insetBy(dx: 8, dy: 8))
    }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: NSWorkspace.shared.icon(forFile: url.path))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

/// Every frame ScreenCaptureKit delivers (only changed frames arrive, so a gap
/// in the times means nothing moved).
private final class IslandFrameRecorder: NSObject, SCStreamOutput, Sendable {
    let queue = DispatchQueue(label: "airbridge.debug.island")
    private struct Recording {
        var frames: [(time: Double, image: CGImage)] = []
        var start: Double = 0
    }
    private let recording = Mutex(Recording())
    private let context = CIContext()

    func markStart() {
        let now = CACurrentMediaTime()
        recording.withLock { $0.start = now }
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
        let (frames, start) = recording.withLock { ($0.frames, $0.start) }
        do {
            var index = ""
            for (i, frame) in frames.enumerated() {
                let name = String(format: "f%03d.png", i)
                try? NSBitmapImageRep(cgImage: frame.image).representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent(name))
                index += "\(name) \(Int((frame.time - start) * 1000)) ms\n"
            }
            try? index.write(to: folder.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
        }
    }
}
#endif

#if DEBUG
/// Logs the main thread's frame pacing for a moment (the island's exit):
/// a display-link tick that comes late means SwiftUI missed a frame.
@MainActor
final class IslandHitchProbe: NSObject {
    private static var current: IslandHitchProbe?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var intervals: [Double] = []
    private let label: String

    private init(label: String) { self.label = label }

    static func run(on view: NSView?, label: String, seconds: Double = 0.5) {
        guard let view else { return }
        let probe = IslandHitchProbe(label: label)
        let link = view.displayLink(target: probe, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        probe.link = link
        current = probe
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { probe.finish() }
    }

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 { intervals.append((link.timestamp - last) * 1000) }
        last = link.timestamp
    }

    private func finish() {
        link?.invalidate()
        let frame = intervals.min() ?? 0
        let late = intervals.filter { $0 > frame * 1.5 }
        Diag.log("Hitch", "\(label): \(intervals.count) frames @\(String(format: "%.1f", frame)) ms, late \(late.count): \(late.map { String(format: "%.0f", $0) }.joined(separator: ","))")
        Self.current = nil
    }
}
#endif
