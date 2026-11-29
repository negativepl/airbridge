import XCTest
@testable import AirbridgeApp

final class DragShakeDetectorTests: XCTestCase {
    private func run(_ xs: [CGFloat], step: TimeInterval = 0.05, detector: inout DragShakeDetector) -> Bool {
        var fired = false
        for (i, x) in xs.enumerated() where detector.feed(x: x, at: Double(i) * step) {
            fired = true
        }
        return fired
    }

    func testQuickSwingsAreAShake() {
        var detector = DragShakeDetector()
        XCTAssertTrue(run([0, 40, 0, 40, 0, 40], detector: &detector))
    }

    func testStraightDragIsNotAShake() {
        var detector = DragShakeDetector()
        XCTAssertFalse(run(stride(from: 0, through: 600, by: 20).map { CGFloat($0) }, detector: &detector))
    }

    func testSmallWobbleIsNotAShake() {
        var detector = DragShakeDetector()
        XCTAssertFalse(run([0, 10, 0, 10, 0, 10, 0, 10], detector: &detector))
    }

    func testSlowSwingsAreNotAShake() {
        var detector = DragShakeDetector()
        // The same swings spread over seconds: a drag that wanders, not a shake.
        XCTAssertFalse(run([0, 40, 0, 40, 0, 40], step: 0.5, detector: &detector))
    }

    func testFiresOnceThenStartsOver() {
        var detector = DragShakeDetector()
        var count = 0
        for (i, x) in ([0, 40, 0, 40, 0, 40, 0] as [CGFloat]).enumerated() where detector.feed(x: x, at: Double(i) * 0.05) {
            count += 1
        }
        XCTAssertEqual(count, 1)
    }
}
