import XCTest
@testable import AirbridgeApp

@MainActor
final class ClipboardHistoryTests: XCTestCase {

    func testNewestFirstAndCurrent() {
        let history = ClipboardHistory()
        history.record(.text("one"), origin: .mac)
        history.record(.text("two"), origin: .phone)
        XCTAssertEqual(history.entries.map(\.payload), [.text("two"), .text("one")])
        XCTAssertEqual(history.currentID, history.entries.first?.id)
    }

    func testDuplicateMovesToTopKeepingOrigin() {
        let history = ClipboardHistory()
        history.record(.text("a"), origin: .phone)
        history.record(.text("b"), origin: .mac)
        history.record(.text("a"), origin: .mac)
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertEqual(history.entries.first?.payload, .text("a"))
        XCTAssertEqual(history.entries.first?.origin, .phone)
    }

    func testLimit() {
        let history = ClipboardHistory()
        for i in 0..<(ClipboardHistory.limit + 5) { history.record(.text("\(i)"), origin: .mac) }
        XCTAssertEqual(history.entries.count, ClipboardHistory.limit)
        XCTAssertEqual(history.entries.first?.payload, .text("\(ClipboardHistory.limit + 4)"))
    }

    func testCopyWritesAndMovesToTop() {
        let history = ClipboardHistory()
        var written: [ClipboardHistory.Payload] = []
        history.writer = { written.append($0) }
        history.record(.text("old"), origin: .phone)
        history.record(.text("new"), origin: .mac)
        let old = history.entries[1]
        history.copy(old)
        XCTAssertEqual(written, [.text("old")])
        XCTAssertEqual(history.entries.map(\.payload), [.text("old"), .text("new")])
        XCTAssertEqual(history.currentID, history.entries.first?.id)
        XCTAssertTrue(history.copyFlash)
    }

    func testClear() {
        let history = ClipboardHistory()
        history.record(.text("x"), origin: .mac)
        history.clear()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.currentID)
    }

    func testTimeLabel() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ClipboardHistory.timeLabel(now.addingTimeInterval(-20), now: now), L10n.clipboardHistoryNow)
        XCTAssertEqual(ClipboardHistory.timeLabel(now.addingTimeInterval(-4 * 60), now: now), "4 min")
    }
}
