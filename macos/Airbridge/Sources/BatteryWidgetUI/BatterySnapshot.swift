import Foundation

/// What a device in the battery list is. The raw values are also the types
/// the phone sends for the devices connected to it.
public enum BatteryDeviceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case phone, watch, headphones, speaker, gamepad, keyboard, mouse, car, other
    public var id: Self { self }

    /// What a device connected to the phone can be.
    public static let accessories = allCases.filter { $0 != .phone }

    public var symbol: String {
        switch self {
        case .phone: "smartphone"
        case .watch: "watch.analog"
        case .headphones: "headphones"
        case .speaker: "hifispeaker"
        case .gamepad: "gamecontroller"
        case .keyboard: "keyboard"
        case .mouse: "computermouse"
        case .car: "car"
        case .other: "dot.radiowaves.right"
        }
    }

    public func title(polish: Bool) -> String {
        switch self {
        case .phone: polish ? "Telefon" : "Phone"
        case .watch: polish ? "Zegarek" : "Watch"
        case .headphones: polish ? "Słuchawki" : "Headphones"
        case .speaker: polish ? "Głośnik" : "Speaker"
        case .gamepad: polish ? "Pad" : "Game controller"
        case .keyboard: polish ? "Klawiatura" : "Keyboard"
        case .mouse: polish ? "Mysz" : "Mouse"
        case .car: polish ? "Samochód" : "Car"
        case .other: polish ? "Inne" : "Other"
        }
    }
}

public struct BatteryDevice: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let kind: BatteryDeviceKind
    public let percent: Int
    public let isCharging: Bool

    public init(id: String, name: String, kind: BatteryDeviceKind, percent: Int, isCharging: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.percent = min(max(percent, 0), 100)
        self.isCharging = isCharging
    }

    public var isLow: Bool { percent <= 20 && !isCharging }
}

/// The batteries as the app last knew them, handed to the widget in a file.
///
/// The widget runs in a sandbox, and an App Group needs an Apple developer
/// team. It gets read access to this one folder instead (Widget.entitlements),
/// which holds nothing else: the app's keys next to it stay out of its reach.
public struct BatterySnapshot: Codable, Equatable, Sendable {
    /// Empty while no phone is connected.
    public let devices: [BatteryDevice]
    public let updatedAt: Date

    public init(devices: [BatteryDevice], updatedAt: Date) {
        self.devices = devices
        self.updatedAt = updatedAt
    }

    public static let widgetKind = "com.airbridge.batteries"

    /// The app confirms the file at least every `heartbeat`. One much older
    /// than that was left behind by an app that is no longer running.
    public static let heartbeat: TimeInterval = 5 * 60
    public static let lifetime: TimeInterval = 15 * 60

    public func isCurrent(at date: Date) -> Bool { date.timeIntervalSince(updatedAt) < Self.lifetime }

    /// From the user database: in the widget's sandbox the home folder
    /// functions return its container.
    public static var file: URL {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/AirBridge/Widget/batteries.json")
    }

    public static func load(from file: URL = file) -> BatterySnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(BatterySnapshot.self, from: data)
    }

    public func save(to file: URL = file) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
