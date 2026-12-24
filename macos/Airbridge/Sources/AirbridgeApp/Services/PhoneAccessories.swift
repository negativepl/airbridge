import BatteryWidgetUI
import Foundation
import Protocol
import SwiftUI

/// The devices connected to the phone that report a battery: which of them the
/// menu and the widget show, and what they are. The phone's guess stands until
/// the user picks something else. A watch is shown from the start, the rest
/// once turned on.
@MainActor
@Observable
final class PhoneAccessories {
    static let shared = PhoneAccessories()

    private static let shownKey = "phoneAccessoryShown"
    private static let kindKey = "phoneAccessoryKind"

    @ObservationIgnored private let defaults: UserDefaults
    /// By the accessory's id, only what the user has chosen.
    private var shown: [String: Bool]
    private var kinds: [String: String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shown = defaults.dictionary(forKey: Self.shownKey) as? [String: Bool] ?? [:]
        kinds = defaults.dictionary(forKey: Self.kindKey) as? [String: String] ?? [:]
    }

    /// Everything connected to this phone that reports a battery.
    func all(of info: DeviceInfo?) -> [BatteryDevice] {
        guard let info else { return [] }
        if let accessories = info.accessories {
            return accessories.map {
                BatteryDevice(id: $0.id, name: $0.name, kind: kind(of: $0.id, name: $0.name, reported: $0.type), percent: $0.battery)
            }
        }
        // A phone from before the list sends its watch alone.
        guard let name = info.wearableName, let level = info.wearableBattery else { return [] }
        let id = Self.olderID(name)
        return [BatteryDevice(id: id, name: name, kind: kind(of: id, name: name, reported: "watch"), percent: level)]
    }

    func visible(of info: DeviceInfo?) -> [BatteryDevice] { all(of: info).filter(isShown) }

    func isShown(_ device: BatteryDevice) -> Bool {
        shown[device.id] ?? shown[Self.olderID(device.name)] ?? (device.kind == .watch)
    }

    func setShown(_ device: BatteryDevice, _ value: Bool) {
        shown[device.id] = value
        defaults.set(shown, forKey: Self.shownKey)
    }

    func setKind(_ device: BatteryDevice, _ kind: BatteryDeviceKind) {
        // Naming it something else must not take it off the menu.
        setShown(device, isShown(device))
        kinds[device.id] = kind.rawValue
        defaults.set(kinds, forKey: Self.kindKey)
    }

    private func kind(of id: String, name: String, reported: String) -> BatteryDeviceKind {
        let kind = BatteryDeviceKind(rawValue: kinds[id] ?? kinds[Self.olderID(name)] ?? reported) ?? .other
        return kind == .phone ? .other : kind
    }

    /// What a watch goes by while its phone sends no list. A choice made then
    /// still counts once the phone is updated.
    private static func olderID(_ name: String) -> String { "watch:\(name)" }
}

extension [BatteryDevice] {
    /// Two phones can be connected to the same headphones.
    func withoutRepeats() -> [BatteryDevice] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}
