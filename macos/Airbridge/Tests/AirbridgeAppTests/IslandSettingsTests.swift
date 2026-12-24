import XCTest
@testable import AirbridgeApp

@MainActor
final class IslandSettingsTests: XCTestCase {
    private let suite = "IslandSettingsTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testNothingStoredIsTheIslandAsDesigned() {
        let settings = IslandSettings(defaults: defaults)
        XCTAssertEqual(settings.width, 360)
        XCTAssertEqual(settings.background, .glass)
        XCTAssertEqual(settings.background.bottomVeil, 0.18)
        XCTAssertEqual(settings.displayTime, 5)
        XCTAssertTrue(settings.isDefault)
    }

    func testChangesAreKept() {
        let settings = IslandSettings(defaults: defaults)
        settings.width = 450
        settings.background = .black
        settings.displayTime = 10
        let next = IslandSettings(defaults: defaults)
        XCTAssertEqual(next.width, 450)
        XCTAssertEqual(next.background, .black)
        XCTAssertEqual(next.displayTime, 10)
        XCTAssertFalse(next.isDefault)
    }

    func testStoredValuesOutsideTheLimitsAreIgnored() {
        defaults.set(5000.0, forKey: "islandMaxWidth")
        defaults.set("plaid", forKey: "islandBackground")
        defaults.set(0.0, forKey: "islandDisplayTime")
        XCTAssertTrue(IslandSettings(defaults: defaults).isDefault)
    }

    func testResetLeavesNothingStored() {
        let settings = IslandSettings(defaults: defaults)
        settings.width = 500
        settings.reset()
        XCTAssertTrue(settings.isDefault)
        XCTAssertNil(defaults.object(forKey: "islandMaxWidth"))
    }

    func testEveryPreviewShowsSomethingButTheShelfWhichOpensItself() {
        for scenario in IslandPreview.allCases {
            XCTAssertEqual(scenario.steps().isEmpty, scenario == .shelf, scenario.rawValue)
        }
    }

    func testTheVeilHasNoEdge() {
        // Slope and curvature are zero where the fade meets the black and the bottom.
        let d = 0.001
        for end in [0.0, 1.0] {
            let inside = end == 0 ? d : 1 - d
            XCTAssertEqual((IslandVeil.ease(inside) - IslandVeil.ease(end)) / d, 0, accuracy: 0.001)
        }
        let stops = IslandVeil.stops(solid: 0.2, bottom: 0.18)
        XCTAssertEqual(stops.last?.location ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
    }

    func testATransferPreviewEndsWithItsResult() {
        guard case .complete(_, let sent)? = IslandPreview.sending.steps().last?.state,
              case .complete(_, let received)? = IslandPreview.received.steps().last?.state else { return XCTFail() }
        XCTAssertFalse(sent)
        XCTAssertTrue(received)
    }
}
