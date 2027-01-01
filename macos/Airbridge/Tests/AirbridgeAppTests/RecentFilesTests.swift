import XCTest
import Networking
@testable import AirbridgeApp
@testable import Protocol

/// The files listed on Home: what was received and sent, newest first.
@MainActor
final class RecentFilesTests: XCTestCase {
    private var folder: URL!
    private var store: String!

    override func setUp() async throws {
        store = "recent-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(store, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, bytes: Int = 4) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        return url
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    func testTheNewestThreeAreShownAndKept() async throws {
        let recent = RecentFiles(store: store)
        for name in ["a", "b", "c", "d"] { recent.add(try write(name, bytes: 7), fromPhone: name != "d") }
        let listed = await waitUntil { recent.shown.map(\.name) == ["d", "c", "b"] }
        XCTAssertTrue(listed, "\(recent.shown.map(\.name))")
        XCTAssertEqual(recent.shown.map(\.fromPhone), [false, true, true])
        XCTAssertEqual(recent.shown.first?.size, 7)

        // After the app is opened again; saving happens in the background.
        try await Task.sleep(for: .milliseconds(300))
        let reopened = RecentFiles(store: store)
        let kept = await waitUntil { reopened.shown == recent.shown }
        XCTAssertTrue(kept)
    }

    func testADeletedFileMakesRoomForAnOlderOne() async throws {
        let recent = RecentFiles(store: store)
        for name in ["a", "b", "c", "d"] { recent.add(try write(name), fromPhone: true) }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("c"))
        recent.refresh()
        let listed = await waitUntil { recent.shown.map(\.name) == ["d", "b", "a"] }
        XCTAssertTrue(listed)
    }

    func testTheSameFileIsListedOnce() async throws {
        let recent = RecentFiles(store: store)
        let a = try write("a")
        recent.add(a, fromPhone: false)
        recent.add(try write("b"), fromPhone: false)
        recent.add(a, fromPhone: false)
        let listed = await waitUntil { recent.shown.map(\.name) == ["a", "b"] }
        XCTAssertTrue(listed)
    }

    func testReceivedFilesAreListedAndPreviewsAreNot() async throws {
        let previous = UserDefaults.standard.string(forKey: "downloadFolder")
        UserDefaults.standard.set(folder.path, forKey: "downloadFolder")
        defer { UserDefaults.standard.set(previous, forKey: "downloadFolder") }
        let recent = RecentFiles(store: store)
        let connection = ConnectionService(), service = FileTransferService(recentFiles: recent)
        service.configure(connectionService: connection)
        var receive = await connection.httpServer.onFileReceived
        for _ in 0..<50 where receive == nil {
            try await Task.sleep(for: .milliseconds(20))
            receive = await connection.httpServer.onFileReceived
        }
        let received = try XCTUnwrap(receive)
        func arrive(_ name: String) throws {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("test".utf8).write(to: temp)
            received(name, "application/pdf", "", temp, nil, "phone", nil)
        }

        var previewed: URL?
        service.requestPreview(filename: "look.pdf", saveTo: folder.appendingPathComponent("cache/look.pdf"),
                               onProgress: { _ in }, completion: { previewed = $0 })
        try arrive("look.pdf")
        let opened = await waitUntil { previewed != nil }
        XCTAssertTrue(opened)
        try arrive("scan.pdf")
        let listed = await waitUntil { recent.shown.map(\.name) == ["scan.pdf"] }
        XCTAssertTrue(listed, "\(recent.shown.map(\.name))")
        XCTAssertEqual(recent.shown.first?.fromPhone, true)
        XCTAssertEqual(service.lastReceivedFileURL?.lastPathComponent, "scan.pdf")
    }

    func testAge() {
        let now = Date()
        func age(_ seconds: TimeInterval) -> String { RecentFileRow.age(of: now.addingTimeInterval(-seconds), at: now) }
        XCTAssertEqual(age(5), age(59), "no seconds")
        XCTAssertNotEqual(age(59), age(61))
        XCTAssertNotEqual(age(300), age(3700))
    }
}
