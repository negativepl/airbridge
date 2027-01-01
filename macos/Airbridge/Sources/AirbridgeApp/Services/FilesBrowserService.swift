import Foundation
import AppKit
import Protocol

enum FileSortKey: String, CaseIterable, Identifiable {
    case name, size, modified, type
    var id: String { rawValue }
}

enum FileViewMode: String {
    case list, grid
}

struct FolderStats: Equatable, Codable {
    let dirCount: Int
    let fileCount: Int
    let totalSize: Int64
}

@Observable
@MainActor
final class FilesBrowserService: MessageHandler, ActiveDeviceObserver {

    private(set) var currentPath: String = ""
    private(set) var entries: [FileEntry] = []
    private(set) var totalCount: Int = 0
    private(set) var currentPage: Int = 0
    private(set) var isLoading: Bool = false
    /// The last listing request received no response within `requestTimeout`.
    /// Views show a retryable failure state instead of spinning forever.
    private(set) var loadFailed: Bool = false
    private(set) var needsPermission: Bool = false
    private(set) var hasLoadedOnce: Bool = false
    /// Thumbnails by relative path, each observed on its own (see Thumbnail).
    @ObservationIgnored private let thumbnails = ThumbnailBoxes()
    func thumbnail(for path: String) -> Thumbnail { thumbnails.box(for: path) }
    private(set) var folderStats: [String: FolderStats] = [:]  // relativePath -> stats
    /// "<path>|<query>" of the listing now in `entries`; nil = nothing known
    /// yet for the place on screen (the view then waits, header in place).
    private(set) var listingKey: String? = nil
    var hasListing: Bool { listingKey == Self.listingKey(currentPath, searchQuery) }
    private static func listingKey(_ path: String, _ query: String) -> String { "\(path)|\(query)" }
    /// Identity of the Table. Bumped when another folder opens, and when a
    /// reply would replace or reorder rows already on screen: one table with
    /// all its rows swapped played a row animation that held clicks for
    /// ~570 ms (measured 2026-10-10).
    private(set) var tableID = 0
    /// The child folder to select after going back or up, as the Finder
    /// selects the folder you came from.
    private(set) var revealOnOpen: String? = nil
    func consumeReveal() { revealOnOpen = nil }

    // MARK: - Preview (QuickLook)
    /// Czy pokazać okno podglądu. Bindowane do .sheet w widoku.
    var isPreviewPresented: Bool = false
    private(set) var previewURL: URL? = nil       // gotowy plik w cache (nil = jeszcze pobieram)
    private(set) var previewName: String = ""
    private(set) var previewFailed: Bool = false
    private(set) var previewProgress: Double = 0  // 0…1 w trakcie pobierania do podglądu

    private(set) var searchQuery: String = ""
    /// Komunikat błędu ostatniego usuwania (nil = brak). UI pokazuje alert i czyści.
    var deleteError: String? = nil
    var sortBy: FileSortKey = .name {
        didSet { guard oldValue != sortBy, !isLoadingSortPrefs else { return }; persistSort(); reload() }
    }
    var sortAscending: Bool = true {
        didSet { guard oldValue != sortAscending, !isLoadingSortPrefs else { return }; persistSort(); reload() }
    }
    var foldersFirst: Bool = true {
        didSet { guard oldValue != foldersFirst, !isLoadingSortPrefs else { return }; persistSort(); reload() }
    }
    /// Czy aktualnie pokazujemy wyniki wyszukiwania (globalne, rekurencyjne).
    var isSearching: Bool { !searchQuery.isEmpty }

    private var isLoadingSortPrefs = false
    private var requestedThumbnails: Set<String> = []
    /// Folders whose stats request timed out: they show "—" and are not
    /// asked again while the folder is on screen.
    private var failedFolderStats: Set<String> = []
    /// Folders whose stats are kept on screen while the phone recounts them
    /// (the folder changed since they were counted).
    @ObservationIgnored private var staleFolderStats: Set<String> = []
    /// Stats requests awaiting the phone, each with its own timeout.
    @ObservationIgnored private var statsInFlight: [String: Task<Void, Never>] = [:]
    /// Folder sizes are walked recursively on the phone; a few at a time
    /// fill the column quickly without flooding its storage.
    private let maxStatsInFlight = 3
    var statsInFlightCount: Int { statsInFlight.count }
    private let pageSize = 200
    /// How long a listing / folder-stats request may wait for the phone's
    /// response before it counts as lost (frozen phone app, reply dropped on
    /// a live socket). Internal so tests can shorten it.
    @ObservationIgnored var requestTimeout: TimeInterval = 20
    @ObservationIgnored private var listWatchdogTask: Task<Void, Never>?
    private weak var connectionService: ConnectionService?
    private weak var fileTransferService: FileTransferService?

