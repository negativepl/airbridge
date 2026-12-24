import Foundation
import AppKit
import CryptoKit

/// On-disk cache of what the phone last told us — gallery listing and thumbs,
/// file listings, folder stats and thumbs (never SMS) —
/// keyed by the phone's public key, so each paired device keeps its own.
///
/// The services show the cached data the moment a tab opens (or the app
/// launches, or the connection comes back after a network change) and refresh
/// it from the phone in the background; the user never waits for a listing
/// they have already seen. JSON for listings, JPEG/PNG bytes for images,
/// written on a background queue.
final class DeviceDataCache: Sendable {
    static let shared = DeviceDataCache()

    private let root: URL
    private let io = DispatchQueue(label: "com.airbridge.devicecache", qos: .utility)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {
        // A demo run keeps its cache apart from the installed app's.
        if DemoMode.isEnabled {
            root = DemoMode.scratchDirectory.appendingPathComponent("cache", isDirectory: true)
            // Each demo run starts from what DemoPhone sends, not a past run's copy.
            try? FileManager.default.removeItem(at: root)
            return
        }
        // Nor do tests write into it.
        if NSClassFromString("XCTestCase") != nil {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("airbridge-tests/cache", isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            return
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        root = support.appendingPathComponent("AirBridge/cache", isDirectory: true)
    }

    // MARK: - Listings

    func save<T: Encodable & Sendable>(_ value: T, device: String, name: String) {
        let url = fileURL(device: device, name: name + ".json")
        let encoder = self.encoder
        io.async {
            guard let data = try? encoder.encode(value) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    func load<T: Decodable>(_ type: T.Type, device: String, name: String) -> T? {
        let url = fileURL(device: device, name: name + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    /// Deletes every listing whose name starts with `prefix`, for all devices.
    func removeFiles(named prefix: String) {
        let root = self.root
        io.async {
            let fm = FileManager.default
            guard let devices = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
            for device in devices {
                guard let files = try? fm.contentsOfDirectory(at: device, includingPropertiesForKeys: nil) else { continue }
                for file in files where file.lastPathComponent.hasPrefix(prefix) {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }

    // MARK: - Images

    func saveImage(_ data: Data, device: String, folder: String, key: String) {
        let url = imageURL(device: device, folder: folder, key: key)
        io.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The stored bytes, for callers that decode off the main thread.
    func loadImageData(device: String, folder: String, key: String) -> Data? {
        try? Data(contentsOf: imageURL(device: device, folder: folder, key: key))
    }

    func loadImage(device: String, folder: String, key: String) -> NSImage? {
        let url = imageURL(device: device, folder: folder, key: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return NSImage(data: data)
    }

    // MARK: - Paths

    private func fileURL(device: String, name: String) -> URL {
        root.appendingPathComponent(Self.hash(device), isDirectory: true).appendingPathComponent(name)
    }

    private func imageURL(device: String, folder: String, key: String) -> URL {
        root.appendingPathComponent(Self.hash(device), isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(Self.hash(key) + ".img")
    }

    /// Short stable file-system-safe name for a key (public key, path, id).
    static func hash(_ s: String) -> String {
        let digest = SHA256.hash(data: Data(s.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
