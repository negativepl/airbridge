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

    private struct CachedListing: Codable {
        let photos: [GalleryPhotoMeta]
        let totalCount: Int
    }

    /// Show the last listing this phone gave us, if any, before asking again.
    private func restoreFromCache() {
        guard photos.isEmpty, let deviceKey,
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
                      let data = cache.loadImageData(device: deviceKey, folder: "gallery-thumbs", key: photoId)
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

    func downloadPhoto(photoId: String) {
        guard let connectionService else { return }
        let message = Message.galleryDownloadRequest(photoId: photoId)
        connectionService.fileTransferService?.expectFiles(1)
        Task {
            try? await connectionService.sendToActive(message)
        }
    }

    /// Ask the phone to delete a photo. The phone shows its own consent sheet;
    /// the photo leaves this listing only when it confirms the deletion.
    func deletePhoto(photoId: String) {
        guard let connectionService else { return }
        deleteError = nil
        Diag.log("Gallery", "delete requested for photo \(photoId)")
        Task {
            do { try await connectionService.sendToActive(Message.galleryDeleteRequest(photoId: photoId)) }
            catch { Diag.log("Gallery", "delete request failed to send: \(error)") }
        }
    }

    /// Last deletion failure ("declined", "not_found", …), for the view to show.
    var deleteError: String?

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
            if success {
                photos.removeAll { $0.id == photoId }
                thumbnails.clear(photoId)
                previewImages[photoId] = nil
                totalCount = max(0, totalCount - 1)
                if let deviceKey {
                    cache.save(CachedListing(photos: photos, totalCount: totalCount), device: deviceKey, name: "gallery")
                }
            } else {
                deleteError = error ?? "delete_failed"
            }

        case .galleryThumbnailResponse(let photoId, let data):
            let deviceKey = deviceKey
            let cache = cache
            Task {
                let image: CGImage? = await Task.detached(priority: .userInitiated) {
                    guard let imageData = Data(base64Encoded: data),
                          let image = ThumbnailBoxes.decode(imageData) else { return nil }
                    if let deviceKey {
                        cache.saveImage(imageData, device: deviceKey, folder: "gallery-thumbs", key: photoId)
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
