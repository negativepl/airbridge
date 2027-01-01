import XCTest
import Protocol
@testable import AirbridgeApp

/// Finding P1-4: listing requests to the phone (gallery, SMS, files) had no
/// timeout — a frozen phone app or a response lost on a live WebSocket left
/// the view spinning forever, because `isConnected == true` blocks the
/// not-connected state. Every listing request must be time-boxed: on timeout
/// the loading flag clears and a retryable failure state is exposed.
@MainActor
final class ListingRequestTimeoutTests: XCTestCase {

    private var connection: ConnectionService!

    override func setUp() async throws {
        connection = ConnectionService()
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "kA", name: "Phone A")
    }

    /// Polls `condition` on the main actor until it holds or `timeout` passes.
    private func waitUntil(
        timeout: TimeInterval = 3,
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    // MARK: - Gallery

    func testGalleryListingTimesOutIntoRetryableFailure() async {
        let service = GalleryService()
        service.configure(connectionService: connection)
        service.requestTimeout = 0.2

        service.loadPhotos()
        XCTAssertTrue(service.isLoading)

        let failed = await waitUntil { service.loadFailed }
        XCTAssertTrue(failed, "a listing with no response must time out into a failure state")
        XCTAssertFalse(service.isLoading)

        // Retry must not be blocked by the stale isLoading guard.
        service.loadPhotos()
        XCTAssertTrue(service.isLoading)
        XCTAssertFalse(service.loadFailed)
    }

    func testGalleryResponseCancelsTimeout() async {
        let service = GalleryService()
        service.configure(connectionService: connection)
        service.requestTimeout = 0.2

        service.loadPhotos()
        service.handleMessage(.galleryResponse(photos: [], totalCount: 0, page: 0))
        XCTAssertFalse(service.isLoading)

        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(service.loadFailed, "an answered request must not be flagged as failed later")
    }

    // MARK: - SMS

    func testSmsConversationsTimeoutIntoRetryableFailure() async {
        let service = SmsService()
        service.configure(connectionService: connection)
        service.requestTimeout = 0.2

        service.loadConversations()
        XCTAssertTrue(service.isLoadingConversations)

        let failed = await waitUntil { service.conversationsLoadFailed }
        XCTAssertTrue(failed)
        XCTAssertFalse(service.isLoadingConversations)

        service.loadConversations()
        XCTAssertTrue(service.isLoadingConversations, "retry must pass the isLoading guard after a timeout")
        XCTAssertFalse(service.conversationsLoadFailed)
    }

    func testSmsMessagesTimeoutIntoRetryableFailure() async {
        let service = SmsService()
        service.configure(connectionService: connection)
        service.requestTimeout = 0.2

        service.loadMessages(threadId: "t1")
        XCTAssertTrue(service.isLoadingMessages)

        let failed = await waitUntil { service.messagesLoadFailed }
        XCTAssertTrue(failed)
        XCTAssertFalse(service.isLoadingMessages)

        service.loadMessages(threadId: "t1")
        XCTAssertTrue(service.isLoadingMessages)
        XCTAssertFalse(service.messagesLoadFailed)
    }

    func testSmsResponsesCancelTimeouts() async {
        let service = SmsService()
        service.configure(connectionService: connection)
        service.requestTimeout = 0.2

        service.loadConversations()
        service.handleMessage(.smsConversationsResponse(conversations: [], totalCount: 0, page: 0))
        service.loadMessages(threadId: "t1")
        service.handleMessage(.smsMessagesResponse(threadId: "t1", messages: [], totalCount: 0, page: 0))

        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(service.conversationsLoadFailed)
        XCTAssertFalse(service.messagesLoadFailed)
    }

    // MARK: - Files

    func testFilesListingTimesOutIntoRetryableFailure() async {
        let service = FilesBrowserService()
        service.configure(connectionService: connection, fileTransferService: FileTransferService())
        service.requestTimeout = 0.2

        service.open(path: "")
        XCTAssertTrue(service.isLoading)

        let failed = await waitUntil { service.loadFailed }
        XCTAssertTrue(failed)
        XCTAssertFalse(service.isLoading)

        service.open(path: "")
        XCTAssertTrue(service.isLoading)
        XCTAssertFalse(service.loadFailed)
    }

    func testFilesResponseCancelsTimeout() async {
        let service = FilesBrowserService()
        service.configure(connectionService: connection, fileTransferService: FileTransferService())
        service.requestTimeout = 0.2

        service.open(path: "")
        service.handleMessage(.filesListResponse(path: "", entries: [], totalCount: 0, page: 0, needsPermission: false))
        XCTAssertFalse(service.isLoading)

        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(service.loadFailed)
    }

    // MARK: - Files: rows before sizes

    private func makeFiles() -> FilesBrowserService {
        let service = FilesBrowserService()
        service.configure(connectionService: connection, fileTransferService: FileTransferService())
        service.requestTimeout = 0.2
        return service
    }

    private func dir(_ path: String, modified: Int64 = 0) -> FileEntry {
        FileEntry(name: String(path.split(separator: "/").last ?? ""), relativePath: path,
                  isDirectory: true, size: 0, modified: modified, mimeType: "")
    }

    private func list(_ service: FilesBrowserService, _ path: String, _ entries: [FileEntry], page: Int = 0) {
        service.handleMessage(.filesListResponse(path: path, entries: entries, totalCount: entries.count,
                                                 page: page, needsPermission: false))
    }

    /// A folder's rows show as soon as the phone lists it; sizes come later.
    func testFolderRowShownBeforeStats() {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", [dir("DCIM")])
        XCTAssertEqual(service.entries.count, 1)
        XCTAssertTrue(service.hasListing)
        XCTAssertNil(service.folderStats["DCIM"])
    }

    /// At most three sizes are asked at once; one that never comes frees its slot.
    func testStatsTimeoutMarksFolderFailedAndFreesSlot() async {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", (1...5).map { dir("D\($0)") })
        XCTAssertEqual(service.statsInFlightCount, 3)
        let moved = await waitUntil { service.statsInFlightCount == 2 }
        XCTAssertTrue(moved, "after the timeout the last two folders are asked")
        let done = await waitUntil { service.statsInFlightCount == 0 }
        XCTAssertTrue(done, "every unanswered request times out")
    }

    /// A folder that changed keeps its old size on screen until recounted.
    func testStaleStatsKeptUntilReply() {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", [dir("A", modified: 1)])
        service.handleMessage(.folderStatsResponse(path: "A", dirCount: 1, fileCount: 2, totalSize: 3))
        service.reload()
        list(service, "", [dir("A", modified: 2)])
        XCTAssertNotNil(service.folderStats["A"])
        XCTAssertEqual(service.statsInFlightCount, 1, "the changed folder is recounted")
    }

    /// A size for a folder no longer on screen is dropped.
    func testStatsReplyForLeftFolderIgnored() {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", [dir("A")])
        service.handleMessage(.folderStatsResponse(path: "Elsewhere", dirCount: 1, fileCount: 1, totalSize: 1))
        XCTAssertNil(service.folderStats["Elsewhere"])
    }

    /// An empty folder seen before shows as empty at once, not as a wait.
    func testCachedEmptyFolderIsListedImmediately() {
        let service = makeFiles()
        service.open(path: "X")
        list(service, "X", [])
        service.open(path: "Y")
        XCTAssertFalse(service.hasListing)
        service.open(path: "X")
        XCTAssertTrue(service.hasListing)
        XCTAssertTrue(service.entries.isEmpty)
    }

    func testOpenResetsPageForNewFolder() {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", [dir("A")])
        list(service, "", [dir("B")], page: 1)
        XCTAssertEqual(service.entries.map(\.name), ["A", "B"])
        service.open(path: "Other")
        XCTAssertTrue(service.entries.isEmpty)
        XCTAssertEqual(service.listRequest?.page, 0)
        XCTAssertEqual(service.listRequest?.pageSize, 200)
    }

    /// A fresh table only when rows would be replaced or reordered.
    func testTableIDBumpsOnlyOnReplaceOrReorder() {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", [dir("A"), dir("B")])
        var id = service.tableID

        service.reload()
        list(service, "", [dir("A", modified: 5), dir("B")])
        XCTAssertEqual(service.tableID, id, "same rows, new dates: updated in place")

        service.reload()
        list(service, "", [dir("B"), dir("A")])
        XCTAssertNotEqual(service.tableID, id, "reordered rows: fresh table")
        id = service.tableID

        service.open(path: "A")
        XCTAssertNotEqual(service.tableID, id, "another folder: fresh table")
    }

    /// Back and up select the folder you came from.
    func testBackSelectsChildFolder() {
        let service = makeFiles()
        service.open(path: "")
        list(service, "", [dir("DCIM")])
        service.open(path: "DCIM")
        list(service, "DCIM", [dir("DCIM/Camera")])
        service.open(path: "DCIM/Camera")
        service.goBack()
        XCTAssertEqual(service.revealOnOpen, "DCIM/Camera")
        service.consumeReveal()
        service.navigateUp()
        XCTAssertEqual(service.revealOnOpen, "DCIM")
    }
}
