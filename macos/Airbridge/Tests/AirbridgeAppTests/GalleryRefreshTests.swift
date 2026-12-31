import XCTest
import Protocol
@testable import AirbridgeApp

/// Home asks for the newest photos again and again; the gallery behind it must
/// keep the pages it has already loaded.
@MainActor
final class GalleryRefreshTests: XCTestCase {
    private var connection: ConnectionService!
    private var service: GalleryService!

    override func setUp() async throws {
        connection = ConnectionService()
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "gallery-refresh-test", name: "Phone")
        service = GalleryService()
        service.configure(connectionService: connection)
    }

    private func photos(_ ids: [Int]) -> [GalleryPhotoMeta] {
        ids.map { GalleryPhotoMeta(id: "\($0)", filename: "\($0).jpg", dateTaken: Int64($0), width: 1, height: 1, size: 1, mimeType: "image/jpeg") }
    }

    private func answer(_ ids: [Int], total: Int, page: Int = 0) {
        service.handleMessage(.galleryResponse(photos: photos(ids), totalCount: total, page: page))
    }

    private var ids: [Int] { service.photos.compactMap { Int($0.id) } }

    /// Photos 200…101 on two pages.
    private func loadTwoPages() {
        service.loadPhotos()
        answer(Array((151...200).reversed()), total: 200)
        service.loadNextPage()
        answer(Array((101...150).reversed()), total: 200, page: 1)
        XCTAssertEqual(ids, Array((101...200).reversed()))
    }

    func testNewPhotosGoOnTopAndLoadedPagesStay() {
        loadTwoPages()
        service.refreshNewest()
        answer(Array((153...202).reversed()), total: 202)
        XCTAssertEqual(ids, Array((101...202).reversed()))
        XCTAssertEqual(service.currentPage, 1)
    }

    func testPhotoDeletedOnPhoneLeavesTheListing() {
        loadTwoPages()
        service.refreshNewest()
        answer(Array((150...200).reversed()).filter { $0 != 190 }, total: 199)
        XCTAssertEqual(ids, Array((101...200).reversed()).filter { $0 != 190 })
    }

    func testNextPageAfterNewPhotosRepeatsNothing() {
        loadTwoPages()
        service.refreshNewest()
        answer(Array((153...202).reversed()), total: 202)
        service.loadNextPage()
        answer(Array((53...102).reversed()), total: 202, page: 2)
        XCTAssertEqual(ids, Array((53...202).reversed()))
    }

    func testListingThatNoLongerMeetsStartsOver() {
        loadTwoPages()
        service.refreshNewest()
        answer(Array((251...300).reversed()), total: 300)
        XCTAssertEqual(ids, Array((251...300).reversed()))
        XCTAssertEqual(service.currentPage, 0)
    }

    func testAllPhotosDeletedEmptiesTheListing() {
        loadTwoPages()
        service.refreshNewest()
        answer([], total: 0)
        XCTAssertTrue(service.photos.isEmpty)
        XCTAssertTrue(service.isCurrent)
    }

    func testListingOfAnotherPhoneIsNotMixedIn() {
        loadTwoPages()
        service.activeDeviceChanged()
        XCTAssertFalse(service.isCurrent)
        service.refreshNewest()
        answer(Array((153...202).reversed()), total: 202)
        XCTAssertEqual(ids, Array((153...202).reversed()))
    }

    func testLastPhotoDeletedInSmallLibraryLeavesTheListing() {
        service.loadPhotos()
        answer([5, 4, 3, 2, 1], total: 5)
        service.refreshNewest()
        answer([5, 4, 3, 2], total: 4)
        XCTAssertEqual(ids, [5, 4, 3, 2])
    }

    func testPhotoDeletedOnALaterPageDoesNotStay() {
        loadTwoPages()
        service.refreshNewest()
        answer(Array((151...200).reversed()), total: 99)
        XCTAssertEqual(ids, Array((151...200).reversed()))
        XCTAssertEqual(service.currentPage, 0)
    }

    func testRepeatOfAnUnansweredRequestStaysFailed() async {
        service.requestTimeout = 0.05
        service.refreshNewest()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(service.loadFailed)
        service.refreshNewest()
        XCTAssertTrue(service.isLoading)
        XCTAssertTrue(service.loadFailed)
        answer([1], total: 1)
        XCTAssertFalse(service.loadFailed)
    }

    // MARK: - Deleting several photos

    private func confirm(_ id: Int, error: String? = nil) {
        service.handleMessage(.galleryDeleteResponse(photoId: "\(id)", success: error == nil, error: error))
    }

    func testDeletedPhotosLeaveTogether() {
        loadTwoPages()
        service.deletePhotos(["200", "199", "198"])
        confirm(200)
        confirm(199)
        XCTAssertEqual(ids.count, 100, "the grid does not shift for each one")
        confirm(198)
        XCTAssertEqual(ids, Array((101...197).reversed()))
        XCTAssertEqual(service.totalCount, 197)
        XCTAssertNil(service.deletionFailure)
    }

    func testSlowDeletionShowsWhatIsGoneSoFar() async {
        loadTwoPages()
        service.deletePhotos(["200", "199"])
        confirm(200)
        try? await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(ids.first, 199)
        XCTAssertEqual(service.totalCount, 199)
    }

    func testOneMessageForAllThatCouldNotBeDeleted() {
        loadTwoPages()
        service.deletePhotos(["200", "199", "198"])
        confirm(200, error: "declined")
        XCTAssertNil(service.deletionFailure)
        confirm(199)
        confirm(198, error: "delete_failed")
        XCTAssertEqual(service.deletionFailure, .init(count: 2, declined: false))
        XCTAssertEqual(ids.first, 200)
        XCTAssertFalse(ids.contains(199))
    }

    /// Deleting moves the phone's pages up: page 2 would skip as many photos.
    func testNextPageAfterDeletingSkipsNothing() {
        service.loadPhotos()
        answer(Array((151...200).reversed()), total: 200)
        service.loadNextPage()
        answer(Array((101...150).reversed()), total: 200, page: 1)
        let gone = Array(171...200)
        service.deletePhotos(gone.map(String.init))
        gone.forEach { confirm($0) }
        XCTAssertEqual(ids, Array((101...170).reversed()))
        service.loadNextPage()
        // Page 1 of the 170 left on the phone.
        answer(Array((71...120).reversed()), total: 170, page: service.currentPage + 1)
        XCTAssertEqual(ids, Array((71...170).reversed()))
    }

    func testDeletingEverythingLoadedAsksForTheRest() {
        loadTwoPages()
        service.deletePhotos(ids.map(String.init))
        ids.forEach { confirm($0) }
        XCTAssertTrue(service.photos.isEmpty)
        XCTAssertTrue(service.isLoading)
        answer(Array((51...100).reversed()), total: 100)
        XCTAssertEqual(ids, Array((51...100).reversed()))
        XCTAssertEqual(service.currentPage, 0)
    }

    func testListingDuringDeletionIsNotCountedTwice() {
        loadTwoPages()
        service.deletePhotos(["200", "199"])
        confirm(200)
        service.refreshNewest()
        answer(Array((150...199).reversed()), total: 199)
        XCTAssertEqual(service.totalCount, 199)
        confirm(199)
        XCTAssertEqual(service.totalCount, 198)
    }

    func testDeletionIsForgottenWithThePhone() {
        loadTwoPages()
        service.deletePhotos(["200", "199"])
        confirm(200, error: "declined")
        service.activeDeviceChanged()
        service.loadPhotos()
        answer([200, 199], total: 2)
        service.deletePhotos(["199"])
        confirm(199)
        XCTAssertNil(service.deletionFailure)
        XCTAssertEqual(ids, [200])
    }

    func testPhotosAreMarkedUntilThePhoneAnswers() async {
        loadTwoPages()
        service.deletePhotos(["200", "199", "198"])
        XCTAssertEqual(service.deletingPhotos, ["200", "199", "198"], "from the moment it was asked for")
        confirm(200)
        try? await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(service.deletingPhotos, ["199", "198"])
        confirm(199, error: "delete_failed")
        confirm(198)
        XCTAssertTrue(service.deletingPhotos.isEmpty)
        XCTAssertEqual(ids.first, 199)
    }

    func testSecondDeletionJoinsTheOneUnderWay() {
        loadTwoPages()
        service.deletePhotos(["200"])
        service.deletePhotos(["199"])
        XCTAssertEqual(service.deletingPhotos, ["200", "199"])
        confirm(199)
        XCTAssertTrue(service.deletingPhotos.contains("200"))
        confirm(200)
        XCTAssertTrue(service.deletingPhotos.isEmpty)
        XCTAssertEqual(ids.first, 198)
    }

    func testSilentPhoneEndsTheWait() async {
        service.deletionTimeout = .milliseconds(50)
        loadTwoPages()
        service.deletePhotos(["200", "199"])
        confirm(200)
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(service.deletingPhotos.isEmpty)
        XCTAssertEqual(service.deletionFailure, .init(count: 1, declined: false))
        XCTAssertEqual(ids.first, 199)
    }

    func testDisconnectingEndsTheWaitWithoutAnError() {
        loadTwoPages()
        service.deletePhotos(["200"])
        service.activeDeviceChanged()
        XCTAssertTrue(service.deletingPhotos.isEmpty)
        XCTAssertNil(service.deletionFailure)
    }
}
