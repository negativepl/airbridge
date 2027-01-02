import Foundation

/// What an app on the phone shows as an Android Live Update: a delivery, a
/// ride, a timer.
public struct LiveUpdate: Codable, Equatable, Sendable {
    /// The notification's key on the phone.
    public let key: String
    public let packageName: String
    public let appName: String
    public let title: String
    public let text: String
    /// The few characters of the phone's status bar chip: "4 min".
    public let shortText: String
    /// 0…1, nil without progress.
    public let progress: Double?
    /// Milliseconds since 1970 a timer counts from, or down to with `countsDown`.
    public let timerAt: Int64?
    public let countsDown: Bool
    /// PNG, base64.
    public let appIcon: String

    public init(key: String, packageName: String, appName: String, title: String, text: String, shortText: String = "",
                progress: Double? = nil, timerAt: Int64? = nil, countsDown: Bool = false, appIcon: String = "") {
        self.key = key
        self.packageName = packageName
        self.appName = appName
        self.title = title
        self.text = text
        self.shortText = shortText
        self.progress = progress
        self.timerAt = timerAt
        self.countsDown = countsDown
        self.appIcon = appIcon
    }

    private enum CodingKeys: String, CodingKey {
        case key = "notification_key"
        case packageName = "package_name"
        case appName = "app_name"
        case title, text, progress
        case shortText = "short_text"
        case timerAt = "timer_at"
        case countsDown = "counts_down"
        case appIcon = "app_icon"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            key: try c.decode(String.self, forKey: .key),
            packageName: try c.decode(String.self, forKey: .packageName),
            appName: try c.decode(String.self, forKey: .appName),
            title: try c.decode(String.self, forKey: .title),
            text: try c.decode(String.self, forKey: .text),
            shortText: try c.decodeIfPresent(String.self, forKey: .shortText) ?? "",
            progress: try c.decodeIfPresent(Double.self, forKey: .progress),
            timerAt: try c.decodeIfPresent(Int64.self, forKey: .timerAt),
            countsDown: try c.decodeIfPresent(Bool.self, forKey: .countsDown) ?? false,
            appIcon: try c.decodeIfPresent(String.self, forKey: .appIcon) ?? ""
        )
    }
}
