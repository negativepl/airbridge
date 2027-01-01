import XCTest
import Networking
@testable import AirbridgeApp
@testable import Protocol

@MainActor
final class FilesBrowserTests: XCTestCase {
    private final class Nop: MessageHandler { func handleMessage(_ message: Message) {} }

    private var connection: ConnectionService!
    private var transfers: FileTransferService!
    private var files: FilesBrowserService!
    private var folder: URL!
    private var previousFolder: String?

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        previousFolder = UserDefaults.standard.string(forKey: "downloadFolder")
        UserDefaults.standard.set(folder.path, forKey: "downloadFolder")
        connection = ConnectionService()
        transfers = FileTransferService(recentFiles: RecentFiles(store: "files-tests-\(UUID().uuidString)"))
        transfers.configure(connectionService: connection)
        files = FilesBrowserService()
        files.configure(connectionService: connection, fileTransferService: transfers)
        connection.registerHandlers(clipboard: Nop(), fileTransfer: transfers, gallery: Nop(), sms: Nop(),
                                    files: files, notifications: Nop())
        connect("kA", 5)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(previousFolder, forKey: "downloadFolder")
        try? FileManager.default.removeItem(at: folder)
    }

    private func connect(_ key: String, _ port: Int) {
        connection.upsertDevice(connectionId: "1.1.1.1:\(port)", publicKey: key, name: key)
    }

    private func file(_ path: String, size: Int64 = 4, modified: Int64 = 1) -> FileEntry {
        FileEntry(name: (path as NSString).lastPathComponent, relativePath: path, isDirectory: false,
                  size: size, modified: modified, mimeType: "application/pdf")
    }
    private func many(_ range: Range<Int>) -> [FileEntry] { range.map { file("D/\($0).pdf") } }

    private func answer(_ entries: [FileEntry], total: Int? = nil, to request: FilesBrowserService.ListRequest? = nil) {
        let request = request ?? files.listRequest
        files.handleMessage(.filesListResponse(path: files.currentPath, entries: entries, totalCount: total ?? entries.count,
                                               page: request?.page ?? 0, needsPermission: false, requestId: request?.id))
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func search(_ query: String) async {
        files.setSearchQuery(query)
        _ = await waitUntil { files.searchQuery == query }
    }

    private func receiver() async throws -> (String, String?) throws -> Void {
        var receive = await connection.httpServer.onFileReceived
        for _ in 0..<50 where receive == nil {
            try await Task.sleep(for: .milliseconds(20))
            receive = await connection.httpServer.onFileReceived
        }
        let received = try XCTUnwrap(receive)
        return { name, id in
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("test".utf8).write(to: temp)
            received(name, "application/pdf", "", temp, nil, "1.1.1.1", id)
        }
    }

    private var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    // MARK: - Listing

    func testLateSearchDoesNotReplaceTheFolder() async {
        files.open(path: "D")
        answer([file("D/a.pdf")])
        await search("report")
        let searched = files.listRequest
        await search("")
        answer([file("D/a.pdf")])
        answer([file("Other/report.pdf")], to: searched)
        XCTAssertEqual(files.entries.map(\.relativePath), ["D/a.pdf"])
    }

    func testPhoneWithoutRequestIdsStillLists() {
        files.open(path: "D")
        files.handleMessage(.filesListResponse(path: "D", entries: [file("D/a.pdf")], totalCount: 1, page: 0, needsPermission: false))
        XCTAssertEqual(files.entries.count, 1)
        XCTAssertFalse(files.isLoading)
    }

    func testPathBarLeavesTheSearch() async {
        files.open(path: "D/E")
        answer([])
        await search("report")
        answer([file("Other/report.pdf")])
        files.go(to: "D")
        XCTAssertEqual(files.searchQuery, "")
        XCTAssertEqual(files.currentPath, "D")
        answer([file("D/a.pdf")])
        XCTAssertEqual(files.entries.map(\.relativePath), ["D/a.pdf"])
        XCTAssertEqual(files.backStack, ["D/E"])
    }

    func testRefreshKeepsAllLoadedPages() {
        files.open(path: "D")
        answer(many(0..<200), total: 450)
        files.loadNextPage()
        XCTAssertEqual(files.listRequest?.page, 1)
        answer(many(200..<400), total: 450)
        let table = files.tableID
        files.reload()
        XCTAssertEqual(files.listRequest?.page, 0)
        XCTAssertEqual(files.listRequest?.pageSize, 400)
        answer(many(0..<400), total: 450)
        XCTAssertEqual(files.entries.count, 400)
        XCTAssertEqual(files.tableID, table, "nothing changed, nothing moves")
        files.loadNextPage()
        XCTAssertEqual(files.listRequest?.page, 2)
        answer(many(400..<450), total: 450)
        XCTAssertEqual(files.entries.count, 450)
        files.loadNextPage()
        XCTAssertFalse(files.isLoading)
    }

    // MARK: - Reconnecting

    func testSamePhoneBackIsShownWhereItWasLeft() {
        files.open(path: "")
        answer([])
        files.open(path: "D")
        answer([file("D/a.pdf")])
        connection.disconnect()
        XCTAssertTrue(files.entries.isEmpty)
        connect("kA", 6)
        XCTAssertEqual(files.currentPath, "D")
        XCTAssertEqual(files.backStack, [""])
        files.reload()
        XCTAssertEqual(files.entries.map(\.relativePath), ["D/a.pdf"], "shown at once, while the phone answers")
    }

    func testAnotherPhoneStartsAtItsRoot() {
        files.open(path: "")
        answer([])
        files.open(path: "D")
        answer([file("D/a.pdf")])
        connection.disconnect()
        connect("kB", 7)
        XCTAssertEqual(files.currentPath, "")
        XCTAssertTrue(files.backStack.isEmpty)
        files.reload()
        XCTAssertTrue(files.entries.isEmpty)
    }

    // MARK: - Deleting

    func testDeletingManyKeepsThePlaceAndListsNothingAnew() async {
        files.open(path: "D")
        answer(many(0..<200), total: 450)
        files.loadNextPage()
        answer(many(200..<400), total: 450)
        let table = files.tableID
        files.delete(many(250..<300))
        for entry in many(250..<300) {
            files.handleMessage(.fileDeleteResponse(path: entry.relativePath, success: true, error: nil))
        }
        XCTAssertEqual(files.entries.count, 350)
        XCTAssertEqual(files.totalCount, 400)
        XCTAssertEqual(files.tableID, table)
        XCTAssertFalse(files.isLoading)
        // Rows the phone moved up are neither skipped nor shown twice.
        files.loadNextPage()
        XCTAssertEqual(files.listRequest?.page, 1)
        answer(many(200..<250) + many(300..<450), total: 400)
        XCTAssertEqual(files.entries.count, 400)
        XCTAssertEqual(Set(files.entries.map(\.id)).count, 400)
    }

    func testDeletingWhileMoreIsOnItsWaySkipsNothing() {
        files.open(path: "D")
        answer(many(0..<200), total: 600)
        files.loadNextPage()
        let early = files.listRequest
        files.delete([file("D/0.pdf")])
        files.handleMessage(.fileDeleteResponse(path: "D/0.pdf", success: true, error: nil))
        answer(many(201..<401), total: 599, to: early)
        XCTAssertEqual(files.entries.count, 199)
        XCTAssertEqual(files.listRequest?.page, 0)
        answer(many(1..<201), total: 599)
        XCTAssertEqual(files.entries.last?.name, "200.pdf")
    }

    func testFailedDeletionIsShownOnceAndListedAnew() {
        files.open(path: "D")
        answer(many(0..<3))
        files.delete(many(0..<3))
        files.handleMessage(.fileDeleteResponse(path: "D/0.pdf", success: false, error: "delete_failed"))
        XCTAssertNil(files.deleteError, "not before the last answer")
        files.handleMessage(.fileDeleteResponse(path: "D/1.pdf", success: true, error: nil))
        files.handleMessage(.fileDeleteResponse(path: "D/2.pdf", success: true, error: nil))
        XCTAssertEqual(files.deleteError, "delete_failed")
        XCTAssertEqual(files.entries.map(\.name), ["0.pdf"])
        XCTAssertTrue(files.isLoading)
    }

    func testSilentPhoneIsAskedWhatIsLeft() async {
        files.deletionTimeout = .milliseconds(50)
        files.open(path: "D")
        answer(many(0..<3))
        files.delete(many(0..<1))
        let asked = await waitUntil { files.isLoading }
        XCTAssertTrue(asked)
        XCTAssertNil(files.deleteError)
    }

    // MARK: - Sending

    func testDroppedFolderIsPackedForTheFolderOnScreen() async throws {
        let dropped = FileManager.default.temporaryDirectory.appendingPathComponent("Trip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dropped, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dropped.appendingPathComponent("a.txt"))
        defer { try? FileManager.default.removeItem(at: dropped) }
        files.open(path: "D")
        files.upload(urls: [dropped])
        XCTAssertTrue(transfers.isPacking)
        let offered = await waitUntil { transfers.fileTransferFileName.hasSuffix(".zip") }
        XCTAssertTrue(offered, transfers.fileTransferFileName)
        transfers.dropQueuedSends()
        transfers.cancelPendingTransfer()
    }

    // MARK: - Preview

    func testAbandonedPreviewIsNotAReceivedFile() async throws {
        let arrive = try await receiver()
        let big = file("D/big-\(UUID().uuidString).mp4"), small = file("D/small-\(UUID().uuidString).pdf")
        files.preview(big)
        files.preview(small)
        try arrive(small.name, nil)
        let shown = await waitUntil { files.previewURL != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(files.previewURL?.lastPathComponent, small.name, "the title is the file's own name")
        try arrive(big.name, nil)
        let bigFile = try XCTUnwrap(FilesBrowserService.previewFile(for: big))
        let cached = await waitUntil { FileManager.default.fileExists(atPath: bigFile.path) }
        XCTAssertTrue(cached, "kept for the next look")
        XCTAssertEqual(saved, [])
        XCTAssertEqual(files.previewURL?.lastPathComponent, small.name)
        files.dismissPreview()
        files.preview(big)
        XCTAssertEqual(files.previewURL, bigFile)
    }

    func testClosedPreviewOpenedAgainWaitsForTheSameFile() async throws {
        let arrive = try await receiver()
        let big = file("D/again-\(UUID().uuidString).mp4")
        files.preview(big)
        files.dismissPreview()
        files.preview(big)
        try arrive(big.name, nil)
        let shown = await waitUntil { files.previewURL != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(saved, [])
    }

    func testFilesOfOneNameAreToldApartById() async throws {
        let arrive = try await receiver()
        let a = folder.appendingPathComponent("cache-a/x.pdf"), b = folder.appendingPathComponent("cache-b/x.pdf")
        var urls: [URL?] = []
        transfers.requestPreview(filename: "x.pdf", transferId: "a", saveTo: a, onProgress: { _ in }) { urls.append($0) }
        transfers.abandonPreview(saveTo: a)
        transfers.requestPreview(filename: "x.pdf", transferId: "b", saveTo: b, onProgress: { _ in }) { urls.append($0) }
        try arrive("x.pdf", "b")
        let first = await waitUntil { urls == [b] }
        XCTAssertTrue(first)
        try arrive("x.pdf", "downloaded")
        let downloaded = await waitUntil { saved.contains("x.pdf") }
        XCTAssertTrue(downloaded, "asked for to be kept, not looked at")
        try arrive("x.pdf", "a")
        let cached = await waitUntil { FileManager.default.fileExists(atPath: a.path) }
        XCTAssertTrue(cached)
        XCTAssertEqual(urls, [b])
    }

    /// Hashing a large file on the phone can outlast the wait.
    func testFileThatComesAfterTheWaitStaysOutOfReceivedFiles() async throws {
        let arrive = try await receiver()
        transfers.previewStallTimeout = 0.1
        let url = folder.appendingPathComponent("cache/late.mp4")
        var failed = false
        transfers.requestPreview(filename: "late.mp4", transferId: "late", saveTo: url, onProgress: { _ in }) { failed = $0 == nil }
        let gaveUp = await waitUntil { failed }
        XCTAssertTrue(gaveUp)
        // Another file of that name, sent from the phone, is a received one.
        try arrive("late.mp4", nil)
        let received = await waitUntil { saved.contains("late.mp4") }
        XCTAssertTrue(received)
        try arrive("late.mp4", "late")
        let cached = await waitUntil { FileManager.default.fileExists(atPath: url.path) }
        XCTAssertTrue(cached)
        XCTAssertFalse(saved.contains("late (1).mp4") || saved.contains("late (2).mp4"))
    }

    func testVeryLongPathCanBeLookedAt() async throws {
        let arrive = try await receiver()
        let deep = file("Android/media/" + String(repeating: "Family documents/", count: 16) + "scan-\(UUID().uuidString).pdf")
        files.preview(deep)
        try arrive(deep.name, nil)
        let shown = await waitUntil { files.previewURL != nil || files.previewFailed }
        XCTAssertTrue(shown)
        XCTAssertEqual(files.previewURL?.lastPathComponent, deep.name)
    }
}
