import XCTest
import Protocol
@testable import AirbridgeApp

/// A gallery photo opens in the Preview app once its original has come over.
@MainActor
final class GalleryOpenInPreviewTests: XCTestCase {
    private var connection: ConnectionService!
    private var transfers: FileTransferService!
    private var gallery: GalleryService!
    private var opened: [URL] = []
    private var receive: (@Sendable (String, String, String, URL, String?, String, String?) -> Void)!
    private let photo = GalleryPhotoMeta(id: "preview-\(UUID().uuidString)", filename: "Zdjęcie 1.jpg", dateTaken: 7,
                                         width: 1, height: 1, size: 5, mimeType: "image/jpeg")

    override func setUp() async throws {
        connection = ConnectionService()
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "gallery-preview-test", name: "Phone")
        transfers = FileTransferService()
        transfers.configure(connectionService: connection)
        connection.fileTransferService = transfers
        gallery = GalleryService()
        gallery.configure(connectionService: connection)
        gallery.showInPreview = { [unowned self] in opened.append($0) }
        for _ in 0..<150 where receive == nil {
            receive = await connection.httpServer.onFileReceived
            if receive == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        _ = try XCTUnwrap(receive)
    }

    override func tearDown() async throws {
        if let file = GalleryService.previewFile(for: photo) {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
    }

    private func arrive(_ name: String, _ text: String = "photo") throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: temp)
        receive(name, "image/jpeg", "", temp, nil, "1.1.1.1", nil)
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    func testOpensTheOriginalUnderItsOwnName() async throws {
        gallery.openInPreview(photo)
        XCTAssertEqual(gallery.openingInPreview, photo.id)
        XCTAssertTrue(opened.isEmpty)
        try arrive(photo.filename)
        let done = await waitUntil { !opened.isEmpty }
        XCTAssertTrue(done)
        XCTAssertEqual(opened.first?.lastPathComponent, photo.filename)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(opened.first), encoding: .utf8), "photo")
        XCTAssertNil(gallery.openingInPreview)
        XCTAssertFalse(gallery.openInPreviewFailed)

        // The second time it is here already.
        gallery.openInPreview(photo)
        XCTAssertEqual(opened.count, 2)
        XCTAssertNil(gallery.openingInPreview)
    }

    func testFailureIsShown() async {
        gallery.openInPreview(photo)
        connection.httpServer.onUploadAborted?(photo.filename, "1.1.1.1", nil)
        let failed = await waitUntil { gallery.openInPreviewFailed }
        XCTAssertTrue(failed)
        XCTAssertNil(gallery.openingInPreview)
        XCTAssertTrue(opened.isEmpty)
    }

    func testAnotherPhoneCallsItOff() async throws {
        gallery.openInPreview(photo)
        gallery.activeDeviceChanged()
        XCTAssertNil(gallery.openingInPreview)
        try arrive(photo.filename)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(opened.isEmpty)
        XCTAssertFalse(gallery.openInPreviewFailed)
    }

    /// A file looked at in Files meanwhile does not take the photo's place.
    func testGalleryAndFilesDoNotGetInEachOthersWay() async throws {
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: other) }
        var file: URL?
        gallery.openInPreview(photo)
        transfers.requestPreview(filename: "other.pdf", saveTo: other, onProgress: { _ in }) { file = $0 }
        try arrive(photo.filename)
        try arrive("other.pdf", "file")
        let done = await waitUntil { !opened.isEmpty && file != nil }
        XCTAssertTrue(done)
        XCTAssertEqual(file, other)
    }

    func testNameFromThePhoneStaysInItsFolder() throws {
        let odd = GalleryPhotoMeta(id: "../../1", filename: "../../evil.jpg", dateTaken: 0, width: 1, height: 1, size: 1, mimeType: "image/jpeg")
        let url = try XCTUnwrap(GalleryService.previewFile(for: odd))
        XCTAssertEqual(url.lastPathComponent, "evil.jpg")
        XCTAssertTrue(url.path.contains("/airbridge-preview-cache/"))
        XCTAssertFalse(url.path.contains(".."))
    }

    func testToolbarSymbolExists() {
        XCTAssertNotNil(NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil))
    }
}
