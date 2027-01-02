import AppKit
import Foundation

/// The island's clipboard history: what was copied on the Mac and what
/// arrived from the phone. Held in memory only, never written to disk, and
/// capped at `limit` entries. Content marked concealed or transient never
/// gets here (ClipboardMonitor drops it before anything sees it).
@Observable
@MainActor
final class ClipboardHistory {
    static let shared = ClipboardHistory()

    static let limit = 20
    nonisolated static let enabledKey = "islandClipboardHistory"

    /// Shown on the island next to the file shelf. Needs the shelf itself.
    nonisolated static var isEnabled: Bool {
        IslandShelfSettings.isEnabled && (UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true)
    }

    enum Origin: Equatable { case mac, phone }

    enum Payload: Equatable {
        case text(String)
        case image(Data)
    }

    struct Entry: Identifiable {
        var id = UUID()
        let payload: Payload
        let origin: Origin
        var date: Date
        /// Decoded once, for the row's thumbnail.
        let image: NSImage?
    }

    private(set) var entries: [Entry] = []
    /// The entry that is on the pasteboard right now (the row's checkmark).
    private(set) var currentID: UUID?
    /// True for a moment after a row was copied: the island's green light.
    private(set) var copyFlash = false

    /// Puts content on the Mac's pasteboard. Set by ClipboardService; the
    /// clipboard monitor then sends it to the phone like any other copy.
    var writer: ((Payload) -> Void)?

    private var flashTask: Task<Void, Never>?

    init() {}

    /// A new copy (or an arrival). The same content again moves the existing
    /// entry to the top instead of adding a second one; it keeps its origin.
    /// `onPasteboard` is false for a link that only came to the island: it is
    /// kept here, but the checkmark stays with what is really on the pasteboard.
    func record(_ payload: Payload, origin: Origin, at date: Date = Date(), onPasteboard: Bool = true) {
        if let index = entries.firstIndex(where: { $0.payload == payload }) {
            // Same content: it leaves its place and comes in again at the top
            // (a new identity, so the list fades it out and slides it in
            // rather than dragging its text across the rows in between).
            let old = entries.remove(at: index)
            if index == 0 && currentID == old.id {
                entries.insert(Entry(id: old.id, payload: old.payload, origin: old.origin, date: date, image: old.image), at: 0)
                return
            }
            let entry = Entry(payload: old.payload, origin: old.origin, date: date, image: old.image)
            entries.insert(entry, at: 0)
            if onPasteboard || currentID == old.id { currentID = entry.id }
            return
        }
        let image: NSImage? = if case .image(let data) = payload { NSImage(data: data) } else { nil }
        let entry = Entry(payload: payload, origin: origin, date: date, image: image)
        entries.insert(entry, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        if onPasteboard { currentID = entry.id }
    }

    /// A row clicked: back on the pasteboard, back at the top.
    func copy(_ entry: Entry, at date: Date = Date()) {
        writer?(entry.payload)
        record(entry.payload, origin: entry.origin, at: date)
        flashTask?.cancel()
        copyFlash = true
        flashTask = Task { @MainActor [weak self] in
            // Long enough for the light to come up before it goes.
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.copyFlash = false
        }
    }

    func clear() {
        entries.removeAll()
        currentID = nil
    }

    // MARK: Presentation

    /// Main part of the row: the domain for a link, the text otherwise.
    static func title(of entry: Entry) -> String {
        switch entry.payload {
        case .text(let text):
            if let url = ClipboardService.detectURL(in: text) { return ClipboardService.linkHost(url) }
            return ClipboardService.previewText(for: text)
        case .image:
            return L10n.clipboardReceivedImage
        }
    }

    /// Secondary part: a link's path, an image's pixel size.
    static func detail(of entry: Entry) -> String {
        switch entry.payload {
        case .text(let text):
            guard let url = ClipboardService.detectURL(in: text) else { return "" }
            return ClipboardService.linkDetail(url) ?? ""
        case .image:
            guard let rep = entry.image?.representations.first, rep.pixelsWide > 0 else { return "" }
            return " \(rep.pixelsWide) × \(rep.pixelsHigh)"
        }
    }

    /// Full content for the hover help.
    static func help(of entry: Entry) -> String {
        switch entry.payload {
        case .text(let text): return String(text.prefix(500))
        case .image: return title(of: entry) + detail(of: entry)
        }
    }

    /// "now", "4 min", "12:41", "yesterday", or a date.
    static func timeLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return L10n.clipboardHistoryNow }
        if seconds < 3600 { return L10n.clipboardHistoryMinutes(Int(seconds / 60)) }
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return L10n.clipboardHistoryYesterday
        }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
