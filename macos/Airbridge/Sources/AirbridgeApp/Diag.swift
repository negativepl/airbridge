import Foundation
import Synchronization

/// Lekki diagnostyczny logger pisany do PLIKU
/// `~/Library/Application Support/AirBridge/diagnostics.log`.
///
/// Po co, skoro jest `os.Logger`: na tym Macu unified logging nie utrwala na
/// dysk wpisów poziomu default/info tego subsystemu (widać je tylko na żywo w
/// `log stream`). Diagnostyka reconnectu i sesji mirrora musi przeżyć realne
/// użycie, żeby dało się ją odczytać po fakcie — stąd prosty append do pliku.
///
/// Plik jest przycinany: gdy przekroczy `maxBytes`, zostaje jego końcówka
/// o rozmiarze `keepBytes`, więc log nigdy nie rośnie bez końca.
enum Diag {
    /// Wartościowy (Sendable) odpowiednik ISO8601DateFormatter z
    /// [.withInternetDateTime, .withFractionalSeconds]: ten sam format UTC.
    private static let timestampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static let fileURL: URL = {
        // A demo run never writes into the installed app's log.
        if DemoMode.isEnabled { return DemoMode.scratchDirectory.appendingPathComponent("diagnostics.log") }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("AirBridge")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("diagnostics.log")
    }()

    private static let maxBytes: UInt64 = 2 * 1024 * 1024
    private static let keepBytes: UInt64 = 1 * 1024 * 1024
    /// Writes between size checks; the size check is a stat, cheap but not free.
    private static let checkEvery = 200
    /// Zapisy od ostatniego sprawdzenia rozmiaru; mutex serializuje też sam
    /// zapis do pliku.
    private static let writesSinceCheck = Mutex(0)

    /// Serial background queue: callers (capture and encoder callbacks among
    /// them) must never wait on the disk.
    private static let queue = DispatchQueue(label: "airbridge.diag", qos: .utility)

    static func log(_ category: String, _ message: String) {
        let stamp = Date()
        queue.async { write(category, message, at: stamp) }
    }

    private static func write(_ category: String, _ message: String, at stamp: Date) {
        let line = "\(stamp.formatted(timestampStyle)) [\(category)] \(message)\n"
        let data = Data(line.utf8)
        writesSinceCheck.withLock { writes in
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL)
            }
            writes += 1
            if writes >= checkEvery {
                writes = 0
                trimIfNeeded()
            }
        }
    }

    /// Keeps the file under `maxBytes` by dropping its oldest part, cut at a
    /// line boundary so the surviving head is a whole entry.
    private static func trimIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? UInt64, size > maxBytes,
              let handle = try? FileHandle(forReadingFrom: fileURL) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: size - keepBytes)
        guard var tail = try? handle.readToEnd() else { return }
        if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) {
            tail = tail[tail.index(after: newline)...]
        }
        try? tail.write(to: fileURL, options: .atomic)
    }
}
