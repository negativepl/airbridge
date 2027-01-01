#if DEBUG
import Foundation
import Protocol
import AirbridgeSecurity

/// The invented phone behind demo mode. It stands in for the WebSocket: every
/// request the services send to the active device comes here, and the answer
/// goes back through the same routing a real phone's reply takes, so every
/// screen runs its normal code on invented data.
@MainActor
final class DemoPhone {
    static let shared = DemoPhone()

    static let connectionId = "demo-phone:8765"
    static let deviceName = "Pixel 11 Pro"
    /// An invented key (32 fixed bytes); only identifies the demo device.
    static let publicKey = Data((0..<32).map { UInt8(($0 * 37 + 11) & 0xFF) }).base64EncodedString()

    private weak var connection: ConnectionService?
    private let now = Date()

    private init() {}

    // MARK: - Start

    /// Seeds the paired-device list (in memory), connects the phone and fills
    /// the clipboard history.
    func start(connection: ConnectionService, pairing: PairingService) {
        self.connection = connection
        connection.keyManager.addPairedDevice(PairedDevice(
            deviceName: Self.deviceName, publicKeyBase64: Self.publicKey,
            pairedAt: Calendar.current.date(byAdding: .day, value: -64, to: now) ?? now))
        pairing.refreshPairedDevices()
        connection.demoConnect(connectionId: Self.connectionId, publicKey: Self.publicKey, name: Self.deviceName)
        deliver(.deviceInfoResponse(info: deviceInfo))
        // The headphones next to the watch, as if turned on in Settings.
        for device in PhoneAccessories.shared.all(of: deviceInfo) where device.kind == .headphones {
            PhoneAccessories.shared.setShown(device, true)
        }
        Task.detached(priority: .userInitiated) {
            let wallpaper = DemoImages.jpeg(width: 540, height: 1200, seed: 11, scene: .mountains, palette: 1)?.base64EncodedString() ?? ""
            await MainActor.run { DemoPhone.shared.deliver(.wallpaperResponse(imageBase64: wallpaper)) }
        }
        seedClipboardHistory()
    }

    var deviceInfo: DeviceInfo {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return DeviceInfo(
            name: Self.deviceName, model: "Pixel 11 Pro", manufacturer: "Google",
            androidVersion: "17", sdkInt: 37,
            totalStorageBytes: 256_000_000_000, freeStorageBytes: 141_300_000_000,
            totalRamBytes: 16_000_000_000, freeRamBytes: 7_400_000_000,
            batteryPercent: 82, batteryCharging: false, chargeTimeRemainingMs: -1,
            appVersion: appVersion, captureReady: true,
            wearableName: "Pixel Watch 4", wearableBattery: 64, batchOffers: true,
            accessories: [
                PhoneAccessory(id: "demo-watch", name: "Pixel Watch 4", type: "watch", battery: 64),
                PhoneAccessory(id: "demo-buds", name: "Pixel Buds Pro 2", type: "headphones", battery: 90),
                PhoneAccessory(id: "demo-pad", name: "Wireless Controller", type: "gamepad", battery: 15),
            ])
    }

    private func seedClipboardHistory() {
        let items: [(String, ClipboardHistory.Origin, Double)] = [
            ("https://en.wikipedia.org/wiki/Lisbon", .mac, 26 * 3600),
            ("Table for four at 8 PM, Casa Lume, Rua das Flores 21", .phone, 5 * 3600),
            ("Gate B14, boarding 10:35", .phone, 3 * 3600),
            ("https://example.com/travel/lisbon", .mac, 40 * 60),
            ("Meet at the entrance at 7:30", .phone, 6 * 60),
        ]
        for (text, origin, ago) in items {
            ClipboardHistory.shared.record(.text(text), origin: origin, at: now.addingTimeInterval(-ago))
        }
    }

    // MARK: - Requests

    private var deletedPhotos: Set<String> = []
    private var deletionsDone = ContinuousClock.now

