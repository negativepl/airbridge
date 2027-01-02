import XCTest
@testable import AirbridgeApp

/// What counts as the pointer being on the island: its window is larger.
@MainActor
final class IslandPointerTests: XCTestCase {
    private let panel = CGRect(x: 1000, y: 600, width: 440, height: 400)
    private let island = CGSize(width: 360, height: 154)
    private var top: CGFloat { panel.maxY - TransferPopupView.windowPadding }

    private func isOn(_ x: CGFloat, _ y: CGFloat, wasOn: Bool = false) -> Bool {
        TransferPopup.isOnIsland(CGPoint(x: x, y: y), panel: panel, island: island, wasOn: wasOn)
    }

    func testOnlyTheIslandCounts() {
        XCTAssertTrue(isOn(panel.midX, top - 80))
        XCTAssertTrue(isOn(panel.midX, top), "the top row of the screen")
        XCTAssertFalse(isOn(panel.midX, top - 170), "the window below the island")
        XCTAssertFalse(isOn(panel.midX - 190, top - 80), "the window beside it")
    }

    func testEdgeIsWiderOnceOn() {
        XCTAssertFalse(isOn(panel.midX + 185, top - 80))
        XCTAssertTrue(isOn(panel.midX + 185, top - 80, wasOn: true))
        XCTAssertFalse(isOn(panel.midX + 195, top - 80, wasOn: true))
    }

    func testNothingShownYet() {
        XCTAssertFalse(TransferPopup.isOnIsland(CGPoint(x: panel.midX, y: top), panel: panel, island: .zero, wasOn: false))
    }
}
