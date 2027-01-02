import AppKit
import XCTest
@testable import AirbridgeApp

/// The island wakes from a sensor over the notch, not from listening to every
/// move of the mouse.
@MainActor
final class NotchSensorTests: XCTestCase {
    private func event(_ type: NSEvent.EventType) -> NSEvent {
        if type == .mouseEntered || type == .mouseExited {
            return NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
        }
        return NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
    }

    func testTellsOfThePointerAndOfAClick() {
        var hovers: [Bool] = [], clicks = 0
        let sensor = NotchSensorView { hovers.append($0) } onClick: { clicks += 1 }
        sensor.mouseEntered(with: event(.mouseEntered))
        sensor.mouseMoved(with: event(.mouseMoved))
        sensor.mouseExited(with: event(.mouseExited))
        XCTAssertEqual(hovers, [true, true, false])
        sensor.mouseDown(with: event(.leftMouseDown))
        XCTAssertEqual(clicks, 1)
        XCTAssertTrue(sensor.acceptsFirstMouse(for: nil), "another app is in front")
        XCTAssertTrue(sensor.trackingAreas.contains { $0.options.contains([.activeAlways, .mouseEnteredAndExited]) })
    }

    func testLiesOverTheNotchAndReachesPastTheEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let frame = IslandShelfTrigger.sensorFrame(screen: screen, notch: CGSize(width: 200, height: 32))
        XCTAssertEqual(frame.minX, 764)
        XCTAssertEqual(frame.width, 200)
        XCTAssertEqual(frame.minY, 1085)
        XCTAssertGreaterThan(frame.maxY, screen.maxY)
    }

    /// No notch: only a thin strip, so the menu bar under it stays usable.
    func testIsAThinStripWithoutANotch() {
        let frame = IslandShelfTrigger.sensorFrame(screen: CGRect(x: 1728, y: 200, width: 1920, height: 1080), notch: .zero)
        XCTAssertEqual(frame.midX, 2688)
        XCTAssertEqual(frame.minY, 1274)
    }
}
