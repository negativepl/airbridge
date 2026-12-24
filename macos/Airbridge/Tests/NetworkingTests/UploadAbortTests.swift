import XCTest
import Synchronization
@testable import Networking

/// The app shows a file as "receiving" from its first progress report. An
/// upload that ends without becoming a file must always say so, or the island
/// would stay on it for good.
final class UploadAbortTests: XCTestCase {

    private func upload(checksum: String?) async throws -> (status: Int, aborted: [String], received: Int) {
        let server = HttpUploadServer(port: 0)
        let aborted = Mutex<[String]>([])
        let received = Mutex(0)
        server.onUploadAborted = { filename, _ in aborted.withLock { $0.append(filename) } }
        await server.setCallbacks(
            onFileReceived: { _, _, _, url, _, _ in
                try? FileManager.default.removeItem(at: url)
                received.withLock { $0 += 1 }
            },
            onProgress: nil)
        await server.setSenderValidator { _ in true }
        try await server.start(tlsIdentity: TLSTestSupport.identity)
        let actualPort = await server.actualPort
        let port = try XCTUnwrap(actualPort)

        var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/upload")!)
        request.httpMethod = "POST"
        request.setValue("a.txt", forHTTPHeaderField: "X-Filename")
        if let checksum { request.setValue(checksum, forHTTPHeaderField: "X-Checksum-SHA256") }
        let session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        let (_, response) = try await session.upload(for: request, from: Data("hello".utf8))
        session.invalidateAndCancel()
        await server.stop()
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, aborted.withLock { $0 }, received.withLock { $0 })
    }

    func testAChecksumMismatchReportsTheUploadAborted() async throws {
        let result = try await upload(checksum: String(repeating: "0", count: 64))
        XCTAssertEqual(result.status, 400)
        XCTAssertEqual(result.aborted, ["a.txt"])
        XCTAssertEqual(result.received, 0)
    }

    func testACompleteUploadIsNotReportedAborted() async throws {
        let result = try await upload(checksum: nil)
        XCTAssertEqual(result.status, 200)
        XCTAssertEqual(result.aborted, [])
        XCTAssertEqual(result.received, 1)
    }
}
