import XCTest
@testable import Protocol

final class ChargeTimeTests: XCTestCase {
    func testHoursAndMinutesEN() {
        XCTAssertEqual(formatChargeTime(80 * 60_000), "1 hr 20 min")
    }
    func testMinutesOnlyEN() {
        XCTAssertEqual(formatChargeTime(45 * 60_000), "45 min")
    }
    func testWholeHoursEN() {
        XCTAssertEqual(formatChargeTime(2 * 3_600_000), "2 hr")
    }
}
