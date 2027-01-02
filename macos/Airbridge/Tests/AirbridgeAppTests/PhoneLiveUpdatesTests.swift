import LiveActivityUI
import SwiftUI
import XCTest
@testable import AirbridgeApp
@testable import Protocol

/// The phone's Live Updates on the Mac: as a Live Activity where the system
/// takes it, in AirBridge's menu everywhere else.
@MainActor
final class PhoneLiveUpdatesTests: XCTestCase {
    private final class FakeHost: LiveActivityHosting {
        var visible = true
        var refuses = false
        var running: [String: LiveUpdate] = [:]
        var dismissed: Set<String> = []
        var attempts = 0
        var updates = 0

        func status(of id: String) -> LiveActivityStatus {
            dismissed.contains(id) ? .dismissed : running[id] != nil ? .running : .none
        }
        func start(id: String, _ update: LiveUpdate) throws(LiveActivityStartError) {
            attempts += 1
            if refuses { throw .refused("test") }
            if !visible { throw .notVisible }
            running[id] = update
        }
        func update(id: String, _ update: LiveUpdate) { running[id] = update; updates += 1 }
        func end(id: String) { running[id] = nil }
    }

    private let host = FakeHost()
    private var announced: [String] = []
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "PhoneLiveUpdatesTests")
        defaults.removePersistentDomain(forName: "PhoneLiveUpdatesTests")
    }

    private func service(host: LiveActivityHosting?, grace: Duration = .milliseconds(60)) -> PhoneLiveUpdates {
        let service = PhoneLiveUpdates(host: host, defaults: defaults, disconnectGrace: grace, retryInterval: .milliseconds(5))
        service.announce = { [weak self] in self?.announced.append($0.title) }
        return service
    }

    private func delivery(_ title: String = "4 min", key: String = "k", package: String = "com.food") -> LiveUpdate {
        LiveUpdate(key: key, packageName: package, appName: "Food", title: title, text: "On its way", shortText: title, progress: 0.8)
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(40)) }

    func testANewOneIsAnnouncedOnceAndThenOnlyUpdated() async throws {
        let live = service(host: host)
        live.received(delivery("4 min"), from: "pixel")
        try await settle()
        live.received(delivery("3 min"), from: "pixel")
        XCTAssertEqual(announced, ["4 min"])
        XCTAssertEqual(host.running.values.map(\.title), ["3 min"])
        XCTAssertTrue(live.listed.isEmpty, "shown by the system, so not in the menu as well")
        live.ended("k", from: "pixel")
        XCTAssertTrue(host.running.isEmpty)
        XCTAssertTrue(live.items.isEmpty)
    }

    /// The system refuses until a window of ours is on the screen; the island takes a moment.
    func testItWaitsForTheIslandAndStartsWithTheLatest() async throws {
        host.visible = false
        let live = service(host: host)
        live.received(delivery("4 min"), from: "pixel")
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(live.listed.count, 1)
        live.received(delivery("3 min"), from: "pixel")
        host.visible = true
        try await settle()
        XCTAssertEqual(host.running.values.map(\.title), ["3 min"])
        XCTAssertTrue(live.listed.isEmpty)
    }

    func testARefusalIsNotRepeatedAndTheMenuListsIt() async throws {
        host.refuses = true
        let live = service(host: host)
        live.received(delivery(), from: "pixel")
        try await settle()
        XCTAssertEqual(host.attempts, 1)
        XCTAssertEqual(live.listed.map(\.update.title), ["4 min"])
    }

    func testBeforeMacOS273TheMenuListsIt() {
        let live = service(host: nil)
        live.received(delivery(), from: "pixel")
        XCTAssertEqual(announced, ["4 min"])
        XCTAssertEqual(live.listed.count, 1)
    }

    func testOnePutAwayByHandStaysAway() async throws {
        let live = service(host: host)
        live.received(delivery("4 min"), from: "pixel")
        try await settle()
        host.dismissed = Set(host.running.keys)
        live.received(delivery("3 min"), from: "pixel")
        try await settle()
        XCTAssertEqual(host.attempts, 1)
        XCTAssertEqual(announced, ["4 min"])
        XCTAssertEqual(live.listed.count, 1)
    }

    func testAShortDropOfTheConnectionChangesNothing() async throws {
        let live = service(host: host)
        live.received(delivery(key: "a"), from: "pixel")
        live.received(delivery(key: "b"), from: "pixel")
        try await settle()
        live.disconnected("pixel")
        // Back, and the phone sends what it still shows: "b" ended meanwhile.
        live.received(delivery(key: "a"), from: "pixel")
        XCTAssertEqual(host.running.count, 2)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(live.items.map(\.update.key), ["a"])
        XCTAssertEqual(host.running.count, 1)
        XCTAssertEqual(announced.count, 2)
    }

    func testTwoPhonesMayUseTheSameKey() async throws {
        let live = service(host: host)
        live.received(delivery("one"), from: "pixel")
        live.received(delivery("two"), from: "other")
        try await settle()
        live.ended("k", from: "pixel")
        XCTAssertEqual(host.running.values.map(\.title), ["two"])
    }

    func testTheSwitchAndTheAppListDecide() async throws {
        let live = service(host: host)
        var off: Set<String> = ["com.food"]
        live.isAppEnabled = { !off.contains($0) }
        live.received(delivery(), from: "pixel")
        try await settle()
        XCTAssertTrue(host.running.isEmpty)
        XCTAssertTrue(live.listed.isEmpty)
        XCTAssertTrue(announced.isEmpty)
        off = []
        live.settingsChanged()
        try await settle()
        XCTAssertEqual(host.running.count, 1)
        defaults.set(false, forKey: PhoneLiveUpdates.enabledKey)
        live.settingsChanged()
        XCTAssertTrue(host.running.isEmpty)
        XCTAssertTrue(live.listed.isEmpty)
    }

    // MARK: What the menu bar has room for

    func testTheShortTextComesFirstThenATimerThenThePercentage() {
        let date = Date(timeIntervalSince1970: 1_798_890_000)
        XCTAssertEqual(PhoneActivityState(title: "", text: "", shortText: "4 min", progress: 0.5, timer: date).brief, .text("4 min"))
        XCTAssertEqual(PhoneActivityState(title: "", text: "", progress: 0.5, timer: date, countsDown: true).brief, .timer(date, countsDown: true))
        XCTAssertEqual(PhoneActivityState(title: "", text: "", progress: 0.5).brief, .percent(0.5))
        XCTAssertEqual(PhoneActivityState(title: "", text: "").brief, .nothing)
    }

    /// "Get ready!" stretched the menu bar over its neighbours and under the notch.
    func testLongWordsGiveWayToThePercentage() {
        XCTAssertEqual(PhoneActivityState(title: "", text: "", shortText: "Przygotuj się", progress: 0.95).brief, .percent(0.95))
        XCTAssertEqual(PhoneActivityState(title: "", text: "", shortText: "12:45 PM", progress: 0.95).brief, .text("12:45 PM"))
        XCTAssertEqual(PhoneActivityState(title: "", text: "", shortText: "Przygotuj się").brief, .text("Przygotuj się"))
    }

    /// Pausing and resuming a stopwatch must not move the time or stretch the menu bar.
    func testARunningTimeIsAsWideAsAPausedOne() {
        func width(_ state: PhoneActivityState) -> CGFloat {
            NSHostingView(rootView: PhoneActivityBrief(state: state).font(.system(size: 13))).fittingSize.width
        }
        for (paused, elapsed) in [("6:29", 389.0), ("12:05", 725), ("1:02:05", 3725)] {
            let running = PhoneActivityState(title: "", text: "", timer: .now.addingTimeInterval(-elapsed))
            XCTAssertEqual(width(running), width(PhoneActivityState(title: "", text: "", shortText: paused)), accuracy: 0.5, paused)
            let counting = PhoneActivityState(title: "", text: "", timer: .now.addingTimeInterval(elapsed + 1), countsDown: true)
            XCTAssertEqual(width(counting), width(running), accuracy: 0.5, paused)
        }
    }

    func testTheWidthChangesWithTheDigits() {
        let start = Date(timeIntervalSince1970: 1_798_890_000)
        func width(_ seconds: Double, down: Bool = false) -> String {
            PhoneActivityState(title: "", text: "", timer: start, countsDown: down, now: start.addingTimeInterval(down ? -seconds : seconds)).timerWidth
        }
        XCTAssertEqual([0, 599, 600, 3600, 36000].map { width($0) }, ["0:00", "0:00", "00:00", "0:00:00", "00:00:00"])
        XCTAssertEqual([601, 600, 3].map { width($0, down: true) }, ["00:00", "0:00", "0:00"])
        XCTAssertEqual(PhoneActivityState.nextWidthChange(timer: start, countsDown: false, after: start), start.addingTimeInterval(600))
        XCTAssertEqual(PhoneActivityState.nextWidthChange(timer: start, countsDown: true, after: start.addingTimeInterval(-700)), start.addingTimeInterval(-600))
        XCTAssertNil(PhoneActivityState.nextWidthChange(timer: start, countsDown: true, after: start))
    }

    func testARunningTimeIsSentAgainWhenItGetsADigit() async throws {
        let live = service(host: host)
        let start = Date.now.addingTimeInterval(-599.3)
        live.received(LiveUpdate(key: "k", packageName: "com.clock", appName: "Clock", title: "Stopwatch", text: "",
                                 timerAt: Int64(start.timeIntervalSince1970 * 1000)), from: "pixel")
        try await settle()
        XCTAssertEqual(host.updates, 0)
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(host.updates, 1)
    }

    /// The system takes 4 KB for all of it.
    func testEvenLongCyrillicTextsFit() throws {
        let long = String(repeating: "Щ", count: 5000)
        let state = PhoneActivityState(title: long, text: long, shortText: long, progress: 1, timer: .now)
        XCTAssertLessThan(try JSONEncoder().encode(state).count, 1500)
    }

    func testAnIconStaysInItsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try PhoneAppIcon.save(Data([1]), package: "../outside", in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        try PhoneAppIcon.save(Data([1]), package: "com.food", in: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("com.food.png").path))
    }
}
