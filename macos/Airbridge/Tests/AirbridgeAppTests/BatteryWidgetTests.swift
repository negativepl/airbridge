import BatteryWidgetUI
import XCTest
@testable import AirbridgeApp
@testable import Protocol

@MainActor
final class BatteryWidgetTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "battery-widget-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    private func info(accessories: [PhoneAccessory]? = nil, watch: (String, Int)? = nil) -> DeviceInfo {
        DeviceInfo(name: "Pixel", model: "P", manufacturer: "Google", androidVersion: "17", sdkInt: 37,
                   totalStorageBytes: 1, freeStorageBytes: 1, totalRamBytes: 1, freeRamBytes: 1, batteryPercent: 59,
                   wearableName: watch?.0, wearableBattery: watch?.1, accessories: accessories)
    }

    private let watch = PhoneAccessory(id: "w", name: "Pixel Watch", type: "watch", battery: 91)
    private let pad = PhoneAccessory(id: "p", name: "Pad", type: "gamepad", battery: 15)

    // MARK: - What is shown

    func testOnlyAWatchIsShownFromTheStart() {
        let accessories = PhoneAccessories(defaults: defaults())
        let info = info(accessories: [watch, pad])
        XCTAssertEqual(accessories.all(of: info).map(\.kind), [.watch, .gamepad])
        XCTAssertEqual(accessories.visible(of: info).map(\.id), ["w"])
    }

    func testChoicesAreKept() {
        let defaults = defaults(), info = info(accessories: [watch, pad])
        let accessories = PhoneAccessories(defaults: defaults)
        accessories.setShown(accessories.all(of: info)[0], false)
        accessories.setShown(accessories.all(of: info)[1], true)
        accessories.setKind(accessories.all(of: info)[1], .mouse)
        let reopened = PhoneAccessories(defaults: defaults)
        XCTAssertEqual(reopened.visible(of: info).map(\.id), ["p"])
        XCTAssertEqual(reopened.visible(of: info).first?.kind, .mouse)
    }

    func testChangingTheKindDoesNotChangeWhetherItIsShown() {
        let accessories = PhoneAccessories(defaults: defaults()), info = info(accessories: [watch, pad])
        accessories.setKind(accessories.all(of: info)[0], .other)
        accessories.setKind(accessories.all(of: info)[1], .watch)
        XCTAssertEqual(accessories.visible(of: info).map(\.id), ["w"])
    }

    func testAnOlderPhoneStillShowsItsWatch() {
        let accessories = PhoneAccessories(defaults: defaults())
        let devices = accessories.visible(of: info(watch: ("Pixel Watch", 91)))
        XCTAssertEqual(devices.map(\.name), ["Pixel Watch"])
        XCTAssertEqual(devices.first?.percent, 91)
        XCTAssertTrue(accessories.all(of: info()).isEmpty)
        // An empty list from a newer phone wins over the old fields.
        XCTAssertTrue(accessories.all(of: info(accessories: [], watch: ("Pixel Watch", 91))).isEmpty)
    }

    func testAChoiceSurvivesThePhonesUpdate() {
        let accessories = PhoneAccessories(defaults: defaults())
        accessories.setShown(accessories.all(of: info(watch: ("Pixel Watch", 91)))[0], false)
        XCTAssertTrue(accessories.visible(of: info(accessories: [watch])).isEmpty)
        accessories.setShown(accessories.all(of: info(accessories: [watch]))[0], true)
        XCTAssertEqual(accessories.visible(of: info(accessories: [watch])).count, 1)
    }

    func testTheSameDeviceOnTwoPhonesIsListedOnce() {
        XCTAssertEqual([device(80), device(80), device(5, id: "p")].withoutRepeats().map(\.id), ["w", "p"])
    }

    func testUnknownTypeIsOther() {
        let accessories = PhoneAccessories(defaults: defaults())
        let list = [PhoneAccessory(id: "a", name: "A", type: "glasses", battery: 5), PhoneAccessory(id: "b", name: "B", type: "phone", battery: 5)]
        XCTAssertEqual(accessories.all(of: info(accessories: list)).map(\.kind), [.other, .other])
    }

    func testAccessoriesDecode() throws {
        let json = #"{"type":"device_info_response","info":{"name":"G","model":"M","manufacturer":"S","android_version":"17","sdk_int":37,"total_storage_bytes":1,"free_storage_bytes":1,"total_ram_bytes":1,"free_ram_bytes":1,"battery_percent":80,"accessories":[{"id":"w","name":"Pixel Watch","type":"watch","battery":91}]}}"#
        guard case .deviceInfoResponse(let info) = try JSONDecoder().decode(Message.self, from: Data(json.utf8)) else { return XCTFail("wrong type") }
        XCTAssertEqual(info.accessories, [watch])
    }

    func testEveryKindHasAnIcon() {
        for kind in BatteryDeviceKind.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil), kind.symbol)
        }
    }

    // MARK: - The file

    func testSnapshotFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("widget-\(UUID().uuidString)/batteries.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertNil(BatterySnapshot.load(from: file))
        let snapshot = BatterySnapshot(devices: [device(91)], updatedAt: Date(timeIntervalSinceReferenceDate: 1000))
        try snapshot.save(to: file)
        try snapshot.save(to: file)
        XCTAssertEqual(BatterySnapshot.load(from: file), snapshot)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertTrue(snapshot.isCurrent(at: snapshot.updatedAt.addingTimeInterval(BatterySnapshot.heartbeat + 60)))
        XCTAssertFalse(snapshot.isCurrent(at: snapshot.updatedAt.addingTimeInterval(BatterySnapshot.lifetime)))
    }

    // MARK: - Redraws

    private func device(_ percent: Int, charging: Bool = false, id: String = "w") -> BatteryDevice {
        BatteryDevice(id: id, name: "Pixel Watch", kind: .watch, percent: percent, isCharging: charging)
    }

    private final class Harness {
        var devices: [BatteryDevice] = []
        var date = Date(timeIntervalSinceReferenceDate: 0)
        var saved: [BatterySnapshot] = []
        var reloads = 0
    }

    private func publisher(_ h: Harness) -> BatteryWidgetPublisher {
        BatteryWidgetPublisher(disconnectGrace: .milliseconds(80), now: { h.date }, save: { h.saved.append($0) },
                               reload: { h.reloads += 1 }, current: { h.devices })
    }

    func testPercentWaitsButWhatIsNoticedDoesNot() {
        let h = Harness(), publisher = publisher(h)
        h.devices = [device(91)]
        publisher.update()
        XCTAssertEqual(h.reloads, 1)
        h.devices = [device(90)]
        publisher.update()
        XCTAssertEqual(h.reloads, 1, "a percent alone waits")
        XCTAssertEqual(h.saved.last?.devices.first?.percent, 90, "but is written down at once")
        // As the app does, confirming the file on the way.
        for _ in 0..<4 {
            h.date += BatteryWidgetPublisher.percentInterval / 4
            publisher.update()
        }
        XCTAssertEqual(h.reloads, 2, "and is drawn once its time comes, even if nothing changed since")
        h.devices = [device(90, charging: true)]
        publisher.update()
        XCTAssertEqual(h.reloads, 3)
        h.devices = [device(90, charging: true), device(50, id: "p")]
        publisher.update()
        XCTAssertEqual(h.reloads, 4)
    }

    func testLowBatteryIsDrawnAtOnce() {
        let h = Harness(), publisher = publisher(h)
        h.devices = [device(21)]
        publisher.update()
        h.devices = [device(20)]
        publisher.update()
        XCTAssertEqual(h.reloads, 2)
    }

    func testTheFileIsConfirmedWithoutARedraw() {
        let h = Harness(), publisher = publisher(h)
        h.devices = [device(91)]
        publisher.update()
        publisher.update()
        XCTAssertEqual(h.saved.count, 1)
        h.date += BatterySnapshot.heartbeat
        publisher.update()
        XCTAssertEqual(h.saved.count, 2)
        XCTAssertEqual(h.reloads, 1)
    }

    /// The widget may have drawn itself empty while the Mac slept.
    func testAfterTheFileRanOutTheWidgetIsRedrawn() {
        let h = Harness(), publisher = publisher(h)
        h.devices = [device(91)]
        publisher.update()
        h.date += BatterySnapshot.lifetime
        publisher.update()
        XCTAssertEqual(h.reloads, 2)
        publisher.update()
        XCTAssertEqual(h.reloads, 2)
    }

    func testAShortDisconnectIsNotShown() async throws {
        let h = Harness(), publisher = publisher(h)
        h.devices = [device(91)]
        publisher.update()
        h.devices = []
        publisher.update()
        h.devices = [device(91)]
        publisher.update()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(h.reloads, 1)
        h.devices = []
        publisher.update()
        XCTAssertEqual(h.reloads, 1)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(h.reloads, 2)
        XCTAssertEqual(h.saved.last?.devices, [])
    }
}
