import AppKit
import BatteryWidgetUI
import Foundation
import Observation
import WidgetKit

/// Hands the batteries to the widget: writes them down and asks the system to
/// redraw it. The system allows an app only so many redraws a day, so a changed
/// percentage waits its turn, while anything the user would notice at once
/// (a device came or went, charging started, the battery got low) does not.
@MainActor
final class BatteryWidgetPublisher {
    /// Between redraws for a percentage alone.
    static let percentInterval: TimeInterval = 20 * 60
    /// A phone that drops off Wi-Fi is usually back in seconds.
    private let disconnectGrace: Duration

    private let current: @MainActor () -> [BatteryDevice]
    private let save: (BatterySnapshot) -> Void
    private let reload: () -> Void
    private let now: () -> Date

    private var saved: BatterySnapshot?
    /// What the widget was last told to draw.
    private var drawn: [BatteryDevice]?
    private var drawnAt = Date.distantPast
    private var pending: Task<Void, Never>?
    private var isObserving = false

    init(
        disconnectGrace: Duration = .seconds(30),
        now: @escaping () -> Date = Date.init,
        save: @escaping (BatterySnapshot) -> Void = { snapshot in
            do { try snapshot.save() } catch { Diag.log("Widget", "saving failed: \(error.localizedDescription)") }
        },
        reload: @escaping () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: BatterySnapshot.widgetKind) },
        current: @escaping @MainActor () -> [BatteryDevice]
    ) {
        self.disconnectGrace = disconnectGrace
        self.now = now
        self.save = save
        self.reload = reload
        self.current = current
    }

    /// Follows the batteries until the app quits.
    func start() {
        guard !isObserving else { return }
        isObserving = true
        observe()
        Task { [weak self] in
            while let self {
                self.update()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish([]) }
        }
    }

    private func observe() {
        withObservationTracking { _ = current() } onChange: { [weak self] in
            Task { @MainActor in
                self?.update()
                self?.observe()
            }
        }
    }

    /// Internal so tests can drive it.
    func update() {
        let devices = current()
        if devices.isEmpty, drawn?.isEmpty == false {
            guard pending == nil else { return }
            pending = Task { [weak self, disconnectGrace] in
                try? await Task.sleep(for: disconnectGrace)
                guard let self, !Task.isCancelled else { return }
                self.pending = nil
                if self.current().isEmpty { self.publish([]) }
            }
            return
        }
        pending?.cancel()
        pending = nil
        publish(devices)
    }

    private func publish(_ devices: [BatteryDevice]) {
        // The file ran out while the Mac slept, and the widget may have drawn
        // itself without a phone since.
        if let saved, !saved.isCurrent(at: now()) { drawn = nil }
        if saved?.devices != devices || now().timeIntervalSince(saved?.updatedAt ?? .distantPast) >= BatterySnapshot.heartbeat {
            let snapshot = BatterySnapshot(devices: devices, updatedAt: now())
            save(snapshot)
            saved = snapshot
        }
        guard drawn != devices else { return }
        let onlyPercent = drawn.map { Self.noticed($0) == Self.noticed(devices) } ?? false
        guard !onlyPercent || now().timeIntervalSince(drawnAt) >= Self.percentInterval else { return }
        drawn = devices
        drawnAt = now()
        reload()
    }

    /// The devices without their exact percentage.
    private static func noticed(_ devices: [BatteryDevice]) -> [String] {
        devices.map { "\($0.id)|\($0.name)|\($0.kind.rawValue)|\($0.isCharging)|\($0.isLow)" }
    }
}

extension BatteryWidgetPublisher {
    private static var running: BatteryWidgetPublisher?

    /// The one that feeds the installed widget: every connected phone, each
    /// followed by its devices.
    static func shared(for connection: ConnectionService) -> BatteryWidgetPublisher {
        if let running { return running }
        let publisher = BatteryWidgetPublisher { [weak connection] in
            (connection?.connectedDevices ?? []).flatMap { device -> [BatteryDevice] in
                guard let info = device.deviceInfo else { return [] }
                return [BatteryDevice(id: device.publicKey, name: info.name, kind: .phone,
                                      percent: info.batteryPercent, isCharging: info.batteryCharging)]
                    + PhoneAccessories.shared.visible(of: info)
            }
            .withoutRepeats()
        }
        running = publisher
        return publisher
    }
}
