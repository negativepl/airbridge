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
    /// The last deletion did not go through, in part or at all; the view shows
    /// an alert and clears it.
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
    /// The listing asked for last. A reply to an earlier one (another search,
    /// another order) can come after it and must not take its place.
    struct ListRequest {
        let id: String
        let page: Int
        let pageSize: Int
        /// The rows after those on screen, rather than the listing anew.
        let isMore: Bool
    }
    /// Readable so tests can answer it.
    @ObservationIgnored private(set) var listRequest: ListRequest?

    /// Where each phone was left when it went away, for when it is back.
    private struct Place {
        let path: String
        let backStack: [String]
        let forwardStack: [String]
        let listings: [String: SessionListing]
    }
    @ObservationIgnored private var places: [String: Place] = [:]
    /// The phone whose files are shown.
    @ObservationIgnored private var shownDevice: String?
    private weak var connectionService: ConnectionService?
    private weak var fileTransferService: FileTransferService?

    func configure(connectionService: ConnectionService, fileTransferService: FileTransferService) {
        self.connectionService = connectionService
        self.fileTransferService = fileTransferService
        // Earlier pictures of portrait photos lie on their side.
        cache.removeFiles(named: "files-thumbs")
        cache.removeFiles(named: "gallery-thumbs")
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
    nonisolated private static let thumbnailFolder = "thumbs-files"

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
        leaveSearch()
        forwardStack.append(currentPath)
        open(path: path, recordHistory: false)
    }

    func goForward() {
        guard let path = forwardStack.popLast() else { return }
        leaveSearch()
        backStack.append(currentPath)
        open(path: path, recordHistory: false)
    }

    /// Goes to a folder itself, from wherever a search was started.
    func go(to path: String) {
        leaveSearch()
        open(path: path)
    }

    private func leaveSearch() {
        searchTask?.cancel()
        searchQuery = ""
    }

    /// Lists `path`, or searches from it while there is a query.
    func open(path: String, recordHistory: Bool = true) {
        load(path: path, recordHistory: recordHistory, more: false)
    }

    private func load(path: String, recordHistory: Bool, more: Bool) {
        guard let connectionService, connectionService.isConnected else { return }
        isLoading = true
        loadFailed = false
        shownDevice = deviceKey
        if !more {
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
        // Anew, it is as much as is on screen: with the first page alone a long
        // folder would lose the rest and jump to its start.
        let pages = max(1, (entries.count + pageSize - 1) / pageSize)
        let request = ListRequest(
            id: UUID().uuidString,
            // Whole pages only: a part of one is asked for again.
            page: more ? entries.count / pageSize : 0,
            pageSize: more ? pageSize : pages * pageSize,
            isMore: more
        )
        listRequest = request
        let message = Message.filesListRequest(
            path: path, page: request.page, pageSize: request.pageSize,
            sortBy: sortBy.rawValue,
            sortDir: sortAscending ? "asc" : "desc",
            foldersFirst: foldersFirst,
            query: searchQuery,
            requestId: request.id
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
        go(to: segments.joined(separator: "/"))
    }

    /// Wejście do folderu lub podgląd pliku w aplikacji (QuickLook).
    func activate(_ entry: FileEntry) {
        if entry.isDirectory {
            go(to: entry.relativePath)
        } else {
            preview(entry)
        }
    }

    // MARK: - Preview

    /// Under the file's own name, which Quick Look shows as the title, in a
    /// folder of its own: two files can share a name, and a changed file is
    /// another one. The path itself can be too long for a name.
    static func previewFile(for entry: FileEntry) -> URL? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("airbridge-preview-cache", isDirectory: true)
            .appendingPathComponent("files-" + DeviceDataCache.hash("\(entry.modified)|\(entry.relativePath)"), isDirectory: true)
        return SafeFileName.resolvedURL(in: dir, filename: entry.name)
    }

    /// Where the file being looked at is, or will be.
    @ObservationIgnored private var previewFile: URL?

    /// Otwiera podgląd: z cache jeśli plik już pobrany, inaczej pobiera raz do cache.
    func preview(_ entry: FileEntry) {
        guard !entry.isDirectory else { return }
        if let previewFile { fileTransferService?.abandonPreview(saveTo: previewFile) }
        previewName = entry.name
        previewURL = nil
        previewFailed = false
        previewProgress = 0
        isPreviewPresented = true
        previewFile = Self.previewFile(for: entry)
        guard let previewFile, let fileTransferService, let connectionService else {
            previewFailed = true
            return
        }
        if FileManager.default.fileExists(atPath: previewFile.path) {
            previewURL = previewFile
            return
        }
        let onProgress: (Double) -> Void = { [weak self] in self?.previewProgress = $0 }
        let completion: (URL?) -> Void = { [weak self] saved in
            if let saved { self?.previewURL = saved } else { self?.previewFailed = true }
        }
        if fileTransferService.resumePreview(saveTo: previewFile, onProgress: onProgress, completion: completion) { return }
        let transferId = UUID().uuidString
        fileTransferService.requestPreview(filename: entry.name, transferId: transferId, saveTo: previewFile,
                                           onProgress: onProgress, completion: completion)
        Task {
            do { try await connectionService.sendToActive(.fileDownloadRequest(transferId: transferId, path: entry.relativePath)) }
            catch {
                fileTransferService.cancelPreview(saveTo: previewFile)
                if self.previewFile == previewFile { previewFailed = true }
            }
        }
    }

    /// Zapisuje aktualnie podglądany plik do Downloads (reużywa pobranych bajtów z cache).
    func saveCurrentPreviewToDownloads() {
        guard let url = previewURL else { return }
        fileTransferService?.saveToDownloads(fileAt: url, filename: previewName)
    }

    /// Zamyka podgląd. Plik w drodze dociera do cache, nie do odebranych.
    func dismissPreview() {
        isPreviewPresented = false
        previewURL = nil
        if let previewFile { fileTransferService?.abandonPreview(saveTo: previewFile) }
        previewFile = nil
        previewName = ""
        previewFailed = false
    }

    func loadNextPage() {
        guard entries.count < totalCount, !isLoading else { return }
        load(path: currentPath, recordHistory: false, more: true)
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
                guard let deviceKey, let data = cache.loadImageData(device: deviceKey, folder: Self.thumbnailFolder, key: key)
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

    func upload(urls: [URL]) {
        guard let fileTransferService else { return }
        // Together: one question on the phone and one sound here. A folder
        // goes as a ZIP, as from the Finder.
        fileTransferService.sendPacked(urls, destinationDir: currentPath)
    }

    // MARK: - Deleting

    /// How long the phone may keep silent before the folder is listed anew to
    /// see what is left. Internal so tests can shorten it.
    @ObservationIgnored var deletionTimeout: Duration = .seconds(60)
    @ObservationIgnored private var deletionWatchdog: Task<Void, Never>?
    /// Asked for and not answered yet.
    @ObservationIgnored private var unansweredDeletions: Set<String> = []
    /// Deleted on the phone, still listed here (see `settleDeletion`).
    @ObservationIgnored private var deletedPaths: Set<String> = []
    @ObservationIgnored private var failedDeletion: String?
    @ObservationIgnored private var deletionSweep: Task<Void, Never>?

    func delete(_ entries: [FileEntry]) {
        guard let connectionService, !entries.isEmpty else { return }
        let paths = entries.map(\.relativePath)
        unansweredDeletions.formUnion(paths)
        watchDeletions()
        let phone = deviceKey
        Task {
            // Never on to another phone, where the same path is another file.
            for path in paths where deviceKey == phone {
                do { try await connectionService.sendToActive(.fileDeleteRequest(path: path)) }
                catch { if deviceKey == phone { settleDeletion(of: path, failure: "not_sent") } }
            }
        }
    }

    /// The phone answers file by file. They leave the list together, at most a
    /// few times a second, and the folder is not listed anew for each.
    private func settleDeletion(of path: String, failure: String?) {
        unansweredDeletions.remove(path)
        watchDeletions()
        if let failure { failedDeletion = failure } else { deletedPaths.insert(path) }
        guard unansweredDeletions.isEmpty else {
            if deletionSweep == nil {
                deletionSweep = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { self?.removeDeleted() }
                }
            }
            return
        }
        removeDeleted()
        if let failedDeletion {
            deleteError = failedDeletion
            self.failedDeletion = nil
            // A folder can be gone in part, a file before it was asked for.
            reload()
        } else if entries.count < pageSize {
            // Little or nothing left on screen to scroll, which is what asks for more.
            loadNextPage()
        }
    }

    private func watchDeletions() {
        deletionWatchdog?.cancel()
        guard !unansweredDeletions.isEmpty else { return }
        deletionWatchdog = Task { [weak self, deletionTimeout] in
            try? await Task.sleep(for: deletionTimeout)
            guard !Task.isCancelled, let self else { return }
            unansweredDeletions = []
            removeDeleted()
            reload()
        }
    }

    private func removeDeleted() {
        deletionSweep?.cancel()
        deletionSweep = nil
        guard !deletedPaths.isEmpty else { return }
        let gone = deletedPaths
        deletedPaths = []
        // A search also lists what was inside a deleted folder.
        func isGone(_ path: String) -> Bool {
            gone.contains(path) || (isSearching && gone.contains { path.hasPrefix($0 + "/") })
        }
        let left = entries.filter { !isGone($0.relativePath) }
        guard left.count < entries.count else { return }
        totalCount = max(0, totalCount - (entries.count - left.count))
        entries = left
        rememberListing()
        // The rows being added come from further up now: asked for again, or
        // some would be skipped.
        if listRequest?.isMore == true { load(path: currentPath, recordHistory: false, more: true) }
    }

    private func forgetDeletions() {
        deletionSweep?.cancel()
        deletionSweep = nil
        deletionWatchdog?.cancel()
        unansweredDeletions = []
        deletedPaths = []
        failedDeletion = nil
    }

    // MARK: - ActiveDeviceObserver

    /// The device our requests target changed (switch, drop, or disconnect):
    /// any in-flight listing/stats request belongs to the previous phone —
    /// drop its loading/failure state so the next load is neither blocked
    /// nor mislabeled as failed.
    func activeDeviceChanged() {
        // A phone can drop off for a moment: back, it is shown
        // where it was left.
        if let shownDevice, hasLoadedOnce {
            places[shownDevice] = Place(path: currentPath, backStack: backStack, forwardStack: forwardStack,
                                        listings: sessionListings)
        }
        shownDevice = nil
        let place = deviceKey.flatMap { places[$0] }
        listWatchdogTask?.cancel()
        listRequest = nil
        forgetDeletions()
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
        sessionListings = place?.listings ?? [:]
        totalCount = 0
        currentPath = place?.path ?? ""
        needsPermission = false
        hasLoadedOnce = false
        backStack = place?.backStack ?? []
        forwardStack = place?.forwardStack ?? []
    }

    // MARK: - MessageHandler

    func handleMessage(_ message: Message) {
        switch message {
        case .filesListResponse(let path, let newEntries, let total, let page, let needsPerm, let requestId):
            guard path == currentPath else { return }
            // What is deleted is not in the phone's count any more.
            removeDeleted()
            // A phone from before the ids leaves only the path to go by.
            if let requestId, requestId != listRequest?.id { return }
            let isMore = listRequest?.isMore ?? (page > 0)
            listRequest = nil
            listWatchdogTask?.cancel()
            loadFailed = false
            needsPermission = needsPerm
            if !isMore {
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
                // Deleted and new files shift the pages, so one can start with
                // rows already listed.
                let listed = Set(entries.map(\.id))
                entries.append(contentsOf: newEntries.filter { !listed.contains($0.id) })
            }
            totalCount = total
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
                        cache.saveImage(imageData, device: deviceKey, folder: Self.thumbnailFolder, key: "\(path)|\(modified)")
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

        case .fileDeleteResponse(let path, let success, let error):
            settleDeletion(of: path, failure: success ? nil : error ?? "delete_failed")

        default:
            break
        }
    }
}
