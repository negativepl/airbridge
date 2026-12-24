import SwiftUI

/// How the island looks and how long it stays, set in Settings. The defaults
/// are the island as designed; anything stored outside the limits is ignored.
@MainActor
@Observable
final class IslandSettings {
    static let shared = IslandSettings()

    /// What lies over the glass below the notch.
    enum Background: String, CaseIterable, Identifiable {
        case glass, darkGlass, black
        var id: Self { self }

        /// The black veil's opacity at the bottom edge (see `IslandVeil`).
        var bottomVeil: Double {
            switch self {
            case .glass: 0.18
            case .darkGlass: 0.62
            case .black: 1
            }
        }

        var title: String {
            switch self {
            case .glass: L10n.isPL ? "Szkło" : "Glass"
            case .darkGlass: L10n.isPL ? "Ciemne szkło" : "Dark glass"
            case .black: L10n.isPL ? "Czarne" : "Black"
            }
        }
    }

    /// From what every state's texts and buttons need, to a wide island.
    static let widths: ClosedRange<Double> = 360...560
    static let defaultWidth: Double = 360
    static let displayTimes: [Double] = [3, 5, 10]
    static let defaultDisplayTime: Double = 5

    private enum Key {
        static let width = "islandMaxWidth"
        static let background = "islandBackground"
        static let displayTime = "islandDisplayTime"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var width: Double {
        didSet { defaults.set(width, forKey: Key.width) }
    }
    var background: Background {
        didSet { defaults.set(background.rawValue, forKey: Key.background) }
    }
    /// How long a received file or clipboard receipt stays, in seconds.
    var displayTime: Double {
        didSet { defaults.set(displayTime, forKey: Key.displayTime) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let width = defaults.object(forKey: Key.width) as? Double
        self.width = width.flatMap { Self.widths.contains($0) ? $0 : nil } ?? Self.defaultWidth
        background = defaults.string(forKey: Key.background).flatMap(Background.init) ?? .glass
        let time = defaults.object(forKey: Key.displayTime) as? Double
        displayTime = time.flatMap { Self.displayTimes.contains($0) ? $0 : nil } ?? Self.defaultDisplayTime
    }

    var isDefault: Bool {
        width == Self.defaultWidth && background == .glass && displayTime == Self.defaultDisplayTime
    }

    func reset() {
        width = Self.defaultWidth
        background = .glass
        displayTime = Self.defaultDisplayTime
        // Nothing stored, so a later change of the defaults reaches it too.
        for key in [Key.width, Key.background, Key.displayTime] { defaults.removeObject(forKey: key) }
    }
}

/// A situation Settings can show on the real island, with made-up content.
/// Nothing is sent, received or answered (see `TransferPopup.preview`).
enum IslandPreview: String, CaseIterable, Identifiable {
    case incomingFile, sending, received, failed, clipboard, incomingCall, call, headphones, scan, shelf
    var id: Self { self }

    @MainActor static var available: [IslandPreview] {
        allCases.filter { $0 != .shelf || IslandShelfSettings.isEnabled }
    }

    var title: String {
        switch self {
        case .incomingFile: L10n.isPL ? "Przychodzący plik" : "Incoming file"
        case .sending: L10n.isPL ? "Wysyłanie pliku" : "Sending a file"
        case .received: L10n.isPL ? "Odebrany plik" : "Received file"
        case .failed: L10n.isPL ? "Nieudane przesyłanie" : "Failed transfer"
        case .clipboard: L10n.isPL ? "Link skopiowany na telefonie" : "Link copied on the phone"
        case .incomingCall: L10n.isPL ? "Połączenie przychodzące" : "Incoming call"
        case .call: L10n.isPL ? "Trwająca rozmowa" : "Call in progress"
        case .headphones: L10n.isPL ? "Przełączanie słuchawek" : "Headphone handoff"
        case .scan: L10n.isPL ? "Skanowanie dokumentu" : "Document scan"
        case .shelf: L10n.shelfTitle
        }
    }

    struct Step {
        let state: TransferPopupState
        /// Time until the next step; the last one stays as long as a notice does.
        let seconds: Double
    }

    /// What the island shows, in order. Empty for the shelf, which opens itself.
    func steps(now: Date = Date()) -> [Step] {
        let file = L10n.isPL ? "Zdjęcia z wakacji nad morzem.zip" : "Summer holiday photos.zip"
        let caller = L10n.isPL ? "Anna Kowalska" : "Anna Smith"
        func transfer(receiving: Bool) -> [Step] {
            stride(from: 0.04, through: 1, by: 0.06).map {
                Step(state: .transferring(filename: file, progress: $0, isReceiving: receiving), seconds: 0.14)
            } + [
                Step(state: .transferring(filename: file, progress: 1, isReceiving: receiving), seconds: 0.26),
                Step(state: .complete(filename: file, isReceiving: receiving), seconds: 0),
            ]
        }
        switch self {
        case .incomingFile: return [Step(state: .incoming(filename: file, sizeBytes: 48_400_000), seconds: 0)]
        case .sending: return [Step(state: .waiting(filename: file), seconds: 1.4)] + transfer(receiving: false)
        case .received: return transfer(receiving: true)
        case .failed: return [Step(state: .failed(filename: file), seconds: 0)]
        case .clipboard:
            let url = URL(string: "https://example.com/travel/lisbon")
            return [Step(state: .clipboardReceived(preview: "example.com/travel/lisbon", url: url), seconds: 0)]
        case .incomingCall: return [Step(state: .incomingCall(caller: caller, canAnswer: true, canDecline: true), seconds: 0)]
        case .call: return [Step(state: .callInProgress(caller: caller, startedAt: now, headphonesMoved: false), seconds: 0)]
        case .headphones: return [Step(state: .headphonePrompt, seconds: 0)]
        case .scan: return [Step(state: .captureWaiting(isScan: true), seconds: 0)]
        case .shelf: return []
        }
    }
}

extension EnvironmentValues {
    /// The island shows a preview: its buttons only put it away.
    @Entry var isIslandPreview = false
}
