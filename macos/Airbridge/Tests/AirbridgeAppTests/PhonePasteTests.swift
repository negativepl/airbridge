import Clipboard
import Protocol
import XCTest
@testable import AirbridgeApp

/// The Mac asks the phone for its clipboard and pastes the answer.
@MainActor
final class PhonePasteTests: XCTestCase {
    private final class FakePaster: Pasting {
        var target: pid_t? = 42
        var succeeds = true
        private(set) var pasted: [pid_t] = []
        func paste(into target: pid_t) async -> Bool {
            pasted.append(target)
            return succeeds
        }
    }

    private var pasteboard: MockPasteboard!
    private var paster: FakePaster!
    private var connection: ConnectionService!
    private var service: ClipboardService!

    override func setUp() async throws {
        ClipboardHistory.shared.clear()
        pasteboard = MockPasteboard()
        paster = FakePaster()
        connection = ConnectionService()
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "phone-paste-test", name: "Phone")
        service = ClipboardService(clipboardMonitor: ClipboardMonitor(pasteboard: pasteboard))
        service.paster = paster
        service.configure(connectionService: connection)
    }

    override func tearDown() async throws {
        ClipboardHistory.shared.clear()
        service.dismissIncomingPreview()
    }

    private func answer(_ status: String = "ok", text: String? = nil, sensitive: Bool = false, id: String? = nil) {
        service.handleMessage(.clipboardResponse(requestId: id ?? service.pullID ?? "none", status: status, text: text, sensitive: sensitive))
    }

    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    func testPastesTheTextWithoutAReceipt() async {
        service.pullFromPhone(pasting: true)
        answer(text: "z telefonu")
        await settle()
        XCTAssertEqual(pasteboard.string(forType: .string), "z telefonu")
        XCTAssertEqual(paster.pasted, [42])
        XCTAssertNil(service.incomingPreview)
    }

    func testShowsTheTextWhenItCouldNotBePasted() async {
        paster.succeeds = false
        service.pullFromPhone(pasting: true)
        answer(text: "z telefonu")
        await settle()
        XCTAssertEqual(service.incomingPreview, "z telefonu")
    }

    func testCopyingOnlyNeverPastes() async {
        service.pullFromPhone(pasting: false)
        answer(text: "z telefonu")
        await settle()
        XCTAssertEqual(paster.pasted, [])
        XCTAssertEqual(service.incomingPreview, "z telefonu")
    }

    func testAPasswordIsMarkedAndNeverShown() async {
        service.pullFromPhone(pasting: false)
        answer(text: "tajne", sensitive: true)
        await settle()
        XCTAssertEqual(pasteboard.string(forType: .string), "tajne")
        XCTAssertTrue(pasteboard.types?.contains(ClipboardMonitor.concealedMarker) == true)
        XCTAssertTrue(ClipboardHistory.shared.entries.isEmpty)
        XCTAssertEqual(service.incomingPreview, L10n.clipboardSensitive)
        XCTAssertEqual(service.lastSyncedText, "")
    }

    func testRefusalsLeaveThePasteboardAlone() {
        for (status, failure) in [("locked", ClipboardPullFailure.locked), ("empty", .empty), ("not_text", .notText),
                                  ("no_access", .noAccess), ("unavailable", .unavailable), ("newer", .unavailable)] {
            service.pullFromPhone(pasting: true)
            answer(status)
            XCTAssertEqual(service.pullFailure, failure, status)
            XCTAssertEqual(pasteboard.changeCount, 0)
        }
    }

    func testASecondTryClearsTheFirstFailure() async {
        service.pullFromPhone(pasting: true)
        answer("locked")
        XCTAssertEqual(service.pullFailure, .locked)
        service.pullFromPhone(pasting: true)
        XCTAssertNil(service.pullFailure)
        answer(text: "z telefonu")
        await settle()
        XCTAssertNil(service.pullFailure)
        XCTAssertEqual(paster.pasted, [42])
    }

    func testAnAnswerNobodyAskedForIsIgnored() {
        answer(text: "podrzucone", id: "x")
        service.pullFromPhone(pasting: true)
        answer(text: "podrzucone", id: "x")
        XCTAssertEqual(pasteboard.changeCount, 0)
    }

    func testNoAnswerIsReportedAndALateOneIgnored() async throws {
        service.pullTimeout = .milliseconds(20)
        service.pullFromPhone(pasting: true)
        let id = try XCTUnwrap(service.pullID)
        for _ in 0..<100 where service.pullFailure == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.pullFailure, .noAnswer)
        answer(text: "za późno", id: id)
        XCTAssertEqual(pasteboard.changeCount, 0)
    }

    func testWithoutAPhoneItSaysSo() {
        let alone = ClipboardService(clipboardMonitor: ClipboardMonitor(pasteboard: pasteboard))
        alone.pullFromPhone(pasting: true)
        XCTAssertEqual(alone.pullFailure, .notConnected)
        XCTAssertNil(alone.pullID)
    }

    func testEachActionHasItsOwnShortcut() {
        let paste = GlobalHotkeyService.Action.phonePaste
        XCTAssertFalse(GlobalHotkeyService.isTaken(paste.shortcut, by: paste))
        XCTAssertTrue(GlobalHotkeyService.isTaken(GlobalHotkeyService.Action.quickDrop.shortcut, by: paste))
    }
}
