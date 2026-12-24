import XCTest
@testable import AirbridgeApp

@MainActor
final class MirrorCodecDefaultTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "MirrorCodecDefaultTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testEveryModeStartsWithHEVC() {
        let service = MirrorService(defaults: defaults)
        for slot in MirrorSlot.allCases {
            XCTAssertTrue(service.quality(slot).useHEVC, "\(slot)")
        }
    }

    /// Versions up to 3.6.0 saved "hevc = false" with any other change, so it
    /// is no choice of codec. The rest of what was saved stays.
    func testSettingsSavedByAnOlderVersionGetHEVCAndKeepTheRest() {
        defaults.set(30, forKey: "mirrorQ.2.fps")
        defaults.set(12_000_000, forKey: "mirrorQ.2.bitrate")
        defaults.set(false, forKey: "mirrorQ.2.auto")
        defaults.set(1.4, forKey: "mirrorQ.2.scale")
        defaults.set(false, forKey: "mirrorQ.2.hevc")

        let q = MirrorService(defaults: defaults).quality(.reverseVirtual)

        XCTAssertEqual(q, MirrorQuality(fps: 30, bitrateBps: 12_000_000, bitrateAuto: false,
                                        resolutionScale: 1.4, useHEVC: true))
    }

    func testTurningHEVCOffIsRememberedForThatModeOnly() {
        let service = MirrorService(defaults: defaults)
        var q = service.quality(.forward)
        q.useHEVC = false
        service.setQuality(.forward, q)

        let next = MirrorService(defaults: defaults)
        XCTAssertFalse(next.quality(.forward).useHEVC)
        XCTAssertTrue(next.quality(.reverseMirror).useHEVC)
        XCTAssertTrue(next.quality(.reverseVirtual).useHEVC)
    }
}