    func configure(connectionService: ConnectionService, fileTransferService: FileTransferService) {
        self.connectionService = connectionService
        self.fileTransferService = fileTransferService
        // A file just uploaded into the folder on screen: show it without
        // making the user reload. (nil = the phone's default download folder,
        // which is not a browsed path, so nothing to refresh.)
        fileTransferService.onOutgoingTransferCompleted = { [weak self] destinationDir in
            guard let self, let destinationDir, destinationDir == self.currentPath else { return }
            self.reload()
        }
    }

    // MARK: - Cache

    private var deviceKey: String? { connectionService?.activeDevice?.publicKey }
    private let cache = DeviceDataCache.shared

    /// Folders seen in this session, as the Finder keeps a network volume's:
    /// going back shows the folder at once while the phone sends the current
    /// listing, which then replaces it. RAM only — a listing kept on disk
    /// could be days old and showed contents that were no longer there.
    private struct SessionListing {
        let entries: [FileEntry]
        let totalCount: Int
        let needsPermission: Bool
        let folderStats: [String: FolderStats]
    }
    @ObservationIgnored private var sessionListings: [String: SessionListing] = [:]

    /// One listing per (path, sort order); search results are never kept.
    private func sessionKey(for path: String) -> String {
        "\(path)|\(sortBy.rawValue)|\(sortAscending)|\(foldersFirst)"
    }

    private func rememberListing() {
        guard !isSearching else { return }
        sessionListings[sessionKey(for: currentPath)] = SessionListing(
            entries: entries, totalCount: totalCount, needsPermission: needsPermission,
            folderStats: folderStats.filter { key, _ in entries.contains { $0.relativePath == key } })
    }

    private func restoreSessionListing(path: String) {
        guard !isSearching, let seen = sessionListings[sessionKey(for: path)] else { return }
        entries = seen.entries
        totalCount = seen.totalCount
        needsPermission = seen.needsPermission
        folderStats = seen.folderStats
        hasLoadedOnce = true
        listingKey = Self.listingKey(path, "")
    }

    private enum DefaultsKey {
        static let sortBy        = "files.sortBy"
        static let sortAscending = "files.sortAscending"
        static let foldersFirst  = "files.foldersFirst"
    }

    func loadPersistedSort() {
        isLoadingSortPrefs = true
        let d = UserDefaults.standard
        if let raw = d.string(forKey: DefaultsKey.sortBy), let key = FileSortKey(rawValue: raw) {
            sortBy = key
        }
        if d.object(forKey: DefaultsKey.sortAscending) != nil {
            sortAscending = d.bool(forKey: DefaultsKey.sortAscending)
        }
        if d.object(forKey: DefaultsKey.foldersFirst) != nil {
            foldersFirst = d.bool(forKey: DefaultsKey.foldersFirst)
        }
        isLoadingSortPrefs = false
    }

    private func persistSort() {
        let d = UserDefaults.standard
        d.set(sortBy.rawValue, forKey: DefaultsKey.sortBy)
        d.set(sortAscending, forKey: DefaultsKey.sortAscending)
        d.set(foldersFirst, forKey: DefaultsKey.foldersFirst)
    }

    /// Breadcrumb segmenty bieżącej ścieżki.
    var breadcrumbs: [String] {
        currentPath.split(separator: "/").map(String.init)
    }

    // MARK: - Navigation

    /// Folders left behind with Back / Forward, as the Finder keeps them.
    private(set) var backStack: [String] = []
    private(set) var forwardStack: [String] = []

    func goBack() {
        guard let path = backStack.popLast() else { return }
        forwardStack.append(currentPath)
        open(path: path, recordHistory: false)
    }

    func goForward() {
        guard let path = forwardStack.popLast() else { return }
        backStack.append(currentPath)
        open(path: path, recordHistory: false)
    }

