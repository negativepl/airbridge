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
}
