import XCTest
@testable import AirbridgeSecurity

final class TLSIdentityManagerTests: XCTestCase {
    private let service = "com.airbridge.tests.tls.\(UUID().uuidString)"

    override func tearDown() {
        KeychainStorage(service: service).delete(account: "tls_identity_p12")
        super.tearDown()
    }

    func testCreatesIdentityAndStableFingerprint() throws {
        let manager = TLSIdentityManager(storage: KeychainStorage(service: service))
        let identity = try manager.identity()
        var cert: SecCertificate?
        SecIdentityCopyCertificate(identity, &cert)
        XCTAssertNotNil(cert)

        let fp1 = try manager.certificateFingerprint()
        XCTAssertEqual(fp1.count, 64)                      // SHA-256 hex
        XCTAssertEqual(fp1, fp1.lowercased())

        // Second manager over the same storage loads the SAME identity.
        let manager2 = TLSIdentityManager(storage: KeychainStorage(service: service))
        XCTAssertEqual(try manager2.certificateFingerprint(), fp1)
    }

    func testCorruptedBlobThrowsImportFailed() throws {
        let storage = InMemoryStorage()
        storage.save(Data("garbage".utf8), account: "tls_identity_p12")
        let manager = TLSIdentityManager(storage: storage)
        XCTAssertThrowsError(try manager.identity()) { error in
            guard case TLSIdentityError.importFailed = error else { return XCTFail("expected importFailed, got \(error)") }
        }
    }

    /// Pairing on a fresh install asks for the identity twice from the main
    /// thread. While the first call creates it, nothing else may run there: the
    /// second one would wait for a lock its own thread holds, forever.
    /// Not `async`: such a test occupies the main queue, which hides the problem.
    @MainActor
    func testNothingElseRunsOnTheMainThreadWhileTheIdentityIsCreated() throws {
        let manager = TLSIdentityManager(storage: InMemoryStorage())
        let ran = expectation(description: "the other work")
        var ranMeanwhile = false
        Task { @MainActor in
            ranMeanwhile = true
            ran.fulfill()
        }
        _ = try manager.identity()
        XCTAssertFalse(ranMeanwhile)
        wait(for: [ran], timeout: 5)
    }
}