    func open(path: String, page: Int = 0, recordHistory: Bool = true) {
        guard let connectionService, connectionService.isConnected else { return }
        isLoading = true
        loadFailed = false
        if page == 0 {
            // A reload, a sort change or a refresh after a delete or upload:
            // the rows and their sizes stay while the phone answers.
            let samePlace = Self.listingKey(path, searchQuery) == listingKey
            if recordHistory, hasLoadedOnce, path != currentPath {
                backStack.append(currentPath)
                forwardStack.removeAll()
            }
            if path != currentPath {
                revealOnOpen = Self.childLeading(from: path, to: currentPath)
            }
            // Another folder, or search results in place of the folder: a
            // fresh table (see tableID).
            if !samePlace { tableID += 1 }
            currentPath = path
            cancelStatsRequests()
            failedFolderStats = []
            staleFolderStats = []
            currentPage = 0
            if !samePlace {
                // Thumbnails stay for the session (keyed by path): a folder you
                // go back to shows its pictures with the listing.
                entries = []
                folderStats = [:]
                listingKey = nil
                totalCount = 0
                restoreSessionListing(path: path)
            }
            // A folder left before all its sizes came in carries on at once.
            if hasListing { requestFolderStats() }
        }
        let message = Message.filesListRequest(
            path: path, page: page, pageSize: pageSize,
            sortBy: sortBy.rawValue,
            sortDir: sortAscending ? "asc" : "desc",
            foldersFirst: foldersFirst,
            query: searchQuery
        )
        Task { try? await connectionService.sendToActive(message) }
        startListWatchdog()
    }

