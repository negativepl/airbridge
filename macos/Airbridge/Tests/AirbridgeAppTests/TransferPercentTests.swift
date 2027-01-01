import XCTest
import SwiftUI
@testable import AirbridgeApp

@MainActor
final class TransferPercentTests: XCTestCase {
    /// "100%" broke into two lines in the island, at the very end of a transfer.
    func testStaysOnOneLineAndKeepsItsWidth() {
        for language in ["pl", "en", "de", "fr", "cs"] {
            func size(_ value: Int) -> CGSize {
                // Offered too little room, as in the island's row.
                let view = TransferPercent(value: value).environment(\.locale, Locale(identifier: language))
                return NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 40, height: 200))
            }
            XCTAssertLessThan(size(100).height, 30, "\(language): one line")
            XCTAssertEqual(size(100).width, size(7).width, "\(language): the name beside it does not shift")
        }
    }
}
