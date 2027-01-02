import SwiftUI
import XCTest
@testable import AirbridgeApp

@MainActor
final class ShelfMotionTests: XCTestCase {
    /// The island came in with a bounce that stretched its icons and text.
    func testTheIslandOpensWithoutOvershoot() {
        for step in 0...120 {
            XCTAssertLessThanOrEqual(IslandMotion.openSpring.value(target: 1.0, time: Double(step) / 120), 1.0001)
        }
        XCTAssertGreaterThan(IslandMotion.openSpring.value(target: 1.0, time: 0.3), 0.98)
    }

    private func file(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ShelfMotionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: name)
        try Data("x".utf8).write(to: url)
        return url
    }

    func testADroppedFileSetsOffFromWhereItWasLetGo() throws {
        let store = ShelfStore()
        let first = try file("a.txt")
        store.add([first, first, try file("b.txt")], droppedOn: .basket, at: CGPoint(x: 40, y: 50))
        XCTAssertEqual(store.items.count, 2, "the same file twice is one")
        XCTAssertEqual(store.items.map(\.arrival?.order), [0, 1])
        let arrival = try XCTUnwrap(store.items.first?.arrival)
        XCTAssertEqual(arrival.point, CGPoint(x: 40, y: 50))
        XCTAssertTrue(arrival.isFresh(on: .basket))
        XCTAssertFalse(arrival.isFresh(on: .shelf), "dropped on the basket, it does not land on the island too")
        XCTAssertFalse(arrival.isFresh(on: .basket, at: .now + 5), "the basket opened later: it is simply there")
    }

    /// It changed from the file's icon to its picture on the way to its place.
    func testADroppedFileHasItsPictureFromTheStart() async throws {
        let store = ShelfStore()
        let url = try file("a.txt")
        store.prepare([url])
        var waited = 0
        while !store.isPrepared(url), waited < 100 {
            try await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        store.add([url], droppedOn: .shelf, at: .zero)
        XCTAssertNotNil(store.items.first?.thumbnail)
    }

    func testAFileAddedOtherwiseDoesNotLand() throws {
        let store = ShelfStore()
        store.add([try file("a.txt")])
        XCTAssertNil(store.items.first?.arrival)
        store.clear()
        XCTAssertTrue(store.items.isEmpty)
    }

    func testDustStartsAtTheCrossAndLeavesNothing() {
        let last = ShelfDust.side - 1
        XCTAssertNil(ShelfDust.grain(column: last, row: 0, progress: 0), "whole before it starts")
        XCTAssertNotNil(ShelfDust.grain(column: last, row: 0, progress: 0.15), "first at the cross")
        XCTAssertNil(ShelfDust.grain(column: 0, row: last, progress: 0.15), "the far corner is still there")
        for row in 0...last {
            for column in 0...last {
                XCTAssertEqual(ShelfDust.grain(column: column, row: row, progress: 1)?.opacity ?? 1, 0, accuracy: 0.001)
            }
        }
    }

    func testDustTakesThePicturesColours() {
        let image = NSImage(size: CGSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill()
            NSColor.blue.setFill(); NSRect(x: 0, y: 0, width: 64, height: 32).fill()
            return true
        }
        let colors = ShelfDust.colors(of: image).map { NSColor($0).usingColorSpace(.sRGB)! }
        XCTAssertEqual(colors.count, ShelfDust.side * ShelfDust.side)
        XCTAssertGreaterThan(colors.first!.redComponent, 0.9, "the top row comes first")
        XCTAssertGreaterThan(colors.last!.blueComponent, 0.9)
    }
}