    /// Fails the in-flight listing request when no response arrives within
    /// `requestTimeout` — the WebSocket itself still looks healthy in that
    /// case, so without this the view would spin forever.
    private func startListWatchdog() {
        listWatchdogTask?.cancel()
        listWatchdogTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.requestTimeout * 1_000_000_000))
            guard !Task.isCancelled, self.isLoading else { return }
            self.isLoading = false
            self.loadFailed = true
        }
    }

    func reload() { open(path: currentPath, recordHistory: false) }

    /// The child of `parent` on the way to `old` ("DCIM" from "" to
    /// "DCIM/Camera"), or nil when `old` is not inside `parent`.
    private static func childLeading(from parent: String, to old: String) -> String? {
        guard !old.isEmpty, old != parent else { return nil }
        let rest: Substring
        if parent.isEmpty { rest = Substring(old) }
        else if old.hasPrefix(parent + "/") { rest = old.dropFirst(parent.count + 1) }
        else { return nil }
        guard let first = rest.split(separator: "/").first else { return nil }
        return parent.isEmpty ? String(first) : parent + "/" + first
    }

    private var searchTask: Task<Void, Never>?

    /// Ustawia frazę z debounce ~300 ms; min. 2 znaki, inaczej czyści wyszukiwanie.
    func setSearchQuery(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        searchTask?.cancel()
        let effective = trimmed.count >= 2 ? trimmed : ""
        guard effective != searchQuery else { return }
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return   // anulowane — nic nie rób
            }
            guard let self else { return }
            self.searchQuery = effective
            self.open(path: self.currentPath)
        }
    }

    func navigateUp() {
        guard !currentPath.isEmpty else { return }
        var segments = currentPath.split(separator: "/").map(String.init)
        segments.removeLast()
        open(path: segments.joined(separator: "/"))
    }

    /// Wejście do folderu lub podgląd pliku w aplikacji (QuickLook).
    func activate(_ entry: FileEntry) {
        if entry.isDirectory {
            if !searchQuery.isEmpty {
                searchTask?.cancel()
                searchQuery = ""
            }
            open(path: entry.relativePath)
        } else {
            preview(entry)
        }
    }

    // MARK: - Preview

    /// Ścieżka w cache podglądu. Klucz = data modyfikacji + ścieżka (unika kolizji nazw
    /// i nieaktualnego cache), rozszerzenie zachowane na końcu — QuickLook po nim dobiera podgląd.
    private func previewCacheURL(for entry: FileEntry) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("airbridge-preview-cache", isDirectory: true)
        let safePath = entry.relativePath.replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("\(entry.modified)-\(safePath)")
    }

    /// Otwiera podgląd: z cache jeśli plik już pobrany, inaczej pobiera raz do cache.
    func preview(_ entry: FileEntry) {
        guard !entry.isDirectory else { return }
        fileTransferService?.cancelPendingPreview(filename: previewName)
        previewName = entry.name
        previewFailed = false
        previewProgress = 0
        isPreviewPresented = true

        let cacheURL = previewCacheURL(for: entry)
        if FileManager.default.fileExists(atPath: cacheURL.path) {
            previewURL = cacheURL
            return
        }
        previewURL = nil
        fileTransferService?.requestPreview(
            filename: entry.name,
            saveTo: cacheURL,
            onProgress: { [weak self] p in self?.previewProgress = p },
            completion: { [weak self] saved in
                guard let self else { return }
                if let saved { self.previewURL = saved } else { self.previewFailed = true }
            }
        )
        download(entry)
    }

    /// Zapisuje aktualnie podglądany plik do Downloads (reużywa pobranych bajtów z cache).
    func saveCurrentPreviewToDownloads() {
        guard let url = previewURL else { return }
        fileTransferService?.saveToDownloads(fileAt: url, filename: previewName)
    }

    /// Zamyka podgląd i anuluje ewentualne oczekujące pobranie.
    func dismissPreview() {
        isPreviewPresented = false
        previewURL = nil
        fileTransferService?.cancelPendingPreview(filename: previewName)
        previewName = ""
        previewFailed = false
    }

    func loadNextPage() {
        let nextPage = currentPage + 1
        let totalPages = (totalCount + pageSize - 1) / pageSize
        guard nextPage < totalPages, !isLoading else { return }
        open(path: currentPath, page: nextPage)
    }

    // MARK: - Thumbnails

    /// Shows the disk-cached thumbnail, or asks the phone for it. Reading and
    /// decoding run off the main thread: done on it, a folder's worth of
    /// thumbnails held up clicks until they were all in.
    func requestThumbnail(_ entry: FileEntry) {
        let path = entry.relativePath
        guard !entry.isDirectory,
              entry.mimeType.hasPrefix("image/") || entry.mimeType.hasPrefix("video/"),
              thumbnail(for: path).image == nil,
              !requestedThumbnails.contains(path),
              let connectionService else { return }
        requestedThumbnails.insert(path)
        let deviceKey = deviceKey
        let cache = cache
        let key = "\(path)|\(entry.modified)"
        Task {
            let cached: CGImage? = await Task.detached(priority: .userInitiated) {
                guard let deviceKey, let data = cache.loadImageData(device: deviceKey, folder: "files-thumbs", key: key)
                else { return nil }
                return ThumbnailBoxes.decode(data)
            }.value
            if let cached {
                thumbnails.set(cached, for: path)
            } else {
                try? await connectionService.sendToActive(.fileThumbnailRequest(path: path))
            }
        }
    }

    // MARK: - Folder stats

    /// Asks the phone for the sizes still missing, in list order, a few at a
    /// time. Rows show at once; sizes fill in as they come, as the Finder's
    /// "Calculate all sizes" on a network volume.
    private func requestFolderStats() {
        guard let connectionService else { return }
        let free = maxStatsInFlight - statsInFlight.count
        guard free > 0 else { return }
        let next = entries.lazy.filter {
            $0.isDirectory && self.statsInFlight[$0.relativePath] == nil
                && !self.failedFolderStats.contains($0.relativePath)
                && (self.folderStats[$0.relativePath] == nil || self.staleFolderStats.contains($0.relativePath))
        }.prefix(free).map(\.relativePath)
        for path in next {
            statsInFlight[path] = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: UInt64(self.requestTimeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                // No answer: the folder keeps "—" (or its last count) and the
                // slot goes to the next one.
                self.statsInFlight[path] = nil
                self.staleFolderStats.remove(path)
                self.failedFolderStats.insert(path)
                self.requestFolderStats()
            }
            Task { try? await connectionService.sendToActive(.folderStatsRequest(path: path)) }
        }
    }

    private func cancelStatsRequests() {
        statsInFlight.values.forEach { $0.cancel() }
        statsInFlight = [:]
    }

    // MARK: - Transfer

    func download(_ entry: FileEntry) {
        guard let connectionService else { return }
        let transferId = UUID().uuidString
        fileTransferService?.expectFiles(1)
        Task { try? await connectionService.sendToActive(.fileDownloadRequest(transferId: transferId, path: entry.relativePath)) }
    }

    func delete(_ entry: FileEntry) {
        guard let connectionService else { return }
        Task { try? await connectionService.sendToActive(.fileDeleteRequest(path: entry.relativePath)) }
    }

    func upload(urls: [URL]) {
        guard let fileTransferService else { return }
        // Together: one question on the phone and one sound here.
        fileTransferService.sendFiles(urls, destinationDir: currentPath)
    }

    // MARK: - ActiveDeviceObserver

    /// The device our requests target changed (switch, drop, or disconnect):
    /// any in-flight listing/stats request belongs to the previous phone —
    /// drop its loading/failure state so the next load is neither blocked
    /// nor mislabeled as failed.
    func activeDeviceChanged() {
        listWatchdogTask?.cancel()
        cancelStatsRequests()
        isLoading = false
        loadFailed = false
        // The listing belongs to the previous phone (paths differ per device)
        // — clear it so it is never shown as the new device's contents.
        entries = []
        thumbnails.clearAll()
        folderStats = [:]
        requestedThumbnails = []
        failedFolderStats = []
        staleFolderStats = []
        listingKey = nil
        revealOnOpen = nil
        tableID += 1
        sessionListings = [:]
        totalCount = 0
        currentPage = 0
        currentPath = ""
        needsPermission = false
        hasLoadedOnce = false
        backStack = []
        forwardStack = []
    }

    // MARK: - MessageHandler

    func handleMessage(_ message: Message) {
        switch message {
        case .filesListResponse(let path, let newEntries, let total, let page, let needsPerm):
            guard path == currentPath else { return }
            listWatchdogTask?.cancel()
            loadFailed = false
            needsPermission = needsPerm
            if page == 0 {
                // A folder changed since it was counted keeps its old size on
                // screen until the phone recounts it.
                let previous = Dictionary(entries.map { ($0.relativePath, $0.modified) },
                                          uniquingKeysWith: { first, _ in first })
                for entry in newEntries where entry.isDirectory {
                    if let modified = previous[entry.relativePath], modified != entry.modified,
                       folderStats[entry.relativePath] != nil {
                        staleFolderStats.insert(entry.relativePath)
                    }
                }
                // Rows replaced or reordered: a fresh table (see tableID).
                if !entries.isEmpty && entries.map(\.id) != newEntries.map(\.id) { tableID += 1 }
                // An unchanged refresh leaves the rows untouched.
                if entries != newEntries { entries = newEntries }
                listingKey = Self.listingKey(currentPath, searchQuery)
            } else {
                entries.append(contentsOf: newEntries)
            }
            totalCount = total
            currentPage = page
            isLoading = false
            hasLoadedOnce = true
            rememberListing()
            for entry in newEntries { requestThumbnail(entry) }
            requestFolderStats()

        case .fileThumbnailResponse(let path, let data):
            let deviceKey = deviceKey
            let cache = cache
            let modified = entries.first(where: { $0.relativePath == path })?.modified
            Task {
                let image: CGImage? = await Task.detached(priority: .userInitiated) {
                    guard let imageData = Data(base64Encoded: data),
                          let image = ThumbnailBoxes.decode(imageData) else { return nil }
                    if let deviceKey, let modified {
                        cache.saveImage(imageData, device: deviceKey, folder: "files-thumbs", key: "\(path)|\(modified)")
                    }
                    return image
                }.value
                if let image { thumbnails.set(image, for: path) }
            }

        case .folderStatsResponse(let path, let dirCount, let fileCount, let totalSize):
            statsInFlight.removeValue(forKey: path)?.cancel()
            // A reply for a folder already left changes nothing on screen.
            guard entries.contains(where: { $0.relativePath == path }) else { requestFolderStats(); return }
            staleFolderStats.remove(path)
            folderStats[path] = FolderStats(dirCount: dirCount, fileCount: fileCount, totalSize: totalSize)
            rememberListing()
            requestFolderStats()

        case .fileDeleteResponse(_, let success, let error):
            if success {
                reload()
            } else {
                deleteError = error ?? "delete_failed"
            }

        default:
            break
        }
    }
}
