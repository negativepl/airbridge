import XCTest
@testable import AirbridgeApp

/// "Send to Phone" in Finder: files go as they are, a folder as one ZIP.
@MainActor
final class FinderSendTests: XCTestCase {
    private var root: URL!
    private var connection: ConnectionService!
    private var service: FileTransferService!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("finder-send-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        connection = ConnectionService()
        service = FileTransferService()
        service.configure(connectionService: connection)
    }

    override func tearDown() async throws {
        service.connectionLost()
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(path.utf8).write(to: url)
        return url
    }

    private func connect() {
        connection.demoConnect(connectionId: "1.1.1.1:5", publicKey: "key", name: "Pixel")
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - Packing

    func testAFolderKeepsItsSubfoldersAndPolishNames() async throws {
        for path in ["Zdjęcia łąki/żółć.txt", "Zdjęcia łąki/pod folder/b.txt", "Zdjęcia łąki/.ukryty", "Zdjęcia łąki/.DS_Store"] {
            _ = try write(path)
        }
        let archive = try await FolderArchive.make(of: root.appendingPathComponent("Zdjęcia łąki"))
        XCTAssertEqual(archive.lastPathComponent, "Zdjęcia łąki.zip")

        let out = root.appendingPathComponent("out", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, out.path])
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("Zdjęcia łąki/pod folder/b.txt"), encoding: .utf8), "Zdjęcia łąki/pod folder/b.txt")
        XCTAssertTrue(exists(out.appendingPathComponent("Zdjęcia łąki/żółć.txt")))
        XCTAssertTrue(exists(out.appendingPathComponent("Zdjęcia łąki/.ukryty")))
        XCTAssertFalse(exists(out.appendingPathComponent("Zdjęcia łąki/.DS_Store")))
        // Bit 11 of the first entry's flags: the names are UTF-8.
        let header = try Data(contentsOf: archive).prefix(8)
        XCTAssertEqual(header[7] & 0x08, 0x08)

        FolderArchive.discard([archive])
        XCTAssertFalse(exists(archive.deletingLastPathComponent()))
    }

    func testNamesThatLookLikeOptionsArePacked() async throws {
        for name in ["-rf", "@lista"] {
            _ = try write("\(name)/a.txt")
            let archive = try await FolderArchive.make(of: root.appendingPathComponent(name))
            let out = root.appendingPathComponent("out" + name, isDirectory: true)
            try run("/usr/bin/ditto", ["-x", "-k", archive.path, out.path])
            XCTAssertTrue(exists(out.appendingPathComponent("\(name)/a.txt")), name)
            FolderArchive.discard([archive])
        }
    }

    func testDiscardingLeavesTheUsersFilesAlone() throws {
        let file = try write("mine.zip")
        FolderArchive.discard([file, root])
        XCTAssertTrue(exists(file))
    }

    func testAFolderThatCannotBeReadIsReported() async throws {
        let file = try write("Folder/locked.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        connect()
        service.sendPacked([root.appendingPathComponent("Folder")])
        let reported = await waitUntil { self.service.sendProblem == .notPacked(folder: "Folder") }
        XCTAssertTrue(reported)
        XCTAssertFalse(service.isWaitingForAccept)
        XCTAssertFalse(service.isPacking)
    }

    // MARK: - Sending

    func testWithoutAPhoneNothingIsPacked() throws {
        _ = try write("Folder/a.txt")
        service.sendPacked([root.appendingPathComponent("Folder")])
        XCTAssertEqual(service.sendProblem, .notConnected)
        XCTAssertFalse(service.isPacking)
        service.dismissSendProblem()
        XCTAssertNil(service.sendProblem)
    }

    func testAFolderIsPackedAndThenOffered() async throws {
        // A name of its own: other tests' archives share the directory.
        let name = "Folder \(UUID().uuidString)"
        _ = try write("\(name)/a.txt")
        connect()
        service.sendPacked([root.appendingPathComponent(name)])
        XCTAssertTrue(service.isPacking)
        XCTAssertEqual(service.fileTransferFileName, name)
        let offered = await waitUntil { !self.service.isPacking }
        XCTAssertTrue(offered)
        XCTAssertTrue(service.isWaitingForAccept)
        XCTAssertEqual(service.fileTransferFileName, "\(name).zip")

        // The offer comes to nothing: the archive goes, the folder stays.
        func archives() -> [String] {
            (try? FileManager.default.subpathsOfDirectory(atPath: FolderArchive.directory.path).filter { $0.hasSuffix("/\(name).zip") }) ?? []
        }
        XCTAssertEqual(archives().count, 1)
        service.connectionLost()
        let cleaned = await waitUntil { archives().isEmpty }
        XCTAssertTrue(cleaned)
        XCTAssertTrue(exists(root.appendingPathComponent("\(name)/a.txt")))
    }

    func testCancellingWhilePackingSendsNothing() async throws {
        _ = try write("Folder/a.txt")
        connect()
        service.sendPacked([root.appendingPathComponent("Folder")])
        service.cancelPendingTransfer()
        let stopped = await waitUntil { !self.service.isPacking }
        XCTAssertTrue(stopped)
        XCTAssertFalse(service.isWaitingForAccept)
        XCTAssertNil(service.sendProblem)
    }

    /// What was sent after the folder waits until the folder has gone.
    func testAFileSentDuringPackingWaitsItsTurn() async throws {
        _ = try write("Folder/a.txt")
        let file = try write("b.txt")
        connect()
        service.sendPacked([root.appendingPathComponent("Folder")])
        service.sendPacked([file])
        let offered = await waitUntil { !self.service.isPacking }
        XCTAssertTrue(offered)
        XCTAssertEqual(service.fileTransferFileName, "Folder.zip")
        service.connectionLost()
        let next = await waitUntil { self.service.fileTransferFileName == "b.txt" }
        XCTAssertTrue(next)
    }

    /// The question about a file from the phone keeps that file's name.
    func testAnOfferDuringPackingKeepsItsName() async throws {
        _ = try write("Folder/a.txt")
        connect()
        service.sendPacked([root.appendingPathComponent("Folder")])
        service.handleMessage(.fileTransferOffer(transferId: "t", filename: "photo.jpg", mimeType: "image/jpeg", fileSize: 5, destinationDir: nil), from: "1.1.1.1:5")
        let packed = await waitUntil { self.service.fileTransferFileName == "Folder.zip" }
        XCTAssertTrue(packed)
        XCTAssertTrue(service.hasIncomingOffer)
        XCTAssertEqual(service.incomingOfferName, "photo.jpg")
        service.acceptIncomingOffer()
        XCTAssertEqual(service.fileTransferFileName, "photo.jpg")
    }

    func testThePhoneLeavingDuringPackingIsReported() async throws {
        _ = try write("Folder/a.txt")
        connect()
        service.sendPacked([root.appendingPathComponent("Folder")])
        connection.debugDisconnectAll()
        let reported = await waitUntil { self.service.sendProblem == .notConnected }
        XCTAssertTrue(reported)
        XCTAssertFalse(service.isWaitingForAccept)
    }

    // MARK: - The service

    func testFilesComeOffThePasteboardAndAliasesAreFollowed() throws {
        let file = try write("a b ż.txt")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL, link as NSURL])
        XCTAssertEqual(FinderSendService.files(on: pasteboard).map(\.lastPathComponent), ["a b ż.txt", "a b ż.txt"])
        pasteboard.clearContents()
        pasteboard.setString("https://example.com", forType: .string)
        XCTAssertEqual(FinderSendService.files(on: pasteboard), [])
    }

    /// The click may have started the app: the phone gets time to connect.
    func testAClickJustAfterLaunchWaitsForThePhone() async throws {
        let file = try write("a.txt")
        let finder = FinderSendService(fileTransferService: service) { [unowned self] in connection.isConnected }
        finder.send([file])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(service.sendProblem)
        connect()
        let offered = await waitUntil { self.service.isWaitingForAccept }
        XCTAssertTrue(offered)
        XCTAssertEqual(service.fileTransferFileName, "a.txt")
    }

    func testAMissingPhoneIsReportedOnceTheTimeIsUp() async throws {
        let file = try write("a.txt")
        let finder = FinderSendService(fileTransferService: service) { [unowned self] in connection.isConnected }
        finder.connectionGrace = 0
        finder.send([file])
        let reported = await waitUntil { self.service.sendProblem == .notConnected }
        XCTAssertTrue(reported)
    }

    /// A Mac in a language AirBridge does not have falls back to this one.
    func testOtherLanguagesFallBackToEnglish() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources").standardizedFileURL
        for name in ["Info.plist", "Widget-Info.plist"] {
            let info = try XCTUnwrap(NSDictionary(contentsOf: resources.appendingPathComponent(name)))
            XCTAssertEqual(info["CFBundleDevelopmentRegion"] as? String, "en", name)
        }
    }

    /// Info.plist names the method Finder calls.
    func testTheMethodInInfoPlistExists() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Info.plist")
        let info = try XCTUnwrap(NSDictionary(contentsOf: plist.standardizedFileURL))
        let entry = try XCTUnwrap((info["NSServices"] as? [[String: Any]])?.first)
        let message = try XCTUnwrap(entry["NSMessage"] as? String)
        XCTAssertTrue(FinderSendService.instancesRespond(to: NSSelectorFromString("\(message):userData:error:")))
    }
}
