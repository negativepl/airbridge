import SwiftUI
import XCTest
@testable import AirbridgeApp

/// A menu bar row acts when the button is let go over it, as a menu item.
@MainActor
final class MenuRowTests: XCTestCase {
    private var fired = 0
    private var window: NSWindow!

    private func show(disabled: Bool = false) {
        let row = MenuRow(title: "Row", disabled: disabled) { [unowned self] in fired += 1 }
        // Off every screen: the test must not cover what the user is doing.
        window = KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VStack { row; Spacer() }.frame(width: 200, height: 100))
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 0.1)
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
    }

    private func mouse(_ type: NSEvent.EventType, y: CGFloat) {
        let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: 100, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        window.sendEvent(event)
        RunLoop.main.run(until: .now + 0.05)
    }

    func testActsWhenLetGoOverIt() {
        show()
        mouse(.leftMouseDown, y: 88)
        XCTAssertEqual(fired, 0, "not on the way down")
        mouse(.leftMouseUp, y: 88)
        XCTAssertEqual(fired, 1)
    }

    func testDraggingAwayCancels() {
        show()
        mouse(.leftMouseDown, y: 88)
        mouse(.leftMouseDragged, y: 50)
        mouse(.leftMouseDragged, y: 5)
        mouse(.leftMouseUp, y: 5)
        XCTAssertEqual(fired, 0)
    }

    func testDisabledRowDoesNothing() {
        show(disabled: true)
        mouse(.leftMouseDown, y: 88)
        mouse(.leftMouseUp, y: 88)
        XCTAssertEqual(fired, 0)
    }
}

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}
