import Foundation
import AppKit
import Protocol

@Observable
@MainActor
final class GalleryService: MessageHandler, ActiveDeviceObserver {

    private(set) var photos: [GalleryPhotoMeta] = []
    @ObservationIgnored private let thumbnails = ThumbnailBoxes()

    func thumbnail(for photoId: String) -> Thumbnail { thumbnails.box(for: photoId) }

    private func clearThumbnails() { thumbnails.clearAll() }
    private(set) var previewImages: [String: NSImage] = [:]    // photoId -> cached larger preview
    private(set) var totalCount: Int = 0
    private(set) var currentPage: Int = 0
    private(set) var isLoading: Bool = false
    /// The last listing request received no response within `requestTimeout`.
    /// Views show a retryable failure state instead of spinning forever.
    private(set) var loadFailed: Bool = false
    /// The connected phone has answered with this listing; until then what is
    /// shown came from the cache and may be out of date.
    private(set) var isCurrent = false

    private var requestedThumbnails: Set<String> = []
    /// Previews asked for and not yet arrived, with when: a request in flight
    /// is not sent again (prefetch and the viewer both ask), but one older
    /// than 5 s is (nothing arrived, e.g. the phone app restarted).
    private var requestedPreviews: [String: Date] = [:]
    private let pageSize = 50
    /// The first page asked for only updates the top of the listing.
    @ObservationIgnored private var updatesTop = false
    private weak var connectionService: ConnectionService?
    /// How long a listing request may wait for the phone's response before it
    /// counts as lost (frozen phone app, reply dropped on a live socket).
    /// Internal so tests can shorten it.
    @ObservationIgnored var requestTimeout: TimeInterval = 20
    @ObservationIgnored private var loadWatchdogTask: Task<Void, Never>?

    func configure(connectionService: ConnectionService) {
        self.connectionService = connectionService
    }

    // MARK: - Cache

    private var deviceKey: String? { connectionService?.activeDevice?.publicKey }
    private let cache = DeviceDataCache.shared
    /// Before 2027 the phone sent portrait photos lying on their side; those
    /// were kept under "gallery-thumbs".
    nonisolated private static let thumbnailFolder = "thumbs-gallery"

    private struct CachedListing: Codable {
        let photos: [GalleryPhotoMeta]
        let totalCount: Int
    }

    /// Show the last listing this phone gave us, if any, before asking again.
    private func restoreFromCache() {
        // Emptied by deleting what it held: the file may not have caught up.
        guard photos.isEmpty, !isCurrent, let deviceKey,
              let cached = cache.load(CachedListing.self, device: deviceKey, name: "gallery") else { return }
        photos = cached.photos
        totalCount = cached.totalCount
        currentPage = 0
    }

    // MARK: - Requests

    func loadPhotos(page: Int = 0) {
        guard let connectionService, connectionService.isConnected, !isLoading else { return }
        isLoading = true
        loadFailed = false
        if page == 0 {
            // Keep whatever is on screen (or restore the cached listing) while
            // the fresh page 0 is on its way; the response replaces it.
            restoreFromCache()
            requestedThumbnails = []
        }
        let message = Message.galleryRequest(page: page, pageSize: pageSize)
        Task {
            try? await connectionService.sendToActive(message)
        }
        startLoadWatchdog()
    }

    /// Asks for the newest photos and keeps the pages already loaded, so the
    /// gallery stays where the user left it. A repeat of a request the phone
    /// did not answer still counts as unanswered until it does.
    func refreshNewest() {
        guard !isLoading else { return }
        updatesTop = isCurrent && !photos.isEmpty
        let failed = loadFailed
        loadPhotos()
        loadFailed = failed
    }

    /// The first page with what the listing holds after it; the first page
    /// alone when the two no longer meet, or when together they hold more than
    /// the phone has (a later photo was deleted there).
    static func listing(_ listed: [GalleryPhotoMeta], updatedWith first: [GalleryPhotoMeta],
                        total: Int) -> [GalleryPhotoMeta] {
        guard let last = first.last, let end = listed.firstIndex(where: { $0.id == last.id }) else { return first }
        let fresh = Set(first.map(\.id))
        let merged = first + listed[(end + 1)...].filter { !fresh.contains($0.id) }
        return merged.count > total ? first : merged
    }

