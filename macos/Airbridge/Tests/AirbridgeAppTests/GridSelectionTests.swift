import XCTest
@testable import AirbridgeApp

/// Selecting in a grid works as in the Finder.
final class GridSelectionTests: XCTestCase {
    private let order = (1...9).map(String.init)

    func testClickTakesOnePhotoOnly() {
        var selection = GridSelection()
        selection.toggle("1")
        selection.toggle("2")
        selection.select("5")
        XCTAssertEqual(selection.ids, ["5"])
        XCTAssertEqual(selection.single, "5")
    }

    func testCommandClickAddsAndRemoves() {
        var selection = GridSelection()
        selection.select("1")
        selection.toggle("4")
        XCTAssertEqual(selection.ids, ["1", "4"])
        XCTAssertNil(selection.single)
        selection.toggle("1")
        XCTAssertEqual(selection.ids, ["4"])
    }

    func testShiftClickTakesEverythingInBetweenBothWays() {
        var selection = GridSelection()
        selection.select("4")
        selection.extend(to: "6", in: order)
        XCTAssertEqual(selection.ids, ["4", "5", "6"])
        selection.extend(to: "2", in: order)
        XCTAssertEqual(selection.ids, ["2", "3", "4"], "from the same photo, not on top of the last range")
    }

    func testShiftClickKeepsWhatWasPickedElsewhere() {
        var selection = GridSelection()
        selection.select("1")
        selection.toggle("5")
        selection.extend(to: "7", in: order)
        XCTAssertEqual(selection.ids, ["1", "5", "6", "7"])
    }

    func testShiftClickWithNothingSelectedTakesThePhoto() {
        var selection = GridSelection()
        selection.extend(to: "3", in: order)
        XCTAssertEqual(selection.ids, ["3"])
    }

    func testPhotosNoLongerListedAreForgotten() {
        var selection = GridSelection()
        selection.selectAll(order)
        selection.keep(["2", "3"])
        XCTAssertEqual(selection.ids, ["2", "3"])
        selection.extend(to: "3", in: ["2", "3"])
        XCTAssertEqual(selection.ids, ["3"], "the ⇧-click's starting photo is gone")
    }

    // Four columns: 1 2 3 4 / 5 6 7 8 / 9
    func testArrowsWalkTheGrid() {
        var selection = GridSelection()
        XCTAssertEqual(selection.move(.down, columns: 4, in: order, extending: false), "1", "nothing selected: the first item")
        XCTAssertEqual(selection.move(.right, columns: 4, in: order, extending: false), "2")
        XCTAssertEqual(selection.move(.down, columns: 4, in: order, extending: false), "6")
        XCTAssertEqual(selection.move(.down, columns: 4, in: order, extending: false), "9", "the last row is not full")
        XCTAssertEqual(selection.move(.up, columns: 4, in: order, extending: false), "5")
        XCTAssertEqual(selection.move(.left, columns: 4, in: order, extending: false), "4", "on to the end of the row above")
        XCTAssertEqual(selection.ids, ["4"])
    }

    func testArrowsStopAtTheEdges() {
        var selection = GridSelection()
        selection.select("2")
        XCTAssertNil(selection.move(.up, columns: 4, in: order, extending: false))
        selection.select("9")
        XCTAssertNil(selection.move(.right, columns: 4, in: order, extending: false))
        XCTAssertNil(selection.move(.down, columns: 4, in: order, extending: false))
        XCTAssertEqual(selection.ids, ["9"])
        XCTAssertNil(selection.move(.down, columns: 4, in: [], extending: false))
    }

    func testShiftArrowsGrowAndShrinkTheRange() {
        var selection = GridSelection()
        selection.select("2")
        _ = selection.move(.down, columns: 4, in: order, extending: true)
        XCTAssertEqual(selection.ids, ["2", "3", "4", "5", "6"])
        _ = selection.move(.left, columns: 4, in: order, extending: true)
        XCTAssertEqual(selection.ids, ["2", "3", "4", "5"])
        _ = selection.move(.right, columns: 4, in: order, extending: false)
        XCTAssertEqual(selection.ids, ["6"], "without ⇧ on from where the range ended")
    }

    func testArrowsAfterTheItemIsGoneStartOver() {
        var selection = GridSelection()
        selection.select("3")
        XCTAssertEqual(selection.move(.right, columns: 4, in: ["1", "2"], extending: false), "1")
    }

    func testChoiceMadeInTheListGoesOnInTheGrid() {
        var selection = GridSelection()
        selection.replace(with: ["5"])
        XCTAssertEqual(selection.move(.right, columns: 4, in: order, extending: false), "6")
    }
}
