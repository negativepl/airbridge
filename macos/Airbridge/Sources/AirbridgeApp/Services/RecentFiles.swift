import Foundation

/// The files that last went between the phone and this Mac, for Home. Only
/// names and places are kept, never the files themselves, and a file deleted
/// or moved since is no longer listed.
@Observable
@MainActor
final class RecentFiles {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        let id: UUID
        let url: URL
        let isFolder: Bool
        let size: Int64
        let date: Date
        /// Received from the phone; otherwise sent to it.
        let fromPhone: Bool

        var name: String { url.lastPathComponent }
    }

    /// The newest ones still in place.
    private(set) var shown: [Entry] = []

    nonisolated static let shownCount = 3
    /// More than are shown, so some are left when the newest have been deleted.
    private static let keptCount = 20

    @ObservationIgnored private var entries: [Entry]
    @ObservationIgnored private let store: String
    private static let device = "this-mac"

    /// `store` is the name of the file on disk. A parameter so tests keep apart.
    init(store: String = "recent-files") {
        self.store = store
        entries = DeviceDataCache.shared.load([Entry].self, device: Self.device, name: store) ?? []
        refresh()
    }

    /// `size` is what was transferred, when it is not the size of `url`: a
    /// folder goes as an archive.
    func add(_ url: URL, size: Int64? = nil, fromPhone: Bool, date: Date = Date()) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        let entry = Entry(id: UUID(), url: url.standardizedFileURL, isFolder: values?.isDirectory == true,
                          size: size ?? Int64(values?.fileSize ?? 0), date: date, fromPhone: fromPhone)
        // Sent again, or saved again under a name that was free: one row.
        entries.removeAll { $0.url == entry.url }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(Self.keptCount))
        DeviceDataCache.shared.save(entries, device: Self.device, name: store)
        refresh()
    }

    /// Looks which files are still there.
    func refresh() {
        let all = entries
        guard !all.isEmpty else { return }
        Task {
            let present = await Self.present(among: all)
            guard all == entries, present != shown else { return }
            shown = present
        }
    }

    /// Away from the main thread: a file may lie on a server that is slow to answer.
    @concurrent
    private nonisolated static func present(among entries: [Entry]) async -> [Entry] {
        var found: [Entry] = []
        for entry in entries where found.count < shownCount {
            if FileManager.default.fileExists(atPath: entry.url.path) { found.append(entry) }
        }
        return found
    }
}