    func respond(to message: Message) {
        switch message {
        case .deviceInfoRequest:
            deliver(.deviceInfoResponse(info: deviceInfo))

        case let .clipboardRequest(requestId):
            deliverSoon(.clipboardResponse(requestId: requestId, status: "ok", text: "https://developer.apple.com/design", sensitive: false))

        case let .galleryRequest(page, pageSize):
            let all = DemoData.photos(now: now).filter { !deletedPhotos.contains($0.id) }
            let slice = Array(all.dropFirst(page * pageSize).prefix(pageSize))
            deliverSoon(.galleryResponse(photos: slice, totalCount: all.count, page: page))

        case let .galleryThumbnailRequest(photoId):
            guard let photo = DemoData.photos(now: now).first(where: { $0.id == photoId }) else { return }
            render(photo: photo, longSide: 400) { .galleryThumbnailResponse(photoId: photoId, data: $0) }

        case let .galleryDeleteRequest(photoId):
            deletedPhotos.insert(photoId)
            // Over a second for the first and then quickly, as a Pixel does it.
            deletionsDone = max(deletionsDone + .milliseconds(80), .now + .milliseconds(1300))
            let due = deletionsDone
            Task { @MainActor in
                try? await Task.sleep(until: due)
                deliver(.galleryDeleteResponse(photoId: photoId, success: true, error: nil))
            }

        case let .galleryPreviewRequest(photoId, maxSize):
            guard let photo = DemoData.photos(now: now).first(where: { $0.id == photoId }) else { return }
            render(photo: photo, longSide: min(maxSize, 1800)) { .galleryPreviewResponse(photoId: photoId, data: $0) }

        case let .smsConversationsRequest(page, pageSize, query, requestId):
            let all = DemoData.conversations(now: now, matching: query)
            let slice = Array(all.dropFirst(page * pageSize).prefix(pageSize))
            deliverSoon(.smsConversationsResponse(conversations: slice, totalCount: all.count, page: page,
                                                  requestId: requestId))

        case let .smsSendRequest(_, _, requestId):
            deliverSoon(.smsSendResponse(success: false, error: "no_service", requestId: requestId))

        case let .smsMessagesRequest(threadId, page, pageSize):
            let all = DemoData.messages(threadId: threadId, now: now)
            let slice = Array(all.dropFirst(page * pageSize).prefix(pageSize))
            deliverSoon(.smsMessagesResponse(threadId: threadId, messages: slice, totalCount: all.count, page: page))

        case let .filesListRequest(path, page, pageSize, sortBy, sortDir, foldersFirst, query, requestId):
            let all = DemoData.files(in: path, query: query, now: now)
            let sorted = DemoData.sort(all, by: sortBy, ascending: sortDir != "desc", foldersFirst: foldersFirst)
            let slice = Array(sorted.dropFirst(page * pageSize).prefix(pageSize))
            deliverSoon(.filesListResponse(path: path, entries: slice, totalCount: sorted.count, page: page, needsPermission: false, requestId: requestId))

        case let .folderStatsRequest(path):
            let stats = DemoData.folderStats(path)
            deliverSoon(.folderStatsResponse(path: path, dirCount: stats.dirCount, fileCount: stats.fileCount, totalSize: stats.totalSize))

        case let .fileThumbnailRequest(path):
            guard DemoData.isImage(path) else { return }
            let seed = path.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) }
            Task.detached(priority: .userInitiated) {
                let data = DemoImages.jpeg(width: 320, height: 240, seed: seed)?.base64EncodedString() ?? ""
                await MainActor.run { DemoPhone.shared.deliver(.fileThumbnailResponse(path: path, data: data)) }
            }

        default:
            // Everything else that would change the phone (send, ring,
            // transfers) is ignored. Deleted photos are back at the next start.
            break
        }
    }

    private func render(photo: GalleryPhotoMeta, longSide: Int, reply: @escaping @Sendable (String) -> Message) {
        let scale = Double(longSide) / Double(max(photo.width, photo.height))
        let w = max(1, Int(Double(photo.width) * scale)), h = max(1, Int(Double(photo.height) * scale))
        let seed = DemoData.seed(of: photo), scene = DemoData.scene(of: photo)
        Task.detached(priority: .userInitiated) {
            let data = DemoImages.jpeg(width: w, height: h, seed: seed, scene: scene)?.base64EncodedString() ?? ""
            await MainActor.run { DemoPhone.shared.deliver(reply(data)) }
        }
    }

    /// A reply a moment later, as from a phone on the same Wi-Fi.
    private func deliverSoon(_ message: Message) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            deliver(message)
        }
    }

    private func deliver(_ message: Message) {
        connection?.demoDeliver(message, from: Self.connectionId)
    }
}

