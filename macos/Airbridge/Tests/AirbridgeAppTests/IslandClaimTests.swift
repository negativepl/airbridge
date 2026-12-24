import XCTest
@testable import AirbridgeApp
@testable import Protocol

/// A result (received, rejected, failed) stays on the island for a moment and
/// is then cleared on a timer. Something newer may be there by then, and the
/// old result's cleanup must leave it alone.
@MainActor
final class IslandClaimTests: XCTestCase {

    private func offer(_ id: String, to service: FileTransferService) {
        service.handleMessage(
            .fileTransferOffer(transferId: id, filename: "\(id).pdf",
                               mimeType: "application/pdf", fileSize: 1234, destinationDir: nil)
        )
    }

    private func rejectedService() -> FileTransferService {
        let service = FileTransferService()
        service.rejectedHold = 0.05
        offer("first", to: service)
        service.rejectIncomingOffer()
        return service
    }

    func testARejectionClearsItself() async throws {
        let service = rejectedService()
        try await Task.sleep(for: .seconds(1.1))
        XCTAssertFalse(service.isRejected)
        XCTAssertEqual(service.fileTransferFileName, "")
        XCTAssertFalse(service.isReceivingFile)
    }

    func testAnOfferAfterARejectionKeepsItsName() async throws {
        let service = rejectedService()
        offer("second", to: service)
        XCTAssertFalse(service.isRejected)
        try await Task.sleep(for: .seconds(1.1))
        XCTAssertTrue(service.hasIncomingOffer)
        XCTAssertEqual(service.fileTransferFileName, "second.pdf")
        XCTAssertTrue(service.isReceivingFile)
    }

    /// Accepted before the old cleanup ran: it must not drop the wait for the
    /// first byte, or the island falls back to the drop zone.
    func testAnAcceptedOfferAfterARejectionStillWaits() async throws {
        let service = rejectedService()
        offer("second", to: service)
        service.acceptIncomingOffer()
        try await Task.sleep(for: .seconds(1.1))
        XCTAssertTrue(service.isAwaitingAcceptedTransfer)
        XCTAssertEqual(service.fileTransferFileName, "second.pdf")
    }

    func testAnUploadAfterARejectionIsShownAsReceiving() async throws {
        let service = rejectedService()
        service.receiveProgressed(filename: "next.mov", bytesReceived: 30, totalBytes: 100, senderHost: "phone")
        XCTAssertFalse(service.isRejected)
        try await Task.sleep(for: .seconds(1.1))
        XCTAssertEqual(service.fileTransferProgress, 0.3, accuracy: 0.001)
        XCTAssertEqual(service.fileTransferFileName, "next.mov")
        XCTAssertTrue(service.isReceivingFile)
    }

    /// An answer to an offer replaces a finished transfer's result.
    func testAcceptingDropsAFinishedTransfersProgress() {
        let service = FileTransferService()
        offer("second", to: service)
        service.receiveProgressed(filename: "done.mov", bytesReceived: 100, totalBytes: 100, senderHost: "phone")
        service.acceptIncomingOffer()
        XCTAssertEqual(service.fileTransferProgress, 0)
        XCTAssertTrue(service.isReceivingFile)
        XCTAssertTrue(service.isAwaitingAcceptedTransfer)
    }

    /// The connection drops halfway through a file: it must not stay on the
    /// island as "receiving".
    func testConnectionLossClearsAHalfReceivedFile() {
        let service = FileTransferService()
        service.receiveProgressed(filename: "half.mov", bytesReceived: 43, totalBytes: 100, senderHost: "phone")
        service.connectionLost()
        XCTAssertEqual(service.fileTransferProgress, 0)
        XCTAssertFalse(service.isReceivingFile)
        XCTAssertEqual(service.fileTransferFileName, "")
    }

    /// Files arrive side by side: the one that takes the island next may be
    /// far along, and those bytes did not arrive in the last moment.
    func testSpeedCountsOnlyBytesSinceTheFileTookTheIsland() async throws {
        let service = FileTransferService()
        service.receiveProgressed(filename: "big.mov", bytesReceived: 500_000_000, totalBytes: 1_000_000_000, senderHost: "phone")
        try await Task.sleep(for: .milliseconds(400))
        service.receiveProgressed(filename: "big.mov", bytesReceived: 510_000_000, totalBytes: 1_000_000_000, senderHost: "phone")
        XCTAssertGreaterThan(service.transferSpeed, 0)
        XCTAssertLessThan(service.transferSpeed, 30_000_000)
    }

    /// Rejecting an offer while a file is arriving leaves that file alone.
    func testRejectingDuringATransferKeepsItsProgress() async throws {
        let service = FileTransferService()
        service.rejectedHold = 0.05
        service.receiveProgressed(filename: "big.mov", bytesReceived: 10, totalBytes: 100, senderHost: "phone")
        offer("second", to: service)
        service.rejectIncomingOffer()
        service.receiveProgressed(filename: "big.mov", bytesReceived: 40, totalBytes: 100, senderHost: "phone")
        try await Task.sleep(for: .seconds(1.1))
        XCTAssertEqual(service.fileTransferProgress, 0.4, accuracy: 0.001)
    }
}
