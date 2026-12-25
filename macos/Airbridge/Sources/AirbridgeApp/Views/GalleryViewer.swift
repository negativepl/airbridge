import Observation

/// The photo open in the gallery. Kept by the main window rather than the
/// gallery, so a photo clicked on Home is set before the tab changes and the
/// gallery's first frame already shows it. Set from inside the gallery, that
/// frame still showed the grid, or the photo left open earlier.
@Observable
@MainActor
final class GalleryViewer {
    /// The photo shown over the grid. Not a NavigationStack push: the zoom
    /// out of the tile (`navigationTransition(.zoom)`) is iOS-only, so the
    /// viewer is a layer over the grid that zooms from the tile's frame.
    private(set) var photo: String?
    /// The title and toolbar are the open photo's. Switched by the viewer once
    /// the photo is at rest, in both directions: the AppKit toolbar rebuild
    /// (~160-205 ms of main thread) must never land on a moving photo.
    var chrome = false
    /// The photo is on its way back to the grid.
    private(set) var leaving = false
    /// The photo has landed on its tile (near the end of the zoom back), so
    /// its selection outline shows; never over the photo still in flight.
    private(set) var landed = true
    /// The photo zooms out of its tile; otherwise it is there at once.
    private(set) var zooms = false
    /// Counts openings. Each one gets a viewer of its own, so nothing of the
    /// previous photo (its image, a zoom, a flight under way) reaches the next.
    private(set) var opening = 0

    /// Opens a photo out of its tile in the grid.
    func zoom(into id: String) {
        open(id, zooms: true)
    }

    /// Opens a photo from another page: in place on the gallery's first frame.
    func show(_ id: String) {
        open(id, zooms: false)
    }

    private func open(_ id: String, zooms: Bool) {
        self.zooms = zooms
        photo = id
        chrome = !zooms
        landed = false
        leaving = false
        opening += 1
    }

    /// Another photo in the same viewer.
    func step(to id: String) {
        guard photo != nil else { return }
        photo = id
    }

    /// The photo sets off for its tile (or starts to fade).
    func leave() {
        leaving = true
    }

    /// Back at the tile: the grid shows the photo again. The title and toolbar
    /// follow on their own (see `chrome`).
    func land() {
        photo = nil
        landed = true
    }

    /// Back to the grid at once, without the zoom.
    func close() {
        land()
        chrome = false
    }
}
