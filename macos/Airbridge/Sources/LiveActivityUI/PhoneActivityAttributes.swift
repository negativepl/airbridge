import ActivityKit
import Foundation

/// A Live Update of an app on the phone (a delivery, a ride, a timer), as the
/// Mac's Live Activity. Shared by the app, which starts it, and the widget
/// extension, which draws it. All of it together may take 4 KB, so the app
/// icon travels as a file (see `PhoneAppIcon`).
@available(macOS 27.3, *)
public struct PhoneActivityAttributes: ActivityAttributes {
    public typealias ContentState = PhoneActivityState

    /// The notification's key on the phone.
    public let key: String
    public let appName: String
    public let packageName: String

    public init(key: String, appName: String, packageName: String) {
        self.key = key
        self.appName = appName
        self.packageName = packageName
    }
}

public struct PhoneActivityState: Codable, Hashable, Sendable {
    public let title: String
    public let text: String
    /// What the phone shows in its status bar: "4 min".
    public let shortText: String
    /// 0…1, nil without progress.
    public let progress: Double?
    /// The moment a timer counts from, or down to.
    public let timer: Date?
    public let countsDown: Bool
    /// "0:00" or "00:00": as wide as the timer's time is now. A running time
    /// says nothing of its own width, and a paused one must be just as wide.
    public let timerWidth: String

    public init(title: String, text: String, shortText: String = "", progress: Double? = nil,
                timer: Date? = nil, countsDown: Bool = false, now: Date = .now) {
        // Far from the 4 KB even in Cyrillic.
        self.title = String(title.prefix(120))
        self.text = String(text.prefix(300))
        self.shortText = String(shortText.prefix(24))
        self.progress = progress.map { min(max($0, 0), 1) }
        self.timer = timer
        self.countsDown = countsDown
        // Half a second of tolerance: sent right at the change, it counts as past it.
        let shown = timer.map { countsDown ? $0.timeIntervalSince(now) - 0.5 : now.timeIntervalSince($0) + 0.5 } ?? 0
        timerWidth = Self.widths.last { shown >= $0.from }?.text ?? "0:00"
    }

    private static let widths: [(from: TimeInterval, text: String)] = [(600, "00:00"), (3600, "0:00:00"), (36000, "00:00:00")]

    /// When the time will next take more or less room, so that it can be sent again.
    public static func nextWidthChange(timer: Date, countsDown: Bool, after now: Date = .now) -> Date? {
        let changes = widths.map { countsDown ? timer.addingTimeInterval(-$0.from) : timer.addingTimeInterval($0.from) }
        return changes.filter { $0.timeIntervalSince(now) > 0.5 }.min()
    }

    /// The few characters there is room for in the menu bar.
    public enum Brief: Equatable {
        case text(String), timer(Date, countsDown: Bool), percent(Double), nothing

        var words: String? {
            switch self {
            case .text(let text): text
            case .percent(let progress): progress.formatted(.percent.precision(.fractionLength(0)))
            case .timer, .nothing: nil
            }
        }
    }

    /// Longer words ("Almost there") would stretch the menu bar and end up under
    /// the notch. Android keeps them out of its status bar as well; the opened
    /// activity has them in full.
    private static let briefLength = 8

    public var brief: Brief {
        if !shortText.isEmpty, shortText.count <= Self.briefLength { return .text(shortText) }
        if let timer { return .timer(timer, countsDown: countsDown) }
        if let progress { return .percent(progress) }
        return shortText.isEmpty ? .nothing : .text(shortText)
    }
}