// MARK: - Data

/// The invented contents of the demo phone, in English.
enum DemoData {

    // MARK: Photos

    private static func index(of photo: GalleryPhotoMeta) -> Int {
        photo.id.split(separator: "-").last.flatMap { Int($0) } ?? 0
    }

    static func seed(of photo: GalleryPhotoMeta) -> UInt64 {
        UInt64(index(of: photo)) &* 7919 &+ 13
    }

    /// Mostly landscapes, now and then city lights or a colour study.
    static func scene(of photo: GalleryPhotoMeta) -> DemoImages.Scene {
        let cycle: [DemoImages.Scene] = [.mountains, .sea, .dunes, .lake, .bloom, .sea, .mountains, .lights, .lake, .dunes, .mountains]
        return cycle[index(of: photo) % cycle.count]
    }

    static func photos(now: Date) -> [GalleryPhotoMeta] {
        let shapes: [(Int, Int)] = [(4080, 3072), (3072, 4080), (4080, 3072), (4080, 2296), (3072, 4080), (3072, 3072), (4080, 3072)]
        var rng = DemoRNG(seed: 2026)
        var date = now.addingTimeInterval(-2.4 * 3600)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return (0..<42).map { i in
            let (w, h) = shapes[i % shapes.count]
            // Bursts of a few photos, then a gap of hours or days.
            date = date.addingTimeInterval(i % 4 == 3 ? -Double(18 + Int(rng.next() % 60)) * 3600 : -Double(40 + Int(rng.next() % 900)))
            let stamp = formatter.string(from: date)
            return GalleryPhotoMeta(
                id: "demo-photo-\(i)", filename: "PXL_\(stamp)\(100 + i).jpg",
                dateTaken: Int64(date.timeIntervalSince1970 * 1000),
                width: w, height: h, size: Int64(2_100_000 + Int(rng.next() % 4_200_000)),
                mimeType: "image/jpeg")
        }
    }

    // MARK: Messages

    private struct Contact {
        let thread: String
        let name: String
        let number: String
        let unread: Int
        /// (seconds ago, sent by me, text), newest last.
        let lines: [(Double, Bool, String)]
    }

    private static let contacts: [Contact] = [
        Contact(thread: "t1", name: "Anna Becker", number: "+1 415 555 0142", unread: 1, lines: [
            (27 * 3600, false, "Did you get home okay?"),
            (26.9 * 3600, true, "Yes, just walked in. Thanks again for dinner!"),
            (26.8 * 3600, false, "Anytime. We should do it more often."),
            (3 * 3600, false, "Are we still on for Friday?"),
            (2.95 * 3600, true, "Absolutely. I booked a table for four at 8."),
            (2.9 * 3600, false, "Perfect. Leo and Sofia are in too."),
            (2.85 * 3600, true, "Great, I'll send everyone the address."),
            (40 * 60, false, "Could you pick up the cake on the way? The bakery closes at 6."),
            (38 * 60, true, "Sure, I'll leave work a bit earlier."),
            (12 * 60, false, "You're the best. See you at the north entrance at 7:30!"),
        ]),
        Contact(thread: "t2", name: "Leo Martin", number: "+1 415 555 0187", unread: 0, lines: [
            (6 * 3600, false, "The photos from the hike came out great"),
            (5.9 * 3600, true, "Send them over! The one at the lake especially"),
            (5.5 * 3600, false, "Sending them over tonight."),
        ]),
        Contact(thread: "t3", name: "Sofia Rossi", number: "+1 628 555 0119", unread: 0, lines: [
            (30 * 3600, true, "Happy birthday! Have a wonderful day"),
            (29 * 3600, false, "Thank you so much! Saving you a slice of cake."),
        ]),
        Contact(thread: "t4", name: "Daniel Kim", number: "+1 510 555 0164", unread: 0, lines: [
            (2.2 * 86400, false, "The slides look great."),
            (2.1 * 86400, true, "Thanks! I'll send the final version tonight."),
        ]),
        Contact(thread: "t5", name: "+1 415 555 0123", number: "+1 415 555 0123", unread: 0, lines: [
            (3 * 86400, false, "Your package is out for delivery and will arrive today between 2 and 4 PM."),
        ]),
        Contact(thread: "t6", name: "Emma Novak", number: "+1 347 555 0178", unread: 0, lines: [
            (4 * 86400, true, "You have to read The Long Way Home, I think you'd love it."),
            (4 * 86400 - 1800, false, "Thanks for the book recommendation!"),
        ]),
        Contact(thread: "t7", name: "Mia Torres", number: "+1 917 555 0131", unread: 0, lines: [
            (6 * 86400, false, "Are you joining the climbing session on Sunday?"),
            (6 * 86400 - 600, true, "Count me in!"),
        ]),
        Contact(thread: "t8", name: "Lucas Weber", number: "+1 206 555 0156", unread: 0, lines: [
            (9 * 86400, false, "Keys are under the plant pot. Enjoy the apartment!"),
        ]),
    ]

