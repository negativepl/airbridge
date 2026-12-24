import XCTest
@testable import AirbridgeApp

/// A dropped or chosen folder stands for every file in it.
@MainActor
final class DroppedFilesTests: XCTestCase {
    func testFolderGivesItsFilesAndAFileItself() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let inner = root.appendingPathComponent("inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["a.txt", "inner/b.txt", ".hidden"]
        for name in names { try Data("x".utf8).write(to: root.appendingPathComponent(name)) }

        XCTAssertEqual(Set(TransferViewModel.files(in: root).map(\.lastPathComponent)), ["a.txt", "b.txt"])
        let file = root.appendingPathComponent("a.txt")
        XCTAssertEqual(TransferViewModel.files(in: file), [file])
        XCTAssertEqual(TransferViewModel.files(in: root.appendingPathComponent("missing")), [])
    }

    func testDroppedFileGivesItsAddress() async {
        let file = URL(fileURLWithPath: "/tmp/zdjęcie z wakacji.jpg")
        let url = await TransferViewModel.fileURL(of: NSItemProvider(object: file as NSURL))
        XCTAssertEqual(url?.path, file.path)
        let none = await TransferViewModel.fileURL(of: NSItemProvider(object: "tekst" as NSString))
        XCTAssertNil(none)
    }
}
