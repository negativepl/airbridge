import AppKit
import LiveActivityUI
import Protocol

/// Shows a Live Update as a Live Activity of the system. A protocol, so tests
/// need no system service.
@MainActor
protocol LiveActivityHosting: AnyObject {
    func status(of id: String) -> LiveActivityStatus
    func start(id: String, _ update: LiveUpdate) throws(LiveActivityStartError)
    func update(id: String, _ update: LiveUpdate)
    func end(id: String)
}

enum LiveActivityStatus { case none, running, dismissed }

enum LiveActivityStartError: Error {
    /// None of the app's windows is on the screen. The system starts an
    /// activity only for an app the user can see.
    case notVisible
    /// Switched off in System Settings, or refused for another reason.
    case refused(String)
}

/// The Live Updates of the connected phones. On macOS 27.3 and newer they are
/// Live Activities in the menu bar; where that is not possible, AirBridge's
/// own menu lists them.
@MainActor
@Observable
final class PhoneLiveUpdates {
    static let shared = PhoneLiveUpdates(host: LiveActivityHost.make())
    static let enabledKey = "showLiveUpdates"

    struct Item: Identifiable, Equatable {
        /// The phone and the notification's key on it: two phones may use the same key.
        let id: String
        let device: String
        var update: LiveUpdate
        /// The phone is away; this is what it said last.
        var isStale = false
    }

    /// Everything the phones show, oldest first, also what is filtered out.
    private(set) var items: [Item] = []
    /// Shown by the system.
    private(set) var native: Set<String> = []

    /// What AirBridge's menu lists: whatever the system does not show.
    var listed: [Item] { items.filter { isAllowed($0) && !native.contains($0.id) } }

    @ObservationIgnored private let host: LiveActivityHosting?
    @ObservationIgnored private let defaults: UserDefaults
    /// How long a phone may be away before what it showed is no longer true.
    @ObservationIgnored private let disconnectGrace: Duration
    @ObservationIgnored private let retryInterval: Duration
    @ObservationIgnored private var starting: [String: Task<Void, Never>] = [:]
    /// Waiting for a running time to get a digit more or less.
    @ObservationIgnored private var resizing: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var savedIcons: Set<String> = []

    /// Switched on for this app in Settings (the list shared with notifications).
    @ObservationIgnored var isAppEnabled: (String) -> Bool = { _ in true }
    /// Puts the new one on the island. This also puts a window of ours on the
    /// screen, without which the system refuses the activity.
    @ObservationIgnored var announce: (LiveUpdate) -> Void = { _ in }
    /// The one on the island changed.
    @ObservationIgnored var refreshNotice: (LiveUpdate) -> Void = { _ in }
    /// An app was seen: it goes on the list in Settings.
    @ObservationIgnored var onApp: (LiveUpdate) -> Void = { _ in }

    init(host: LiveActivityHosting?, defaults: UserDefaults = .standard, disconnectGrace: Duration = .seconds(180),
         retryInterval: Duration = .milliseconds(100)) {
        self.host = host
        self.defaults = defaults
        self.disconnectGrace = disconnectGrace
        self.retryInterval = retryInterval
    }

    var isEnabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }

    // MARK: From the phone

    func received(_ update: LiveUpdate, from device: String) {
        onApp(update)
        if let png = Data(base64Encoded: update.appIcon), !png.isEmpty, savedIcons.insert(update.packageName).inserted {
            do { try PhoneAppIcon.save(png, package: update.packageName) } catch {
                Diag.log("Live", "icon not saved: \(error.localizedDescription)")
            }
        }
        let id = Self.id(update.key, device)
        let item = Item(id: id, device: device, update: update)
        if let index = items.firstIndex(where: { $0.id == id }) {
            guard items[index] != item else { return }
            items[index] = item
            guard isAllowed(item) else { return }
            refreshNotice(update)
            present(item, isNew: false)
        } else {
            items.append(item)
            if isAllowed(item) { present(item, isNew: true) }
        }
    }

    func ended(_ key: String, from device: String) { remove(Self.id(key, device)) }

    /// A phone that drops off Wi-Fi is usually back in seconds, and then sends
    /// what it still shows. Whatever it does not send again is over.
    func disconnected(_ device: String) {
        guard items.contains(where: { $0.device == device }) else { return }
        for index in items.indices where items[index].device == device { items[index].isStale = true }
        Task { [weak self, disconnectGrace] in
            try? await Task.sleep(for: disconnectGrace)
            guard let self else { return }
            for item in self.items where item.device == device && item.isStale { self.remove(item.id) }
        }
    }

    /// The switch or the list of apps in Settings changed.
    func settingsChanged() {
        for item in items {
            if !isAllowed(item) { stop(item.id) } else if !native.contains(item.id) { present(item, isNew: true) }
        }
    }

    /// The screen is back: what could not start behind a locked one can now.
    func screenReturned() {
        for item in items where isAllowed(item) && !native.contains(item.id) { present(item, isNew: true) }
    }

    // MARK: On the Mac

    private static func id(_ key: String, _ device: String) -> String { "\(device)|\(key)" }

    private func isAllowed(_ item: Item) -> Bool { isEnabled && isAppEnabled(item.update.packageName) }

    private func remove(_ id: String) {
        stop(id)
        items.removeAll { $0.id == id }
    }

    private func stop(_ id: String) {
        starting.removeValue(forKey: id)?.cancel()
        resizing.removeValue(forKey: id)?.cancel()
        host?.end(id: id)
        native.remove(id)
    }

    private func present(_ item: Item, isNew: Bool) {
        switch host?.status(of: item.id) {
        case .running:
            host?.update(id: item.id, item.update)
            resizeLater(item.id)
        case .dismissed:
            // Put away by hand: not again. It stays in the menu.
            native.remove(item.id)
        case .some(.none):
            native.remove(item.id)
            if isNew { announce(item.update) }
            // An update tries once; a new one waits for the island to be up.
            if starting[item.id] == nil { start(item.id, attempts: isNew ? 30 : 1) }
        case nil:
            if isNew { announce(item.update) }
        }
    }

    /// The room for a running time is set when it is sent, so it is sent again
    /// when "9:59" becomes "10:00".
    private func resizeLater(_ id: String) {
        resizing.removeValue(forKey: id)?.cancel()
        guard let update = items.first(where: { $0.id == id })?.update, let timerAt = update.timerAt,
              let change = PhoneActivityState.nextWidthChange(
                timer: Date(timeIntervalSince1970: Double(timerAt) / 1000), countsDown: update.countsDown) else { return }
        resizing[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(change.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self, let item = self.items.first(where: { $0.id == id }),
                  self.host?.status(of: id) == .running else { return }
            self.host?.update(id: id, item.update)
            self.resizeLater(id)
        }
    }

    private func start(_ id: String, attempts: Int) {
        starting[id] = Task { [weak self, retryInterval] in
            for attempt in 1...attempts {
                guard let self, !Task.isCancelled, let item = self.items.first(where: { $0.id == id }) else { return }
                do throws(LiveActivityStartError) {
                    try self.host?.start(id: id, item.update)
                    self.native.insert(id)
                    self.resizeLater(id)
                    Diag.log("Live", "Live Activity started: \(item.update.packageName)")
                    break
                } catch {
                    guard case .notVisible = error, attempt < attempts else {
                        Diag.log("Live", "not started as a Live Activity: \(error)")
                        break
                    }
                }
                try? await Task.sleep(for: retryInterval)
            }
            guard !Task.isCancelled else { return }
            self?.starting[id] = nil
        }
    }
}