    static func conversations(now: Date, matching query: String? = nil) -> [SmsConversationMeta] {
        contacts.compactMap { c in
            var last = c.lines.last!
            if let query {
                let match = c.lines.last { SearchHighlight.matches($0.2, query) }
                guard match != nil || SearchHighlight.matches(c.name, query) else { return nil }
                last = match ?? last
            }
            return SmsConversationMeta(
                threadId: c.thread, address: c.number, displayName: c.name, snippet: last.2,
                date: Int64(now.addingTimeInterval(-last.0).timeIntervalSince1970 * 1000),
                messageCount: c.lines.count, unreadCount: c.unread)
        }
    }

    /// Newest first, as the phone pages them.
    static func messages(threadId: String, now: Date) -> [SmsMessageMeta] {
        guard let c = contacts.first(where: { $0.thread == threadId }) else { return [] }
        return c.lines.enumerated().reversed().map { i, line in
            SmsMessageMeta(id: "\(threadId)-\(i)", address: c.number, body: line.2,
                           date: Int64(now.addingTimeInterval(-line.0).timeIntervalSince1970 * 1000),
                           type: line.1 ? 2 : 1, read: true)
        }
    }

    // MARK: Files

    private static let MB: Int64 = 1_000_000

    /// (name, size or nil for a folder, days ago, MIME type)
    private static let tree: [String: [(String, Int64?, Double, String)]] = [
        "": [
            ("Alarms", nil, 118.62, ""), ("DCIM", nil, 0.1, ""), ("Documents", nil, 1.87, ""),
            ("Download", nil, 0.6, ""), ("Movies", nil, 9.41, ""), ("Music", nil, 13.73, ""),
            ("Pictures", nil, 1.29, ""), ("Recordings", nil, 20.55, ""),
        ],
        "DCIM": [("Camera", nil, 0.1, ""), ("Screenshots", nil, 1.2, "")],
        "Documents": [
            ("Recipes", nil, 30.38, ""),
            ("Apartment Lease 2026.pdf", 1_840_000, 47.66, "application/pdf"),
            ("Budget 2026.xlsx", 86_000, 2.81, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
            ("Meeting Notes.docx", 42_000, 1.87, "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
            ("Project Brief.pdf", 2_310_000, 5.58, "application/pdf"),
            ("Reading List.txt", 3_200, 11.71, "text/plain"),
            ("Travel Itinerary - Lisbon.pdf", 640_000, 8.62, "application/pdf"),
        ],
        "Download": [
            ("boarding-pass-LIS.pdf", 212_000, 0.6, "application/pdf"),
            ("dunes-wallpaper.jpg", 3_400_000, 3.77, "image/jpeg"),
            ("invoice-1042.pdf", 98_000, 6.45, "application/pdf"),
            ("podcast-episode-12.mp3", 48_200_000, 10.69, "audio/mpeg"),
            ("sunset-at-the-pier.jpg", 2_900_000, 14.52, "image/jpeg"),
            ("trail-map.png", 1_200_000, 17.81, "image/png"),
        ],
        "Music": [
            ("Evening Drive.mp3", 8_400_000, 13.73, "audio/mpeg"),
            ("Morning Run Mix.mp3", 9_100_000, 29.6, "audio/mpeg"),
            ("Quiet Hours.flac", 31_000_000, 59.4, "audio/flac"),
        ],
        "Pictures": [
            ("Wallpapers", nil, 3.77, ""),
            ("lake-panorama.jpg", 5_600_000, 5.9, "image/jpeg"),
            ("weekend-market.jpg", 3_100_000, 1.29, "image/jpeg"),
        ],
    ]

    private static let stats: [String: FolderStats] = [
        "Alarms": FolderStats(dirCount: 0, fileCount: 2, totalSize: 1_400_000),
        "DCIM": FolderStats(dirCount: 2, fileCount: 1_284, totalSize: 6_820_000_000),
        "Documents": FolderStats(dirCount: 1, fileCount: 18, totalSize: 24_600_000),
        "Download": FolderStats(dirCount: 0, fileCount: 6, totalSize: 56_010_000),
        "Movies": FolderStats(dirCount: 0, fileCount: 14, totalSize: 3_960_000_000),
        "Music": FolderStats(dirCount: 0, fileCount: 3, totalSize: 48_500_000),
        "Pictures": FolderStats(dirCount: 1, fileCount: 37, totalSize: 182_000_000),
        "Recordings": FolderStats(dirCount: 0, fileCount: 9, totalSize: 74_000_000),
        "DCIM/Camera": FolderStats(dirCount: 0, fileCount: 1_172, totalSize: 6_640_000_000),
        "DCIM/Screenshots": FolderStats(dirCount: 0, fileCount: 112, totalSize: 180_000_000),
        "Documents/Recipes": FolderStats(dirCount: 0, fileCount: 11, totalSize: 15_400_000),
        "Pictures/Wallpapers": FolderStats(dirCount: 0, fileCount: 34, totalSize: 170_000_000),
    ]

    static func folderStats(_ path: String) -> FolderStats {
        stats[path] ?? FolderStats(dirCount: 0, fileCount: 0, totalSize: 0)
    }

    static func files(in path: String, query: String, now: Date) -> [FileEntry] {
        if !query.isEmpty {
            return tree.keys.sorted().flatMap { files(in: $0, query: "", now: now) }
                .filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        if path == "DCIM/Camera" {
            return photos(now: now).map {
                FileEntry(name: $0.filename, relativePath: "DCIM/Camera/\($0.filename)", isDirectory: false,
                          size: $0.size, modified: $0.dateTaken, mimeType: $0.mimeType)
            }
        }
        return (tree[path] ?? []).map { name, size, days, mime in
            let rel = path.isEmpty ? name : "\(path)/\(name)"
            return FileEntry(
                name: name, relativePath: rel, isDirectory: size == nil,
                size: size ?? folderStats(rel).totalSize,
                modified: Int64(now.addingTimeInterval(-days * 86400).timeIntervalSince1970 * 1000),
                mimeType: mime)
        }
    }

    static func sort(_ entries: [FileEntry], by key: String, ascending: Bool, foldersFirst: Bool) -> [FileEntry] {
        entries.sorted { a, b in
            if foldersFirst, a.isDirectory != b.isDirectory { return a.isDirectory }
            let ordered: Bool
            switch key {
            case "size": ordered = a.size == b.size ? a.name < b.name : a.size < b.size
            case "modified": ordered = a.modified == b.modified ? a.name < b.name : a.modified < b.modified
            case "type": ordered = a.mimeType == b.mimeType ? a.name < b.name : a.mimeType < b.mimeType
            default: ordered = a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return ascending ? ordered : !ordered
        }
    }

    static func isImage(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "heic", "webp"].contains(ext)
    }
}
#endif
