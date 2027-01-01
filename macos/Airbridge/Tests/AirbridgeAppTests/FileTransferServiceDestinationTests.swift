import XCTest
@testable import AirbridgeApp

/// Tests that `FileTransferService.uniqueDestination(in:filename:)` is immune
/// to path-traversal attacks via network-supplied filenames.
@MainActor
final class FileTransferServiceDestinationTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("airbridge-dest-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Path traversal containment

    /// A crafted `../../escape.sh` must NOT produce a URL outside `tempDir`.
    /// Pre-fix, `uniqueDestination` called `dir.appendingPathComponent(filename)`
    /// directly, so `../../escape.sh` would have resolved outside the target dir.
    /// Post-fix it must return nil (traversal rejected) or a URL inside `tempDir`.
    func testTraversalFilenameDoesNotEscapeDestinationDir() {
        let result = FileTransferService.uniqueDestination(in: tempDir, filename: "../../escape.sh")
        // The only safe outcomes are:
        // 1. nil  — traversal rejected entirely (preferred for a pure `..` component)
        // 2. A URL that still lives inside tempDir (e.g. tempDir/escape.sh)
        if let url = result {
            let dirPath = tempDir.standardizedFileURL.path
            let prefix = dirPath.hasSuffix("/") ? dirPath : dirPath + "/"
            XCTAssertTrue(
                url.standardizedFileURL.path.hasPrefix(prefix),
                "uniqueDestination must not escape tempDir; got \(url.path)"
            )
        }
        // nil is also an accepted (and preferred) outcome — no assertion needed for that branch
    }

    /// A deeply nested traversal must also be contained.
    func testDeepTraversalFilenameIsContained() {
        let result = FileTransferService.uniqueDestination(
            in: tempDir, filename: "../../../Library/LaunchAgents/evil.plist"
        )
        if let url = result {
            let dirPath = tempDir.standardizedFileURL.path
            let prefix = dirPath.hasSuffix("/") ? dirPath : dirPath + "/"
            XCTAssertTrue(
                url.standardizedFileURL.path.hasPrefix(prefix),
                "uniqueDestination must not escape tempDir; got \(url.path)"
            )
        }
    }

    /// A plain filename with no traversal components must work normally.
    func testPlainFilenameProducesURLInsideDir() throws {
        let result = try XCTUnwrap(
            FileTransferService.uniqueDestination(in: tempDir, filename: "photo.jpg"),
            "Plain filename must produce a non-nil URL"
        )
        let dirPath = tempDir.standardizedFileURL.path
        let prefix = dirPath.hasSuffix("/") ? dirPath : dirPath + "/"
        XCTAssertTrue(result.standardizedFileURL.path.hasPrefix(prefix))
        XCTAssertEqual(result.lastPathComponent, "photo.jpg")
    }

    /// When a file with the same name already exists the dedup counter is applied.
    func testDedupCounterAppliedWhenFileExists() throws {
        // Create photo.jpg inside tempDir so the first candidate collides.
        let existing = tempDir.appendingPathComponent("photo.jpg")
        FileManager.default.createFile(atPath: existing.path, contents: Data())

        let result = try XCTUnwrap(
            FileTransferService.uniqueDestination(in: tempDir, filename: "photo.jpg")
        )
        XCTAssertEqual(result.lastPathComponent, "photo (2).jpg")
        let dirPath = tempDir.standardizedFileURL.path
        let prefix = dirPath.hasSuffix("/") ? dirPath : dirPath + "/"
        XCTAssertTrue(result.standardizedFileURL.path.hasPrefix(prefix))
    }

    func testReceivedFilesGoToTheHomeFolderUnlessAnotherOneWasChosen() {
        let name = "destination-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(FileTransferService.downloadFolder(defaults).path, home.appendingPathComponent("AirBridge").path)
        defaults.set("/tmp/chosen", forKey: "downloadFolder")
        XCTAssertEqual(FileTransferService.downloadFolder(defaults).path, "/tmp/chosen")
    }

    /// Three files of one name: two sent by the phone, one saved from a preview.
    func testAReceivedFileNeverReplacesAnother() async throws {
        let folder = tempDir.appendingPathComponent("received")
        let previous = UserDefaults.standard.string(forKey: "downloadFolder")
        UserDefaults.standard.set(folder.path, forKey: "downloadFolder")
        defer { UserDefaults.standard.set(previous, forKey: "downloadFolder") }
        let connection = ConnectionService(), service = FileTransferService()
        service.configure(connectionService: connection)
        var receive = await connection.httpServer.onFileReceived
        for _ in 0..<50 where receive == nil {
            try await Task.sleep(for: .milliseconds(20))
            receive = await connection.httpServer.onFileReceived
        }
        let received = try XCTUnwrap(receive)
        func temp(_ text: String) throws -> URL {
            let url = tempDir.appendingPathComponent(UUID().uuidString)
            try Data(text.utf8).write(to: url)
            return url
        }
        // Both at once, as when several files are sent together.
        received("photo.jpg", "image/jpeg", "", try temp("first"), nil, "phone", nil)
        received("photo.jpg", "image/jpeg", "", try temp("second"), nil, "phone", nil)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(service.saveToDownloads(fileAt: try temp("third"), filename: "photo.jpg")?.lastPathComponent, "photo (3).jpg")

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                       ["photo (2).jpg", "photo (3).jpg", "photo.jpg"])
        let contents = try ["photo.jpg", "photo (2).jpg", "photo (3).jpg"].map {
            try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)
        }
        XCTAssertEqual(Set(contents), ["first", "second", "third"])
    }
}
