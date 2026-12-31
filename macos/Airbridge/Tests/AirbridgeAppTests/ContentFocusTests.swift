import SwiftUI
import XCTest
@testable import AirbridgeApp

/// The keyboard goes to the chosen tab's list, never to the sidebar, and
/// opening a folder there keeps it.
@MainActor
final class ContentFocusTests: XCTestCase {
    private var window: NSWindow!
    private var sidebar: NSTableView!
    private let model = Model()

    override func setUp() async throws {
        // Off every screen: the test must not cover what the user is doing.
        window = KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: 900, height: 500), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Tabs(model: model))
        window.orderBack(nil)
        settle()
        sidebar = try XCTUnwrap(NSWindow.sidebarList(in: window.contentView!))
        window.makeFirstResponder(sidebar)
        window.keepKeyboardOutOfSidebar()
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        sidebar = nil
    }

    private func settle() { RunLoop.main.run(until: .now + 0.4) }

    /// A click as the window handles it: the first responder, then the list,
    /// which waits for the button to go up. Handed over directly, as a window
    /// of an app in the background keeps the first click to itself.
    private func clickRow(_ row: Int) {
        let rect = sidebar.convert(sidebar.rect(ofRow: row), to: nil)
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: rect.midX, y: rect.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        NSApplication.shared.postEvent(mouse(.leftMouseUp), atStart: false)
        if sidebar.acceptsFirstResponder { window.makeFirstResponder(sidebar) }
        sidebar.mouseDown(with: mouse(.leftMouseDown))
        XCTAssertFalse(window.firstResponder === sidebar, "not even for a moment")
        settle()
        XCTAssertEqual(model.tab, row)
        XCTAssertFalse(window.firstResponder === sidebar)
    }

    private var listHasFocus: Bool {
        (window.firstResponder as? NSTableView).map { $0 !== sidebar } ?? false
    }

    func testSidebarStaysGray() {
        XCTAssertFalse(window.firstResponder === sidebar, "given up as the window opens")
        clickRow(1)
        clickRow(0)
    }

    func testClickGivesTheListTheKeyboard() {
        for visit in 1...3 {
            clickRow(1)
            XCTAssertTrue(listHasFocus, "visit \(visit)")
            clickRow(0)
        }
    }

    func testFreshTableKeepsTheKeyboard() {
        clickRow(1)
        for _ in 0..<2 {
            model.tableID += 1
            settle()
            XCTAssertTrue(listHasFocus)
        }
    }

    func testFirstListingKeepsTheKeyboard() {
        model.loadsOnAppear = true
        clickRow(1)
        XCTAssertEqual(model.tableID, 1)
        XCTAssertTrue(listHasFocus)
    }

    func testTypingInTheSearchFieldGoesOn() {
        model.searching = true
        clickRow(1)
        model.tableID += 1
        settle()
        XCTAssertFalse(listHasFocus)
    }
}

@MainActor @Observable
private final class Model {
    var tab = 0
    var tableID = 0
    var searching = false
    var loadsOnAppear = false
}

private struct Row: Identifiable { let id: Int }

private struct Tabs: View {
    @Bindable var model: Model

    var body: some View {
        TabView(selection: $model.tab) {
            Tab("Home", systemImage: "house", value: 0) { Text(verbatim: "Home") }
            Tab("Files", systemImage: "folder", value: 1) { List(model: model) }
        }
        .tabViewStyle(.sidebarAdaptable)
    }

    struct List: View {
        let model: Model

        var body: some View {
            Table((0..<5).map(Row.init)) { TableColumn("Name") { Text(verbatim: "\($0.id)") } }
                .tableFocus(id: model.tableID, searching: model.searching)
                .onAppear { if model.loadsOnAppear { model.tableID += 1 } }
        }
    }
}

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}
