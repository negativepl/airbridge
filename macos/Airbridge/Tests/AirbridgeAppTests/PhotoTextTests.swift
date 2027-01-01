import Protocol
import SwiftUI
import VisionKit
import XCTest
@testable import AirbridgeApp

/// Text in an open photo can be selected, and the photo keeps its own keys
/// and clicks everywhere else.
@MainActor
final class PhotoTextTests: XCTestCase {
    private var window: NSWindow?

    override func setUp() async throws {
        try XCTSkipUnless(ImageAnalyzer.isSupported)
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
    }

    /// 1200 × 800, one line of text in the upper half.
    private static func picture(turnedRight: Bool = false) throws -> NSBitmapImageRep {
        let size = turnedRight ? NSSize(width: 800, height: 1200) : NSSize(width: 1200, height: 800)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        if turnedRight {
            let turn = NSAffineTransform()
            turn.translateX(by: 0, yBy: 1200)
            turn.rotate(byDegrees: -90)
            turn.concat()
        }
        ("Hello AirBridge" as NSString).draw(at: NSPoint(x: 150, y: 560),
                                             withAttributes: [.font: NSFont.systemFont(ofSize: 110), .foregroundColor: NSColor.black])
        return rep
    }

    private func image(_ rep: NSBitmapImageRep) throws -> NSImage {
        NSImage(cgImage: try XCTUnwrap(rep.cgImage), size: .zero)
    }

    /// Off every screen: the test must not cover what the user is doing.
    private func offscreenWindow(_ size: NSSize) -> NSWindow {
        let window = KeyWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        self.window = window
        return window
    }

    func testFindsTextAsThePhotoIsTurned() async throws {
        let upright = await PhotoText.analysis(of: try image(Self.picture()), quarterTurns: 0)
        XCTAssertNotNil(upright)
        let turned = await PhotoText.analysis(of: try image(Self.picture(turnedRight: true)), quarterTurns: 1)
        let live = ImageAnalysisOverlayView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let window = offscreenWindow(NSSize(width: 600, height: 400))
        window.contentView?.addSubview(live)
        live.analysis = try XCTUnwrap(turned)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(live.text, "Hello AirBridge")
        // Back where it is read: in the upper half, counted from the top.
        XCTAssertTrue(live.analysisHasText(at: NSPoint(x: 200, y: 90)))
    }

    func testQuarterTurns() {
        XCTAssertEqual([0, 1, 2, 3, 4, 5, -1].map(PhotoText.orientation), [.up, .left, .down, .right, .up, .left, .right])
    }

    func testOpenPhoto() async throws {
        let connection = ConnectionService()
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "photo-text-test", name: "Phone")
        let gallery = GalleryService()
        gallery.configure(connectionService: connection)
        let meta = (1...6).map {
            GalleryPhotoMeta(id: "\($0)", filename: "\($0).jpg", dateTaken: 1_700_000_000_000, width: 1200, height: 800, size: 1, mimeType: "image/jpeg")
        }
        gallery.handleMessage(.galleryResponse(photos: meta, totalCount: 6, page: 0))
        let jpeg = try XCTUnwrap(Self.picture().representation(using: .jpeg, properties: [:])).base64EncodedString()
        gallery.handleMessage(.galleryPreviewResponse(photoId: "2", data: jpeg))
        let viewer = GalleryViewer()
        viewer.show("2")

        let host = NSHostingView(rootView: NavigationStack {
            GalleryView(galleryService: gallery, connectionService: connection, viewer: viewer, inspector: GalleryInspector())
        }.frame(width: 900, height: 600))
        host.sceneBridgingOptions = .all
        let window = offscreenWindow(NSSize(width: 900, height: 600))
        window.contentView = host

        var found: PhotoTextOverlay.TextLayer?
        for _ in 0..<200 where found == nil {
            try await Task.sleep(for: .milliseconds(50))
            found = Self.textLayer(in: host)
        }
        let layer = try XCTUnwrap(found)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(layer.frame.width / layer.frame.height, 1.5, accuracy: 0.01, "exactly over the photo")

        // The mouse: the text takes it, the rest of the photo does not.
        func hit(_ x: CGFloat, _ fromTop: CGFloat) -> NSView? {
            let y = layer.isFlipped ? layer.bounds.height * fromTop : layer.bounds.height * (1 - fromTop)
            return window.contentView?.superview?.hitTest(layer.convert(NSPoint(x: layer.bounds.width * x, y: y), to: nil))
        }
        XCTAssertTrue(try XCTUnwrap(hit(0.3, 0.22)).isDescendant(of: layer))
        XCTAssertFalse(try XCTUnwrap(hit(0.3, 0.7)).isDescendant(of: layer))

        XCTAssertTrue(try XCTUnwrap(hit(0.967, 0.95)).isDescendant(of: layer), "the Live Text button")

        // The keyboard, once the text was clicked: Esc deselects first, ⌫
        // asks about the photo, arrows go to the next one, with or without text.
        func press(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async throws {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
            try await Task.sleep(for: .milliseconds(200))
        }
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let text = try XCTUnwrap(Self.views(in: layer.live).first { "\(type(of: $0))".contains("TextSelectionView") })
        XCTAssertTrue(window.makeFirstResponder(text))
        let all = layer.live.text
        XCTAssertEqual(all, "Hello AirBridge")
        layer.live.selectedRanges = [all.startIndex..<all.index(all.startIndex, offsetBy: 5)]
        XCTAssertEqual(layer.live.selectedText, "Hello")
        try await press("\u{7f}", 51)
        XCTAssertNil(window.attachedSheet, "nothing to delete in a photo's text")
        try await press(right, 124, .shift)
        XCTAssertEqual(viewer.photo, "2", "extends the selection instead")
        try await press("\u{1b}", 53)
        XCTAssertFalse(layer.live.hasActiveTextSelection)
        XCTAssertFalse(viewer.leaving, "the photo stays open")
        window.makeFirstResponder(text)
        try await press(right, 124)
        XCTAssertEqual(viewer.photo, "3")
        XCTAssertNil(Self.views(in: host).first { $0 is PhotoTextOverlay.TextLayer })
        try await press(left, 123)
        XCTAssertEqual(viewer.photo, "2", "the photo has the keyboard again")

        for _ in 0..<100 where Self.views(in: host).first(where: { $0 is PhotoTextOverlay.TextLayer }) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let again = try XCTUnwrap(Self.views(in: host).first { "\(type(of: $0))".contains("TextSelectionView") })
        XCTAssertTrue(window.makeFirstResponder(again))
        try await press("\u{7f}", 51)
        let sheet = try XCTUnwrap(window.attachedSheet, "asks before deleting the photo")
        window.endSheet(sheet)
    }

    private static func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    private static func textLayer(in view: NSView) -> PhotoTextOverlay.TextLayer? {
        (view as? PhotoTextOverlay.TextLayer) ?? view.subviews.lazy.compactMap(textLayer).first
    }
}

/// SwiftUI hands keys only to a window it takes for the active one.
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}
