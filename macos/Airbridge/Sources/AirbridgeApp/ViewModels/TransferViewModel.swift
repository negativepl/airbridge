import Foundation
import UniformTypeIdentifiers
import AppKit

/// Sends files picked in a panel or dropped on Home.
@MainActor
final class TransferViewModel {
    private let fileTransferService: FileTransferService

    init(fileTransferService: FileTransferService) {
        self.fileTransferService = fileTransferService
    }

    /// Everything dropped goes out together, so the phone asks once.
    func sendDropped(_ providers: [NSItemProvider]) {
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.fileURL(of: provider) { urls.append(url) }
            }
            fileTransferService.sendFiles(urls.flatMap(Self.files(in:)))
        }
    }

    static func fileURL(of provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                done.resume(returning: (item as? URL)
                    ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
            }
        }
    }

    /// Asks for files or folders and sends what they hold.
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        fileTransferService.sendFiles(panel.urls.flatMap(Self.files(in:)))
    }

    /// The file itself, or every file inside a folder.
    static func files(in url: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue { return [url] }
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [URL] = []
        for case let fileURL as URL in enumerator {
            if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                result.append(fileURL)
            }
        }
        return result
    }
}
