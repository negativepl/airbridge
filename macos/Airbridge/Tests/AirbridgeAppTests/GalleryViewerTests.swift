import XCTest
@testable import AirbridgeApp

/// What the gallery draws on its first frame after a photo is opened.
@MainActor
final class GalleryViewerTests: XCTestCase {
    func testPhotoFromHomeIsAtRestAtOnce() {
        let viewer = GalleryViewer()
        viewer.show("1")
        XCTAssertEqual(viewer.photo, "1")
        XCTAssertFalse(viewer.zooms)
        XCTAssertTrue(viewer.chrome, "the title and toolbar are the photo's from the first frame")
        XCTAssertFalse(viewer.landed)
    }

    func testPhotoFromHomeReplacesTheOneLeftOpen() {
        let viewer = GalleryViewer()
        viewer.zoom(into: "1")
        viewer.chrome = true
        let first = viewer.opening
        viewer.show("2")
        XCTAssertEqual(viewer.photo, "2")
        XCTAssertFalse(viewer.zooms)
        XCTAssertNotEqual(viewer.opening, first, "a viewer of its own, not the previous photo's")
    }

    func testPhotoFromTheGridZoomsAndKeepsTheGridsToolbarUntilAtRest() {
        let viewer = GalleryViewer()
        viewer.zoom(into: "1")
        XCTAssertTrue(viewer.zooms)
        XCTAssertFalse(viewer.chrome)
        XCTAssertFalse(viewer.landed)
    }

    func testSteppingStaysInTheSameViewer() {
        let viewer = GalleryViewer()
        viewer.step(to: "0")
        XCTAssertNil(viewer.photo)
        viewer.show("1")
        let opening = viewer.opening
        viewer.step(to: "2")
        XCTAssertEqual(viewer.photo, "2")
        XCTAssertEqual(viewer.opening, opening)
    }

    func testClosingGivesTheGridBack() {
        let viewer = GalleryViewer()
        viewer.show("1")
        viewer.close()
        XCTAssertNil(viewer.photo)
        XCTAssertFalse(viewer.chrome)
        XCTAssertTrue(viewer.landed)
    }
}
