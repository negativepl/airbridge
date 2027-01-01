import SwiftUI
import XCTest
@testable import AirbridgeApp

/// The files table shows a horizontal scroll bar only when its columns do not
/// fit, and never while the sidebar slides.
@MainActor
final class TableColumnsScrollerTests: XCTestCase {
    private var window: NSWindow!

    override func tearDown() async throws {
        window?.close()
        window = nil
    }

    /// Off every screen: the test must not cover what the user is doing.
    private func open(width: CGFloat, fixed: Bool = true) throws -> (scroll: NSScrollView, split: NSSplitViewController) {
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: 600),
                          styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Tabs(fixed: fixed))
        window.setFrame(NSRect(x: -20000, y: -20000, width: width, height: 600), display: true)
        window.orderBack(nil)
        RunLoop.main.run(until: .now + 0.6)
        let content = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(views(NSTableView.self, in: content).first { $0.effectiveStyle != .sourceList })
        let split = try XCTUnwrap(views(NSSplitView.self, in: content).first?.delegate as? NSSplitViewController)
        return (try XCTUnwrap(table.enclosingScrollView), split)
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    private func barShows(_ scroll: NSScrollView) -> Bool {
        scroll.hasHorizontalScroller && scroll.horizontalScroller?.isHidden == false
    }

    /// Frames with the bar on, out of those seen while the sidebar slides.
    private func slide(_ parts: (scroll: NSScrollView, split: NSSplitViewController)) -> (shown: Int, seen: Int, widths: Int) {
        var shown = 0, seen = 0, widths = Set<CGFloat>()
        for _ in 0..<4 {
            parts.split.toggleSidebar(nil)
            let end = Date.now + 0.6
            while .now < end {
                RunLoop.main.run(until: .now + 0.008)
                seen += 1
                if barShows(parts.scroll) { shown += 1 }
                widths.insert(parts.scroll.documentView?.frame.width ?? 0)
            }
        }
        return (shown, seen, widths.count)
    }

    func testNoBarWhileTheSidebarSlides() throws {
        for width in [940.0, 1163.0] {
            let result = slide(try open(width: width))
            XCTAssertGreaterThan(result.widths, 10, "the slide was not seen")
            XCTAssertEqual(result.shown, 0, "width \(width), of \(result.seen) frames")
            window.close()
        }
    }

    /// Goes red once the system stops blinking: the modifier can go then.
    func testPlainTableStillBlinks() throws {
        XCTAssertGreaterThan(slide(try open(width: 940, fixed: false)).shown, 0)
    }

    func testBarShowsWhenColumnsDoNotFit() throws {
        let (scroll, _) = try open(width: 780)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        XCTAssertGreaterThan(table.frame.width, scroll.contentView.bounds.width - scroll.contentInsets.left + 8)
        XCTAssertTrue(barShows(scroll))

        // Widening the window makes room again, and narrowing it takes it back.
        for (width, shows) in [(1100.0, false), (780.0, true)] {
            window.setContentSize(NSSize(width: width, height: 600))
            RunLoop.main.run(until: .now + 0.4)
            XCTAssertEqual(barShows(scroll), shows, "width \(width)")
        }
    }

    func testBarShowsAfterAColumnIsDraggedWider() throws {
        let (scroll, _) = try open(width: 1163)
        XCTAssertFalse(barShows(scroll))
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        table.tableColumns[0].width += 400
        RunLoop.main.run(until: .now + 0.4)
        XCTAssertTrue(barShows(scroll))
    }
}

private struct Row: Identifiable {
    let id: Int
    var name: String { "File \(id)" }
}

private struct Tabs: View {
    let fixed: Bool

    var body: some View {
        TabView {
            Tab("Files", systemImage: "folder") {
                if fixed { Files().columnsScrollerWhenNeeded() } else { Files() }
            }
            Tab("Home", systemImage: "house") { Text(verbatim: "Home") }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}

/// The columns of the files table, as in FilesBrowserView.
private struct Files: View {
    var body: some View {
        Table((0..<60).map(Row.init)) {
            TableColumn("Name") { Text($0.name) }.width(min: 200, ideal: 320)
            TableColumn("Date Modified") { Text($0.name) }.width(min: 160, ideal: 170)
            TableColumn("Size") { Text($0.name) }.width(min: 80, ideal: 90)
            TableColumn("Kind") { Text($0.name) }.width(min: 110, ideal: 130)
            TableColumn("Contents") { Text($0.name) }.width(min: 110, ideal: 110)
        }
    }
}
