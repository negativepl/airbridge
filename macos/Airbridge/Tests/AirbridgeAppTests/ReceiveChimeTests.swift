import XCTest
import Networking
@testable import AirbridgeApp
@testable import Protocol

/// A series of files makes one sound, after its last file.
@MainActor
final class ReceiveChimeTests: XCTestCase {
    private var played = 0

    private func chime(patience: Duration = .milliseconds(400)) -> ReceiveChime {
        ReceiveChime(landing: .milliseconds(30), patience: patience) { [unowned self] in played += 1 }
    }

    func testOneFileSoundsAtOnce() async throws {
        let chime = chime(patience: .seconds(30))
        chime.expect(1)
        chime.progressed("a")
        chime.settled("a", saved: true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(played, 1)
    }

    func testTenFilesSoundOnceAfterTheLast() async throws {
        let chime = chime(patience: .seconds(30))
        chime.expect(10)
        for i in 1...10 {
            chime.progressed("\(i)")
            chime.settled("\(i)", saved: true)
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(played, i == 10 ? 1 : 0, "after file \(i)")
        }
    }

    func testAFileThatNeverComesDoesNotSilenceTheRest() async throws {
        let chime = chime()
        chime.expect(3)
        chime.settled("a", saved: true)
        chime.settled("b", saved: true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(played, 0)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(played, 1)
        // And the next file is not kept waiting for it.
        chime.expect(1)
        chime.settled("c", saved: true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(played, 2)
    }

    func testALongFileKeepsTheSeriesOpen() async throws {
        let chime = chime()
        chime.expect(2)
        chime.progressed("video")
        chime.settled("photo", saved: true)
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(100))
            chime.progressed("video")
        }
        XCTAssertEqual(played, 0)
        chime.settled("video", saved: true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(played, 1)
    }

    func testABrokenFileMakesNoSound() async throws {
        let chime = chime()
        chime.expect(1)
        chime.progressed("a")
        chime.settled("a", saved: false)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(played, 0)
    }

    func testALostConnectionEndsTheSeries() async throws {
        let chime = chime(patience: .seconds(30))
        chime.expect(5)
        chime.settled("a", saved: true)
        chime.connectionLost()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(played, 1)
    }

    /// Ten offers accepted at once, received through the server's callbacks.
    func testTenAcceptedPhotosSoundOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chime-\(UUID().uuidString)")
        let previous = UserDefaults.standard.string(forKey: "downloadFolder")
        UserDefaults.standard.set(folder.path, forKey: "downloadFolder")
        defer {
            UserDefaults.standard.set(previous, forKey: "downloadFolder")
            try? FileManager.default.removeItem(at: folder)
        }
        let connection = ConnectionService(), service = FileTransferService()
        service.receiveChime = chime(patience: .seconds(30))
        service.configure(connectionService: connection)
        var receive = await connection.httpServer.onFileReceived
        for _ in 0..<50 where receive == nil {
            try await Task.sleep(for: .milliseconds(20))
            receive = await connection.httpServer.onFileReceived
        }
        let received = try XCTUnwrap(receive)
        for i in 1...10 {
            service.handleMessage(.fileTransferOffer(transferId: "t\(i)", filename: "p\(i).jpg", mimeType: "image/jpeg",
                                                     fileSize: 4, destinationDir: nil))
        }
        service.acceptIncomingOffer()
        for i in 1...10 {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("test".utf8).write(to: temp)
            service.receiveProgressed(filename: "p\(i).jpg", bytesReceived: 4, totalBytes: 4, senderHost: "phone")
            received("p\(i).jpg", "image/jpeg", "", temp, nil, "phone", nil)
            try await Task.sleep(for: .milliseconds(60))
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 10)
        XCTAssertEqual(played, 1)
    }
}