    /// Fails the in-flight listing request when no response arrives in time —
    /// the WebSocket itself still looks healthy in that case, so without this
    /// the view would spin forever.
    private func startLoadWatchdog() {
        loadWatchdogTask?.cancel()
        loadWatchdogTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.requestTimeout * 1_000_000_000))
            guard !Task.isCancelled, self.isLoading else { return }
            self.isLoading = false
            self.loadFailed = true
        }
    }

    func clearAndReload() {
        loadWatchdogTask?.cancel()
        photos = []
        clearThumbnails()
        previewImages = [:]
        requestedThumbnails = []
        requestedPreviews = [:]
        isLoading = false
        loadFailed = false
        isCurrent = false
        updatesTop = false
        currentPage = 0
        totalCount = 0
        loadPhotos()
    }

    func loadNextPage() {
        let nextPage = currentPage + 1
        let totalPages = (totalCount + pageSize - 1) / pageSize
        guard nextPage < totalPages else { return }
        loadPhotos(page: nextPage)
    }

    /// Shows the disk-cached thumbnail, or asks the phone for it. The file read
    /// and the JPEG decode run off the main thread: decoding lazily on first
    /// draw stalled the scroll.
    func requestThumbnail(photoId: String) {
        guard thumbnail(for: photoId).image == nil,
              !requestedThumbnails.contains(photoId),
              let connectionService else { return }
        requestedThumbnails.insert(photoId)
        let deviceKey = deviceKey
        let cache = cache
        Task {
            let cached: CGImage? = await Task.detached(priority: .userInitiated) {
                guard let deviceKey,
                      let data = cache.loadImageData(device: deviceKey, folder: Self.thumbnailFolder, key: photoId)
                else { return nil }
                return ThumbnailBoxes.decode(data)
            }.value
            if let cached {
                setThumbnail(cached, for: photoId)
            } else {
                try? await connectionService.sendToActive(.galleryThumbnailRequest(photoId: photoId))
            }
        }
    }

    private func setThumbnail(_ image: CGImage, for photoId: String) {
        thumbnails.set(image, for: photoId)
    }

    func requestPreview(photoId: String, maxSize: Int = 1920) {
        guard previewImages[photoId] == nil, let connectionService,
              requestedPreviews[photoId].map({ Date().timeIntervalSince($0) > 5 }) ?? true else { return }
        requestedPreviews[photoId] = Date()
        let message = Message.galleryPreviewRequest(photoId: photoId, maxSize: maxSize)
        NSLog("[Gallery] requesting preview for \(photoId) maxSize=\(maxSize)")
        Task {
            try? await connectionService.sendToActive(message)
        }
    }

    func downloadPhotos(_ ids: [String]) {
        guard let connectionService, !ids.isEmpty else { return }
        // Together: one sound once the last one is here.
        connectionService.fileTransferService?.expectFiles(ids.count)
        let phone = deviceKey
        Task {
            for id in ids where deviceKey == phone {
                try? await connectionService.sendToActive(.galleryDownloadRequest(photoId: id))
            }
        }
    }

    // MARK: - Opening in Preview

    /// The photo whose original is on its way to Preview.
    private(set) var openingInPreview: String?
    /// The last photo asked for did not arrive, for the view to show.
    var openInPreviewFailed = false
    /// Internal so tests can look at what would open.
    @ObservationIgnored var showInPreview: @MainActor (URL) -> Void = GalleryService.openPreviewApp

    /// Fetches the original, not the smaller picture shown here, and opens it
    /// in the Preview app. Opened again, it is the same file, with whatever
    /// was marked up in Preview.
    func openInPreview(_ photo: GalleryPhotoMeta) {
        guard openingInPreview == nil, let connectionService, let transfers = connectionService.fileTransferService else { return }
        openInPreviewFailed = false
        guard let url = Self.previewFile(for: photo) else {
            openInPreviewFailed = true
            return
        }
        if FileManager.default.fileExists(atPath: url.path) {
            showInPreview(url)
            return
        }
        openingInPreview = photo.id
        transfers.requestPreview(filename: photo.filename, saveTo: url, onProgress: { _ in }) { [weak self] saved in
            // Another phone since: nobody waits for this photo any more.
            guard let self, openingInPreview == photo.id else { return }
            openingInPreview = nil
            if let saved { showInPreview(saved) } else { openInPreviewFailed = true }
        }
        Task {
            do { try await connectionService.sendToActive(.galleryDownloadRequest(photoId: photo.id)) }
            catch {
                transfers.cancelPreview(saveTo: url)
                guard openingInPreview == photo.id else { return }
                openingInPreview = nil
                openInPreviewFailed = true
            }
        }
    }

    /// Under the photo's own name, which is Preview's window title, in a
    /// folder of its own: two photos can share a name.
    static func previewFile(for photo: GalleryPhotoMeta) -> URL? {
        guard let name = SafeFileName.sanitize(photo.filename),
              let folder = SafeFileName.sanitize("gallery-\(photo.id)-\(photo.dateTaken)-\(photo.size)") else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("airbridge-preview-cache", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        return SafeFileName.resolvedURL(in: dir, filename: name)
    }

    private static func openPreviewApp(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - Deleting

    struct DeletionFailure: Equatable {
        let count: Int
        /// Turned down on the phone, rather than gone wrong.
        let declined: Bool
    }

    /// The photos the phone did not delete, for the view to show.
    var deletionFailure: DeletionFailure?

    /// On their way out: asked for, and still in the listing.
    private(set) var deletingPhotos: Set<String> = []

    /// How long the phone may keep silent before the photos it has not
    /// answered for count as not deleted. Long, as it may be asking its user.
    @ObservationIgnored var deletionTimeout: Duration = .seconds(60)
    @ObservationIgnored private var deletionWatchdog: Task<Void, Never>?

    /// Asked for and not answered yet.
    @ObservationIgnored private var unansweredDeletions: Set<String> = []
    /// Deleted on the phone, still listed here (see `settleDeletion`).
    @ObservationIgnored private var deletedPhotos: Set<String> = []
    @ObservationIgnored private var failedDeletions: [String] = []
    @ObservationIgnored private var deletionSweep: Task<Void, Never>?

    /// Asks the phone to delete photos. It may ask its user first; a photo
    /// leaves this listing only once the phone confirms the deletion.
    func deletePhotos(_ ids: [String]) {
        guard let connectionService, !ids.isEmpty else { return }
        deletionFailure = nil
        unansweredDeletions.formUnion(ids)
        deletingPhotos.formUnion(ids)
        watchDeletions()
        Diag.log("Gallery", "delete requested for \(ids.count) photo(s)")
        let phone = deviceKey
        Task {
            // Never on to another phone, where the same number is another photo.
            for id in ids where deviceKey == phone {
                do { try await connectionService.sendToActive(.galleryDeleteRequest(photoId: id)) }
                catch {
                    Diag.log("Gallery", "delete request failed to send: \(error)")
                    if deviceKey == phone { settleDeletion(of: id, failure: "not_sent") }
                }
            }
        }
    }

    /// The phone answers photo by photo. They leave the grid together, at most
    /// a few times a second, rather than shifting it once for each.
    private func settleDeletion(of id: String, failure: String?) {
        unansweredDeletions.remove(id)
        watchDeletions()
        if let failure { failedDeletions.append(failure) } else { deletedPhotos.insert(id) }
        guard unansweredDeletions.isEmpty else {
            if deletionSweep == nil {
                deletionSweep = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { self?.removeDeletedPhotos() }
                }
            }
            return
        }
        removeDeletedPhotos()
        deletingPhotos = []
        if !failedDeletions.isEmpty {
            deletionFailure = DeletionFailure(count: failedDeletions.count,
                                              declined: failedDeletions.allSatisfy { $0 == "declined" })
            failedDeletions = []
        }
        // Little or nothing left on screen to scroll, which is what asks for more.
        if photos.count < pageSize, photos.count < totalCount { loadNextPage() }
    }

    private func watchDeletions() {
        deletionWatchdog?.cancel()
        guard !unansweredDeletions.isEmpty else { return }
        deletionWatchdog = Task { [weak self, deletionTimeout] in
            try? await Task.sleep(for: deletionTimeout)
            guard !Task.isCancelled, let self else { return }
            for id in unansweredDeletions { settleDeletion(of: id, failure: "no_answer") }
        }
    }

    private func removeDeletedPhotos() {
        deletionSweep?.cancel()
        deletionSweep = nil
        guard !deletedPhotos.isEmpty else { return }
        let before = photos.count
        photos.removeAll { deletedPhotos.contains($0.id) }
        for id in deletedPhotos {
            thumbnails.clear(id)
            previewImages[id] = nil
        }
        deletingPhotos.subtract(deletedPhotos)
        deletedPhotos = []
        totalCount = max(0, totalCount - (before - photos.count))
        // The phone's pages moved up by as many: whole pages only, so the next
        // one asked for starts no later than where this listing ends.
        currentPage = min(currentPage, photos.count / pageSize - 1)
        if let deviceKey {
            cache.save(CachedListing(photos: photos, totalCount: totalCount), device: deviceKey, name: "gallery")
        }
    }

    private func forgetDeletions() {
        deletionSweep?.cancel()
        deletionSweep = nil
        deletionWatchdog?.cancel()
        deletingPhotos = []
        unansweredDeletions = []
        deletedPhotos = []
        failedDeletions = []
    }

    // MARK: - ActiveDeviceObserver

    /// The device our requests target changed (switch, drop, or disconnect):
    /// any in-flight listing and all cached data belong to the previous phone
    /// — drop them so the next load is neither blocked nor mislabeled as
    /// failed, and the old phone's photos are never shown as the new one's.
    func activeDeviceChanged() {
        loadWatchdogTask?.cancel()
        isLoading = false
        loadFailed = false
        isCurrent = false
        updatesTop = false
        forgetDeletions()
        openingInPreview = nil
        photos = []
        clearThumbnails()
        previewImages = [:]
        requestedThumbnails = []
        requestedPreviews = [:]
        totalCount = 0
        currentPage = 0
        restoreFromCache()
    }

    // MARK: - MessageHandler

    func handleMessage(_ message: Message) {
        switch message {
        case .galleryResponse(let newPhotos, let total, let page):
            loadWatchdogTask?.cancel()
            loadFailed = false
            removeDeletedPhotos()   // before the phone's own total replaces the count
            if page == 0 {
                let updated = updatesTop ? Self.listing(photos, updatedWith: newPhotos, total: total) : newPhotos
                // Whole pages only: a part of one is asked for again.
                currentPage = max(0, updated.count / pageSize - 1)
                if photos != updated { photos = updated }
                isCurrent = true
                updatesTop = false
            } else {
                // New photos on the phone shift the pages, so one can start
                // with photos already listed.
                let listed = Set(photos.map(\.id))
                photos.append(contentsOf: newPhotos.filter { !listed.contains($0.id) })
                currentPage = page
            }
            totalCount = total
            isLoading = false
            if let deviceKey {
                cache.save(CachedListing(photos: photos, totalCount: total), device: deviceKey, name: "gallery")
            }

            for photo in newPhotos {
                requestThumbnail(photoId: photo.id)
            }

        case .galleryDeleteResponse(let photoId, let success, let error):
            settleDeletion(of: photoId, failure: success ? nil : error ?? "delete_failed")

        case .galleryThumbnailResponse(let photoId, let data):
            let deviceKey = deviceKey
            let cache = cache
            Task {
                let image: CGImage? = await Task.detached(priority: .userInitiated) {
                    guard let imageData = Data(base64Encoded: data),
                          let image = ThumbnailBoxes.decode(imageData) else { return nil }
                    if let deviceKey {
                        cache.saveImage(imageData, device: deviceKey, folder: Self.thumbnailFolder, key: photoId)
                    }
                    return image
                }.value
                if let image { setThumbnail(image, for: photoId) }
            }

        case .galleryPreviewResponse(let photoId, let data):
            // Decoded off the main actor and up front (like thumbnails): a
            // lazily decoded 1920 px JPEG stalled the first draw of the viewer.
            Task {
                let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let bytes = Data(base64Encoded: data) else { return nil }
                    return ThumbnailBoxes.decode(bytes, maxPixelSize: 1920)
                }.value
                requestedPreviews.removeValue(forKey: photoId)
                guard let decoded else {
                    NSLog("[Gallery] failed to decode preview image data")
                    return
                }
                previewImages[photoId] = NSImage(cgImage: decoded, size: .zero)
            }

        default:
            break
        }
    }
}
