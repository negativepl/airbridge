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

    /// A throwaway identity with a key that starts with a zero byte. macOS
    /// imports it as nothing, and up to 3.7.0 a Mac that made one kept it.
    func testAnIdentityMacOSCannotUseIsReplaced() throws {
        let unusable = try XCTUnwrap(Data(base64Encoded: """
        MIIDGgIBAzCCAuAGCSqGSIb3DQEHAaCCAtEEggLNMIICyTCCAb8GCSqGSIb3DQEHBqCCAbAwggGsAgEAMIIBpQYJKoZIhvcNAQcB
        MBwGCiqGSIb3DQEMAQYwDgQIVO4NUtQE4ewCAggAgIIBeDuh0F+cb4g8WC57aY64kN+t/ScHzBNrWLto1BoXpWbqzq4XKRnNFIvR
        e0v0IQwOTNRA0cTKxM362CgynnF/nTT6wlBdmb7A8fLXyNrBqMKMCdZiOn/t3H2Y+QW0sMh2bAPnB3PPkdGzTVP7xdsmZcMxds1k
        HXjSKQfaaczcKHMkSF1zX8NMgU4X6kyD7Gy0upuBvTN9/u4HD8FDonSzXn6eR5WAtUz+NK/U/A+hEyU1DK/YgBuOYWiq53JGUbfd
        Xdamhug0Pb43gEa3pZZGEN3otAe3Z+d0hh2osp5DuzcyrwVZQnVAUWgSKF0Wo3cO0KOUMnuJzOPZXBfe8E65g94zKf26JyyCvzrH
        zJ2sL3SICNtewqrHZmxE5oU+2Ew481ts7kyEJk5LARC43j8NL4k9Nfbt4jlPMH/uV7Xp8cpQbhLH+QsgB9VDIuWNqdr+5SbCfe1w
        oXMIi7QlmT7y0ETZiU8daa8PC4AkIxfm5qEZmNzpcqFqezMwggECBgkqhkiG9w0BBwGggfQEgfEwge4wgesGCyqGSIb3DQEMCgEC
        oIG0MIGxMBwGCiqGSIb3DQEMAQMwDgQIg7/hqJPE1q4CAggABIGQKXSw95mIUnkjWP9BfTcgGgresqxpH6bsR4oHpkZErjgwFOrN
        2PxgEV0oiwTRkYtnEpwF7feX9k2hg/7rKlRFv1b7BGFb7swAa7WubSm8SwhgkHNCkytPAMMzlkjmRqFOPPGGCYwS9bs7khZ6Dl/0
        BxYSa3CQRLkuQavloyQq4v2x2fl4cBmEqz/2v9T9tnNKMSUwIwYJKoZIhvcNAQkVMRYEFIAqvlPHtxupIQPBF0kzx8wWjCFfMDEw
        ITAJBgUrDgMCGgUABBRci9Q5RE3M+lG3sqEm2IDX6vwH4wQIuGFYgyE3c5sCAggA
        """, options: .ignoreUnknownCharacters))
        let storage = InMemoryStorage()
        storage.save(unusable, account: "tls_identity_p12")

        let fingerprint = try TLSIdentityManager(storage: storage).certificateFingerprint()
        XCTAssertNotEqual(storage.load(account: "tls_identity_p12"), unusable)
        XCTAssertEqual(try TLSIdentityManager(storage: storage).certificateFingerprint(), fingerprint)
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
