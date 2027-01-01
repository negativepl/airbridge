import SwiftUI
import Protocol
import VisionKit

/// The phone's photos, laid out like Photos on the Mac: one dense square grid,
/// and a photo that zooms out of its tile into the window with its actions in
/// the toolbar and its details in an inspector.
struct GalleryView: View {
    let galleryService: GalleryService
    let connectionService: ConnectionService

    /// The open photo, shared with the main window (see GalleryViewer).
    let viewer: GalleryViewer
    /// What the open photo's toolbar buttons do; the viewer fills it in.
    @State private var viewerActions = ViewerActions()
    /// The Info inspector belongs to the gallery, not to the open photo: only
    /// the user shows or hides it (⌘I), as the Finder's preview pane, and
    /// opening or closing a photo never moves it. Presented by the main
    /// window (see GalleryInspector).
    let inspector: GalleryInspector
    @State private var selection = GridSelection()
    @FocusState private var gridFocused: Bool
    /// "11.06–09.09.2025": the dates of the photos in view, under the title.
    @State private var visibleRange = ""
    /// Where the scroll is, written on every scrolled frame. A plain reference
    /// (not observed) so scrolling never re-renders the gallery; read when a
    /// zoom or a close needs it.
    @State private var scrollProbe = ScrollProbe()
    @State private var photosPendingDeletion: [GalleryPhotoMeta] = []
    /// Scroll the grid to a photo (a fresh value each time, so a repeat counts).
    @State private var scrollRequest: ScrollRequest?
    /// Zoom level as a column count, like Photos: resizing the window scales
    /// the tiles and never reflows the grid (a minimum tile size changed the
    /// column count as the window moved, and every row jumped).
    @AppStorage("gallery.columns") private var savedColumns: Int = 5
    /// What the grid draws. An @AppStorage write reaches the view outside the
    /// animation transaction, so the zoom never animated while the grid read
    /// the stored value directly.
    @State private var columns: Int = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let columnRange = 2...9   // as Photos
    /// The toolbar's symbols replace between the grid's and the photo's.
    private static let chromeMorph = Animation.smooth(duration: 0.3)

    var body: some View {
        ZStack {
            content
                .allowsHitTesting(viewer.photo == nil)
                .accessibilityHidden(viewer.photo != nil)
            if let photo = openPhotoMeta {
                let id = photo.id, opening = viewer.opening
                PhotoViewer(
                    photo: photo,
                    galleryService: galleryService,
                    area: scrollProbe.viewerArea,
                    zooms: viewer.zooms,
                    reduceMotion: reduceMotion,
                    // Only a tile on screen: tileFrames keeps stale frames of tiles scrolled away.
                    sourceFrame: { [scrollProbe] id in
                        scrollProbe.visibleIDs.contains(id) ? scrollProbe.tileFrames[id] : nil
                    },
                    onStep: { step(from: id, by: $0) },
                    prepareClose: { id in
                        // The tile is off screen: bring it in with the smallest
                        // scroll, so the grid stays where the user left it.
                        selection.select(id)
                        scrollRequest = ScrollRequest(id: id, anchor: nil)
                    },
                    actions: viewerActions,
                    onChrome: { on in
                        guard opening == viewer.opening else { return }
                        withAnimation(Self.chromeMorph) { viewer.chrome = on }
                    },
                    onClosing: {
                        guard opening == viewer.opening else { return }
                        viewer.leave()
                    },
                    // At rest on the tile: the viewer goes, the tile and its
                    // outline show, and the grid's chrome returns, in one still frame.
                    onClosed: {
                        guard opening == viewer.opening else { return }
                        viewer.land()
                        withAnimation(Self.chromeMorph) { viewer.chrome = false }
                        gridFocused = true
                    }
                )
                .id(opening)
                .zIndex(1)
            }
        }
        // Edit ▸ Delete and ⌫, in the grid and over a photo; ⌘⌫ too, as the
        // Finder (the toolbar button's own shortcut does not reach it).
        .onDeleteCommand(perform: deleteCommand)
        .onCommand(#selector(NSResponder.deleteToBeginningOfLine(_:)), perform: deleteCommand)
        // The viewer's area, so a new viewer knows it on its first frame.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [scrollProbe] in
            scrollProbe.viewerArea = $0
        }
        .onChange(of: infoPhotos, initial: true) { _, photos in
            inspector.photos = photos
        }
        // Deleted, or gone from the phone. While the listing is fetched afresh
        // it is empty and says nothing about what was selected.
        .onChange(of: galleryService.photos) { _, photos in
            if !photos.isEmpty || !galleryService.isLoading { selection.keep(Set(photos.map(\.id))) }
        }
        // Opened from Home: under the photo, unseen, the grid goes to its tile,
        // so closing it finds the tile there. Also on the gallery's first showing.
        .onChange(of: viewer.opening, initial: true) {
            guard let id = viewer.photo, !viewer.zooms else { return }
            selection.select(id)
            scrollRequest = ScrollRequest(id: id, anchor: nil)
        }
        // The open photo left the listing (deleted on the phone): without its
        // viewer the grid must take clicks again.
        .onChange(of: viewer.photo != nil && openPhotoMeta == nil, initial: true) { _, isGone in
            if isGone { viewer.close() }
        }
        // A page asked for while another request was on its way was not sent.
        .onChange(of: galleryService.isLoading) { _, isLoading in
            guard !isLoading, !galleryService.loadFailed, let last = scrollProbe.visibleIDs.last,
                  let photo = galleryService.photos.first(where: { $0.id == last }) else { return }
            prefetchIfNear(photo)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
            switch note.object as? String {
            case "gallery-open":
                if viewer.photo == nil,
                   let id = scrollProbe.visibleIDs.dropFirst(min(6, max(scrollProbe.visibleIDs.count - 1, 0))).first {
                    open(id)
                }
            case "gallery-info": toggleInfo()
            case "gallery-info-on": inspector.shown = true
            case "gallery-info-off": inspector.shown = false
            case "gallery-next": if let id = viewer.photo { step(from: id, by: 1) }
            case let action? where action.hasPrefix("gallery-select-"):
                selection.select(String(action.dropFirst("gallery-select-".count)))
            // "gallery-click-<place in the grid>-<count>-<shift|command|none>": a real click on the tile.
            case let action? where action.hasPrefix("gallery-click-"):
                let parts = action.dropFirst("gallery-click-".count).split(separator: "-").map(String.init)
                guard parts.count == 3, let n = Int(parts[0]), let clicks = Int(parts[1]),
                      galleryService.photos.indices.contains(n),
                      let frame = scrollProbe.tileFrames[galleryService.photos[n].id] else { return }
                DebugSnapshot.click(CGPoint(x: frame.midX, y: frame.midY), count: clicks,
                                    modifiers: parts[2] == "shift" ? .shift : parts[2] == "command" ? .command : [])
            default: break
            }
        }
        #endif
        .onAppear {
            columns = min(max(savedColumns, Self.columnRange.lowerBound), Self.columnRange.upperBound)
            if connectionService.isConnected && galleryService.photos.isEmpty {
                galleryService.loadPhotos()
            }
        }
        .onChange(of: connectionService.isConnected) { _, connected in
            if connected && galleryService.photos.isEmpty {
                galleryService.loadPhotos()
            }
        }
        .onChange(of: connectionService.activeDeviceId) { _, _ in
            // Another phone, or the same one connected again. The service has
            // dropped the old listing and the main window closed the photo;
            // neither is repeated here, as this may run only once the gallery
            // is on screen again, with a photo just opened from Home.
            selection.clear()
            // Its answer would go to the phone now active.
            photosPendingDeletion = []
            if connectionService.isConnected, !galleryService.isCurrent { galleryService.refreshNewest() }
        }
        .alert(
            deletionTitle,
            isPresented: Binding(get: { !photosPendingDeletion.isEmpty }, set: { if !$0 { photosPendingDeletion = [] } }),
            presenting: photosPendingDeletion
        ) { doomed in
            Button("Delete", role: .destructive) {
                // Deleting the open photo shows its neighbour, as Photos does;
                // the last one left closes the viewer.
                if let open = viewer.photo, doomed.contains(where: { $0.id == open }) {
                    // Past those already on their way out.
                    let photos = galleryService.photos.filter { $0.id == open || !galleryService.deletingPhotos.contains($0.id) }
                    if let i = photos.firstIndex(where: { $0.id == open }) {
                        let neighbour = photos.indices.contains(i + 1) ? photos[i + 1] : (i > 0 ? photos[i - 1] : nil)
                        if let neighbour {
                            selection.select(neighbour.id)
                            viewer.step(to: neighbour.id)
                        } else {
                            viewer.close()
                        }
                    }
                }
                galleryService.deletePhotos(doomed.map(\.id))
                selection.keep(Set(selectableIDs))
                photosPendingDeletion = []
            }
            Button("Cancel", role: .cancel) { photosPendingDeletion = [] }
        } message: { doomed in
            Text(doomed.count > 1
                 ? String(localized: "The photos will be removed from the phone's library. This cannot be undone.")
                 : String(localized: "The photo will be removed from the phone's library. This cannot be undone."))
        }
        .alert(
            failureTitle,
            isPresented: Binding(get: { galleryService.deletionFailure != nil }, set: { if !$0 { galleryService.deletionFailure = nil } }),
            presenting: galleryService.deletionFailure
        ) { _ in
            Button("OK") { galleryService.deletionFailure = nil }
        } message: { failure in
            Text(failure.declined
                 ? String(localized: "The deletion was declined on the phone.")
                 : failure.count > 1
                 ? String(localized: "The phone could not delete these photos.")
                 : String(localized: "The phone could not delete this photo."))
        }
        .alert(
            String(localized: "Could Not Open the File"),
            isPresented: Binding(get: { galleryService.openInPreviewFailed }, set: { galleryService.openInPreviewFailed = $0 })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The file could not be fetched from the phone for preview.")
        }
    }

    private var deletionTitle: String {
        guard let first = photosPendingDeletion.first else { return "" }
        if photosPendingDeletion.count > 1 {
            return String(localized: "Delete \(photosPendingDeletion.count) photos from the phone?")
        }
        return String(localized: "Delete \"\(first.filename)\" from the phone?")
    }

    private var failureTitle: String {
        let count = galleryService.deletionFailure?.count ?? 1
        return count > 1
            ? String(localized: "Could Not Delete \(count) Photos")
            : String(localized: "Could Not Delete Photo")
    }

    @ViewBuilder
    private var content: some View {
        if !connectionService.isConnected {
            ContentUnavailableView {
                Label("Not Connected", systemImage: "wifi.slash")
            } description: {
                Text("Connect to your phone to browse photos.")
            }
        } else if galleryService.photos.isEmpty && galleryService.isLoading {
            ProgressView(String(localized: "Loading Photos…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if galleryService.photos.isEmpty && galleryService.loadFailed {
            ContentUnavailableView {
                Label("Could Not Load Photos",
                      systemImage: "exclamationmark.triangle")
            } description: {
                Text("The phone did not respond. Please try again.")
            } actions: {
                Button("Try Again") { galleryService.clearAndReload() }
            }
        } else if galleryService.photos.isEmpty {
            ContentUnavailableView("No Photos",
                                   systemImage: "photo.on.rectangle",
                                   description: Text("There are no photos on the phone."))
        } else {
            grid
        }
    }

    // MARK: - Grid

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns),
                    alignment: .leading,
                    spacing: 2
                ) {
                    ForEach(galleryService.photos) { photo in
                        GalleryTile(photo: photo, galleryService: galleryService,
                                    isSelected: selection.contains(photo.id) && (viewer.photo != photo.id || viewer.landed),
                                    isOpen: viewer.photo == photo.id,
                                    isDeleting: galleryService.deletingPhotos.contains(photo.id), probe: scrollProbe)
                            .onTapGesture { click(photo.id) }
                            .accessibilityAction { selection.select(photo.id) }
                            .accessibilityAction(named: Text("Open")) { open(photo.id) }
                            .contextMenu { contextMenu(photo) }
                            .onAppear { prefetchIfNear(photo) }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 2)

                // Fixed-height footer: the spinner only fades, so the content
                // height doesn't change under the scroll's rubber band (which
                // shook the grid at the bottom).
                ProgressView()
                    .controlSize(.small)
                    .opacity(galleryService.isLoading ? 1 : 0)
                    .frame(height: 44)
            }
            .contentShape(Rectangle())
            .onTapGesture { selection.clear() }
            // One continuous grid, as Photos' library: the dates of the photos in
            // view go under the title instead of day headers splitting the grid.
            .onScrollTargetVisibilityChange(idType: String.self) { visibleIDs in
                scrollProbe.visibleIDs = visibleIDs
                if let first = visibleIDs.first { preloadThumbnails(around: first, screens: 2, visible: visibleIDs.count) }
                scrollProbe.centerPhoto = visibleIDs.isEmpty ? nil : visibleIDs[visibleIDs.count / 2]
                let range = dateRange(of: visibleIDs)
                if range != visibleRange { visibleRange = range }
            }
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                proxy.scrollTo(request.id, anchor: request.anchor)
            }
            // The photos blur under the title and buttons as the icons do in a
            // Finder window. Left to itself, macOS draws a weaker strip here
            // that dark photos show through, until the Info column is shown.
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollEdgeEffectHidden(hidesHeaderBackground, for: .top)
        }
        // Open photo: "28 czerwca 2025 o 17:11:27" over "23 z 147", as Photos.
        .navigationTitle(viewerTitle ?? String(localized: "Gallery"))
        // The system's background over the grid: hiding it takes the edge
        // effect away too, and the title lay on bare photos. An open photo has
        // plain window background up there, where toggling the Info column
        // left a lighter band.
        .toolbarBackgroundVisibility(hidesHeaderBackground ? .hidden : .automatic, for: .windowToolbar)
        .navigationSubtitle(showsViewerChrome ? (openPhotoPosition ?? visibleRange) : gridSubtitle)
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .onAppear { if viewer.photo == nil { gridFocused = true } }
        .onArrowKeys { direction, extending in
            guard let id = selection.move(direction, columns: columns, in: selectableIDs, extending: extending) else { return }
            scrollRequest = ScrollRequest(id: id, anchor: nil)
        }
        .onKeyPress(.return) {
            guard let id = selection.single else { return .ignored }
            open(id)
            return .handled
        }
        .onKeyPress(.escape) {
            guard selection.count > 0 else { return .ignored }
            selection.clear()
            return .handled
        }
        .onCommand(#selector(NSResponder.selectAll(_:))) { selection.selectAll(selectableIDs) }
        .toolbar { toolbar }
    }

    private func click(_ id: String) {
        gridFocused = true
        let event = NSApp.currentEvent
        let modifiers = event?.modifierFlags ?? []
        selection.click(id, modifiers: modifiers, in: selectableIDs)
        if modifiers.isDisjoint(with: [.shift, .command]) {
            // Ask for the large image on the first click: a double-click then
            // usually opens it already sharp.
            galleryService.requestPreview(photoId: id)
            // Double-click opens, like Photos; reading the click count keeps
            // the single click instant.
            if event?.clickCount == 2 { open(id) }
        }
    }

    private func deleteCommand() {
        if viewer.photo == nil {
            photosPendingDeletion = selectedPhotos
        } else if showsViewerChrome, !viewer.leaving, let photo = openPhotoMeta {
            photosPendingDeletion = [photo]
        }
    }

    /// In the grid's order.
    private var selectedPhotos: [GalleryPhotoMeta] {
        galleryService.photos.filter { selection.contains($0.id) }
    }

    /// In the grid's order, without those on their way out.
    private var selectableIDs: [String] {
        galleryService.photos.map(\.id).filter { !galleryService.deletingPhotos.contains($0) }
    }

    /// How many are selected or being deleted, else the dates in view.
    private var gridSubtitle: String {
        if selection.count > 1 { return String(localized: "\(selection.count) photos selected") }
        return deletionStatus ?? visibleRange
    }

    private var deletionStatus: String? {
        let count = galleryService.deletingPhotos.count
        return count > 0 ? String(localized: "Deleting \(count) photos…") : nil
    }

    private func toggleInfo() {
        inspector.shown.toggle()
    }

    /// What the inspector describes: the open photo, else the selected ones.
    private var infoPhotos: [GalleryPhotoMeta] {
        if viewer.photo != nil { return openPhotoMeta.map { [$0] } ?? [] }
        return selection.count > 0 ? selectedPhotos : []
    }

    /// The viewer's title and toolbar, while its photo still exists.
    private var showsViewerChrome: Bool { viewer.chrome && openPhotoMeta != nil }

    /// Only while the photo is at rest: as it leaves, the grid shows under
    /// the toolbar at once, well before the title and buttons change.
    private var hidesHeaderBackground: Bool { showsViewerChrome && !viewer.leaving }

    /// One toolbar for the grid and the open photo, as Photos keeps one:
    /// the same items in the same places, only their symbols and actions
    /// change (a Blur Replace), so the title never moves and AppKit never
    /// rebuilds the toolbar. Back stays in place, unavailable over the grid,
    /// as the Finder's.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        let isOpen = showsViewerChrome
        // With several photos selected the last button deletes them.
        let deletes = isOpen || selection.count > 1
        // The button that was pressed shows that the deletion is under way.
        let status = deletes ? nil : deletionStatus
        ToolbarItem(placement: .navigation) {
            Button { viewerActions.back() } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .help("Back to photos")
            .disabled(!isOpen)
        }
        // The same buttons in both: a macOS window toolbar swaps a
        // changed set of items in one frame (no Liquid Glass morph, unlike
        // iOS's navigation push), so the items stay and only their symbols change.
        // First what changes the view of the photos, then what is done with
        // the files on the phone, then Info.
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                if isOpen { viewerActions.rotate() } else { zoom(by: -1) }
            } label: {
                ToolbarSymbolLabel(title: isOpen ? String(localized: "Rotate") : String(localized: "Zoom Out"),
                                   symbol: isOpen ? "rotate.left" : "minus.magnifyingglass")
            }
            .keyboardShortcut(isOpen ? "r" : "-", modifiers: .command)
            .disabled(!isOpen && columns >= Self.columnRange.upperBound)
            Button {
                if !isOpen { zoom(by: 1) } else if let photo = openPhotoMeta { galleryService.openInPreview(photo) }
            } label: {
                ToolbarSymbolLabel(title: isOpen ? String(localized: "Open in Preview") : String(localized: "Zoom In"),
                                   symbol: !isOpen ? "plus.magnifyingglass"
                                   : galleryService.openingInPreview != nil ? nil : "arrow.up.forward.app")
            }
            .keyboardShortcut(isOpen ? nil : KeyboardShortcut("+", modifiers: .command))
            .disabled(!isOpen && columns <= Self.columnRange.lowerBound)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            // The open photo, or those selected in the grid.
            Button {
                if isOpen { viewerActions.download() } else { galleryService.downloadPhotos(selectedPhotos.map(\.id)) }
            } label: {
                let isDone = isOpen && viewerActions.downloaded
                ToolbarSymbolLabel(title: isDone ? String(localized: "Downloaded") : String(localized: "Download"),
                                   symbol: isDone ? "checkmark.circle" : "arrow.down.circle")
            }
            .help("Download the original to this Mac")
            .disabled(!isOpen && selection.count == 0)
            Button(role: deletes ? .destructive : nil) {
                // Not disabled meanwhile: that would dim the spinner.
                if status != nil { return }
                if isOpen, let photo = openPhotoMeta { photosPendingDeletion = [photo] }
                else if deletes { photosPendingDeletion = selectedPhotos }
                else { galleryService.clearAndReload() }
            } label: {
                ToolbarSymbolLabel(title: status ?? (deletes ? String(localized: "Delete from Phone") : String(localized: "Refresh")),
                                   symbol: status != nil ? nil : deletes ? "trash" : "arrow.clockwise")
            }
            .keyboardShortcut(deletes ? KeyboardShortcut(.delete, modifiers: .command) : nil)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { InfoButton(action: toggleInfo) }
    }

    @ViewBuilder
    private func contextMenu(_ photo: GalleryPhotoMeta) -> some View {
        // On one of several selected photos the menu is for all of them.
        let many = selection.count > 1 && selection.contains(photo.id)
        if !many {
            Button("Open") { open(photo.id) }
            Button("Open in Preview") { galleryService.openInPreview(photo) }
        }
        Button("Download") { galleryService.downloadPhotos(many ? selectedPhotos.map(\.id) : [photo.id]) }
        Divider()
        Button("Delete from Phone…", role: .destructive) {
            photosPendingDeletion = many ? selectedPhotos : [photo]
        }
    }

    /// Asks for the next page while there are still ~40 photos to go, so it
    /// usually lands before the scroll reaches the bottom.
    private func prefetchIfNear(_ photo: GalleryPhotoMeta) {
        let photos = galleryService.photos
        guard let i = photos.lastIndex(where: { $0.id == photo.id }), i >= photos.count - 40 else { return }
        galleryService.loadNextPage()
    }

    /// The viewer zooms itself out of the tile (see PhotoViewer).
    private func open(_ id: String) {
        selection.select(id)
        viewer.zoom(into: id)
    }

    /// The open photo's date while the viewer's title is up, or its name
    /// when the phone reported no date.
    private var viewerTitle: String? {
        guard showsViewerChrome, let photo = openPhotoMeta else { return nil }
        return photo.takenDate?.formatted(date: .long, time: .standard) ?? photo.filename
    }

    /// "23 z 147": the open photo's place in the phone's library.
    private var openPhotoPosition: String? {
        guard let id = viewer.photo, let index = galleryService.photos.firstIndex(where: { $0.id == id }) else { return nil }
        let total = max(galleryService.totalCount, galleryService.photos.count)
        return String(localized: "\(index + 1) of \(total)")
    }

    private var openPhotoMeta: GalleryPhotoMeta? {
        guard let id = viewer.photo else { return nil }
        return galleryService.photos.first { $0.id == id }
    }


    /// Previous/next photo in the viewer; loads the next page at the end.
    private func step(from id: String, by delta: Int) {
        let photos = galleryService.photos
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return }
        let j = i + delta
        if j >= photos.count - 3 { galleryService.loadNextPage() }
        guard photos.indices.contains(j) else { return }
        selection.select(photos[j].id)
        viewer.step(to: photos[j].id)
        // Behind the backdrop, not seen: Esc then always finds the tile on
        // screen and the photo flies back on the next frame, without a scroll.
        scrollRequest = ScrollRequest(id: photos[j].id, anchor: nil)
        if photos.indices.contains(j + delta) { galleryService.requestPreview(photoId: photos[j + delta].id) }
    }

    /// Zooming in shows fewer, larger tiles.
    /// Cross-zoom between the two layouts (see the grid); the scroll position
    /// keeps the photo at the centre where it was.
    /// Zoom switches the layout at once, keeping the photo in the middle in the
    /// middle. Not animated: it is repeated often and bound to ⌘+/⌘−, and every
    /// animated variant of a lazy grid relayout misdrew tiles (2026-10-10).
    private func zoom(by direction: Int) {
        let next = min(max(columns - direction, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        guard next != columns else { return }
        let pivot = scrollProbe.centerPhoto
        if let pivot {
            let ratio = CGFloat(columns) / CGFloat(next)
            let visibleNext = Int((CGFloat(max(scrollProbe.visibleIDs.count, 1)) / (ratio * ratio)).rounded(.up))
            preloadThumbnails(around: pivot, screens: 1, visible: max(visibleNext, scrollProbe.visibleIDs.count))
        }
        columns = next
        if let pivot { scrollRequest = ScrollRequest(id: pivot) }
        savedColumns = next
    }

    /// Requests the thumbnails `screens` screenfuls before and after a photo,
    /// so tiles are filled before they scroll (or zoom) into view. Already
    /// loaded or requested ones cost a dictionary lookup.
    private func preloadThumbnails(around id: String, screens: Int, visible: Int) {
        let photos = galleryService.photos
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        let reach = visible * (screens + 1)
        let range = max(0, index - reach)..<min(photos.count, index + reach)
        for photo in photos[range] { galleryService.requestThumbnail(photoId: photo.id) }
    }

    private func dateRange(of ids: [String]) -> String {
        let wanted = Set(ids)
        let dates = galleryService.photos.lazy
            .filter { wanted.contains($0.id) }
            .compactMap(\.takenDate)
        guard let first = dates.min(), let last = dates.max() else { return "" }
        return Self.rangeFormatter.string(from: first, to: last)
    }

    private static let rangeFormatter: DateIntervalFormatter = {
        let f = DateIntervalFormatter()
        f.dateTemplate = "ddMMyyyy"
        return f
    }()
}

/// Square grid tile: the thumbnail fills and is cropped; the selection is the
/// accent outline Photos draws.
private struct GalleryTile: View {
    let photo: GalleryPhotoMeta
    let galleryService: GalleryService
    let isSelected: Bool
    /// The photo is open in the viewer (or zooming in or out of it): its
    /// image is there, not here, and so is the selection outline.
    let isOpen: Bool
    /// Fades at once and takes no clicks; it goes when the phone confirms.
    let isDeleting: Bool
    /// Receives the tile's frame, where the viewer's zoom starts and ends.
    let probe: ScrollProbe

    /// Observed on its own: another photo's thumbnail arriving doesn't redraw
    /// this tile.
    private var thumbnail: Thumbnail { galleryService.thumbnail(for: photo.id) }

    var body: some View {
        // Color.clear sets the square at the column's width; the image fills an
        // overlay and is clipped, so a tile never pushes the grid apart.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if !isOpen {
                    if let image = thumbnail.image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
            }
            .clipped()
            .overlay {
                if isSelected {
                    Rectangle().strokeBorder(.tint, lineWidth: 3)
                }
            }
            .opacity(isDeleting ? 0.3 : 1)
            .animation(.easeOut(duration: 0.2), value: isDeleting)
            .contentShape(Rectangle())
            .allowsHitTesting(!isDeleting)
            .accessibilityElement()
            .accessibilityLabel(photo.spokenName)
            .accessibilityAddTraits(isSelected ? [.isImage, .isSelected] : .isImage)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                probe.tileFrames[photo.id] = frame
            }
            .onAppear {
                if thumbnail.image == nil {
                    galleryService.requestThumbnail(photoId: photo.id)
                }
            }
    }
}

// MARK: - Photo viewer

/// One photo in place of the grid, as Photos opens it: it zooms out of its
/// tile, the date is the title, actions sit in the toolbar and details in an
/// inspector. ←/→ step through the library, Esc zooms back into the grid.
/// ⌘I: shows or hides the Info inspector, in the grid and over a photo.
private struct InfoButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Info", systemImage: "info.circle")
        }
        .keyboardShortcut("i", modifiers: .command)
        .help("Show or hide photo info")
    }
}

extension GalleryPhotoMeta {
    /// What VoiceOver says for the photo.
    var spokenName: String {
        takenDate.map { String(localized: "Photo, \($0.formatted(date: .long, time: .shortened))") } ?? filename
    }

    /// When the photo was taken; nil when the phone reported no date.
    var takenDate: Date? {
        dateTaken > 0 ? Date(timeIntervalSince1970: TimeInterval(dateTaken) / 1000) : nil
    }
}

/// What the gallery's Info inspector shows, shared with the main window,
/// which presents the inspector. Presented from inside the tab, the column
/// slid out but never slid in: on showing it the window drew nothing for
/// ~290 ms and then the whole column in one frame (macOS 27, sidebarAdaptable
/// TabView). Attached to the TabView it slides both ways.
@Observable
@MainActor
final class GalleryInspector {
    var shown: Bool = UserDefaults.standard.bool(forKey: "gallery.showInfo") {
        didSet { UserDefaults.standard.set(shown, forKey: "gallery.showInfo") }
    }
    /// The open photo, else the selected ones.
    var photos: [GalleryPhotoMeta] = []
}

/// The Info inspector: the photo's details as a grouped form, as in Photos.
struct PhotoInfo: View {
    let photos: [GalleryPhotoMeta]

    @ViewBuilder
    var body: some View {
        if photos.count > 1 {
            ContentUnavailableView(String(localized: "\(photos.count) photos selected"), systemImage: "photo.stack",
                                   description: Text(ByteCountFormatter.string(
                                       fromByteCount: photos.reduce(0) { $0 + $1.size }, countStyle: .file)))
        } else if let photo = photos.first {
            PhotoInfoForm(photo: photo)
        } else {
            ContentUnavailableView("No Selection", systemImage: "photo")
        }
    }
}

private struct PhotoInfoForm: View {
    let photo: GalleryPhotoMeta

    var body: some View {
        // A value the phone did not report (0) is left out rather than shown
        // as "0 × 0" or 1 January 1970.
        Form {
            Section {
                // The file name heads the panel on its own, as the title in
                // Photos' Info: one line, shortened in the middle like Finder.
                Text(photo.filename)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(photo.filename)
                    .textSelection(.enabled)
                if let taken = photo.takenDate {
                    LabeledContent("Date",
                                   value: taken.formatted(date: .long, time: .shortened))
                }
            }
            Section {
                if photo.width > 0, photo.height > 0 {
                    LabeledContent("Dimensions", value: "\(photo.width) × \(photo.height)")
                }
                if photo.size > 0 {
                    LabeledContent("Size",
                                   value: ByteCountFormatter.string(fromByteCount: photo.size, countStyle: .file))
                }
                LabeledContent("Format",
                               value: photo.mimeType.replacingOccurrences(of: "image/", with: "").uppercased())
            }
        }
        .formStyle(.grouped)
    }
}

/// The zoom animates one frame, from the tile's square to the fitted photo
/// (and back), with the image aspect-filled and clipped to it, so it starts
/// as the tile's crop and ends as the whole photo. Opening is a spring with a
/// hair of give; closing is faster and never overshoots the tile. The window
/// background fills and clears on its own strong ease-out, ahead of the
/// photo. The title and toolbar change only at rest: their AppKit rebuild
/// blocks the main thread, which drives the spring. Reduce Motion fades in place.
private struct PhotoViewer: View {
    let photo: GalleryPhotoMeta
    let galleryService: GalleryService
    let reduceMotion: Bool
    let sourceFrame: (String) -> CGRect?
    let onStep: (Int) -> Void
    let prepareClose: (String) -> Void
    /// The gallery's toolbar buttons, pointed at this photo.
    let actions: ViewerActions
    let onChrome: (Bool) -> Void
    /// The photo starts its way back to the grid.
    let onClosing: () -> Void
    let onClosed: () -> Void

    /// The zooming image's frame in window coordinates; nil once settled.
    @State private var hero: CGRect?
    /// Opacity of the window background over the grid.
    @State private var backdrop: Double = 0
    /// The viewer's own frame in window coordinates.
    @State private var area: CGRect
    @State private var started = false
    @State private var closing = false
    /// Generation of the current flight. Each move bumps it; a completion of
    /// a retargeted or superseded flight sees a newer one and does nothing.
    @State private var flight = 0
    /// The rect the open flight is heading to, so an unchanged target never
    /// re-issues a transaction (its completion would hand over mid-flight).
    @State private var heading: CGRect?
    /// The preview may be drawn (see `sharp`): it was there when the flight
    /// began, or the photo is at rest.
    @State private var takesPreview: Bool
    /// No tile to return to: the photo fades with the backdrop.
    @State private var heroFades = false

    private static let openSpring = Animation.spring(duration: 0.32, bounce: 0.1)
    private static let closeSpring = Animation.spring(duration: 0.25, bounce: 0)
    private static let backdropIn = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    private static let backdropOut = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    private static let sharpen = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.15)
    private static let reducedFade = Animation.easeOut(duration: 0.15)
    private static let adjust = Animation.spring(duration: 0.25, bounce: 0)
    private static let inset: CGFloat = 16

    /// `zooms`: out of the tile. Otherwise the photo is at rest from the first frame.
    init(photo: GalleryPhotoMeta, galleryService: GalleryService,
         area: CGRect, zooms: Bool, reduceMotion: Bool,
         sourceFrame: @escaping (String) -> CGRect?, onStep: @escaping (Int) -> Void,
         prepareClose: @escaping (String) -> Void,
         actions: ViewerActions, onChrome: @escaping (Bool) -> Void,
         onClosing: @escaping () -> Void, onClosed: @escaping () -> Void) {
        self.photo = photo
        self.galleryService = galleryService
        self.reduceMotion = reduceMotion
        self.sourceFrame = sourceFrame
        self.onStep = onStep
        self.prepareClose = prepareClose
        self.actions = actions
        self.onChrome = onChrome
        self.onClosing = onClosing
        self.onClosed = onClosed
        _area = State(initialValue: area)
        // First frame exactly over the tile. Reduce Motion: no flight, the
        // photo fades in place.
        _hero = State(initialValue: reduceMotion || !zooms ? nil : sourceFrame(photo.id))
        _started = State(initialValue: !zooms)
        _takesPreview = State(initialValue: reduceMotion || !zooms || galleryService.previewImages[photo.id] != nil)
        _backdrop = State(initialValue: zooms ? 0 : 1)
    }

    @State private var rotation: Angle = .zero
    @State private var scale: CGFloat = 1
    @State private var committedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero
    @FocusState private var focused: Bool
    /// The text found in the photo as it is turned now.
    @State private var text: ImageAnalysis?
    @State private var textSelection = PhotoTextSelection()

    /// What the text was looked for in; anything else starts over.
    private struct TextSource: Equatable {
        let photo: String
        let quarterTurns: Int
        let isReady: Bool
    }

    private var textSource: TextSource {
        TextSource(photo: photo.id, quarterTurns: Int((-rotation.degrees / 90).rounded()),
                   isReady: hero == nil && !closing && takesPreview && preview != nil)
    }

    private func findText() async {
        text = nil
        guard textSource.isReady, let preview else { return }
        // Not for photos only passed on the way with the arrow keys.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let found = await PhotoText.analysis(of: preview, quarterTurns: textSource.quarterTurns)
        if !Task.isCancelled { text = found }
    }

    private var preview: NSImage? { galleryService.previewImages[photo.id] }
    private var thumb: NSImage? { galleryService.thumbnail(for: photo.id).image }
    private var image: NSImage? { preview ?? thumb }
    /// The preview as drawn: one that arrives while the photo flies waits for
    /// it to come to rest. Added in flight it is laid out where the flight
    /// ends, and showed as a second photo inside the moving one.
    private var sharp: NSImage? { takesPreview || thumb == nil ? preview : nil }

    /// The photo's proportions: the phone's reported size, unless the preview
    /// disagrees by more than 2% (EXIF-rotated), else the thumbnail's.
    private var aspect: CGFloat? {
        let reported = photo.width > 0 && photo.height > 0 ? CGFloat(photo.width) / CGFloat(photo.height) : nil
        if let s = preview?.size, s.width > 0, s.height > 0 {
            let actual = s.width / s.height
            if let reported, abs(actual / reported - 1) < 0.02 { return reported }
            return actual
        }
        if let reported { return reported }
        if let s = thumb?.size, s.height > 0 { return s.width / s.height }
        return nil
    }

    /// Thumbnail with the preview faded in over it: both aspect-fill the same
    /// frame, so getting sharp never moves or resizes the photo.
    private var picture: some View {
        ZStack {
            if let thumb {
                Image(nsImage: thumb).resizable().interpolation(.high).scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
            if let sharp {
                Image(nsImage: sharp).resizable().interpolation(.high).scaledToFill()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Self.sharpen, value: sharp != nil)
        // Each photo its own: otherwise the one before, already sharp, faded
        // out over the next one in the next one's frame.
        .id(photo.id)
    }

    var body: some View {
        ZStack {
            // Under the toolbar too: otherwise its scroll edge effect keeps
            // showing the blurred grid above the open photo.
            Color(nsColor: .windowBackgroundColor)
                .opacity(backdrop)
                .ignoresSafeArea()
            if let hero, image != nil {
                picture
                    .frame(width: hero.width, height: hero.height)
                    .clipped()
                    // A rotated photo turns home in flight.
                    .rotationEffect(rotation)
                    .opacity(heroFades ? backdrop : 1)
                    .position(x: hero.midX - area.minX, y: hero.midY - area.minY)
                    .allowsHitTesting(false)
            } else {
                // Without a tile to zoom from (or Reduce Motion) the photo fades with the backdrop.
                photoLayer.opacity(backdrop)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            guard frame != area else { return }
            area = frame
            if !started {
                started = true
                zoomIn()
                return
            }
            guard hero != nil else { return }   // the settled photo follows layout itself
            // The Info column or the window changed mid-flight: retarget, keeping speed.
            if closing {
                if let tile = sourceFrame(photo.id) { land(on: tile) }
            } else {
                settle()
            }
        }
        // A preview with other proportions (EXIF) arrived mid-flight.
        .onChange(of: aspect) { _, _ in if hero != nil, started, !closing { settle() } }
        // From the first frame, not after landing.
        .task(id: photo.id) { galleryService.requestPreview(photoId: photo.id, maxSize: 1920) }
        .task(id: textSource) { await findText() }
        // The text goes with the keyboard it had: the photo takes it back.
        // Let go first: a click on the text is not seen here, so the value is
        // still true and setting it again would do nothing.
        .onChange(of: text == nil) { _, isGone in
            guard isGone, !closing else { return }
            focused = false
            DispatchQueue.main.async { if !closing { focused = true } }
        }
        .onAppear { connectActions() }
        .onChange(of: photo.id) { _, _ in connectActions() }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            focused = true
            // The area is known from the gallery: start on the first frame.
            if !started, area != .zero {
                started = true
                zoomIn()
            }
        }
        // Stepping waits while anything flies.
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            // Extends the selected text.
            if press.modifiers.contains(.shift), textSelection.isActive { return .ignored }
            if hero == nil, !closing { onStep(press.key == .leftArrow ? -1 : 1) }
            return .handled
        }
        .onKeyPress(.escape) {
            if textSelection.isActive { textSelection.clear() } else { zoomOut() }
            return .handled
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
            switch note.object as? String {
            case "gallery-close": zoomOut()
            default: break
            }
        }
        #endif
        .onChange(of: photo.id) { _, _ in
            text = nil
            rotation = .zero
            resetZoom(animated: false)
        }
    }

    private var photoLayer: some View {
        Group {
            if let aspect, image != nil {
                // The true-aspect frame, the same rect as fittedFrame(): the
                // hand-over from the hero is seamless even when only the
                // square thumbnail is cached.
                Color.clear
                    .aspectRatio(aspect, contentMode: .fit)
                    .overlay { picture }
                    .clipped()
                    .contentShape(Rectangle())
                    .accessibilityElement()
                    .accessibilityLabel(photo.spokenName)
                    .accessibilityAddTraits(.isImage)
                    .rotationEffect(rotation)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(zoomGesture)
                    .simultaneousGesture(panGesture)
                    .onTapGesture(count: 2) { toggleZoom() }
                    .overlay { textLayer }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Self.inset)
    }

    /// Over the photo as it is zoomed, panned and turned: laid out there, not
    /// transformed with it, so the text is under the pointer where it is seen.
    @ViewBuilder
    private var textLayer: some View {
        if let text {
            GeometryReader { proxy in
                let size = proxy.size
                let isSideways = !textSource.quarterTurns.isMultiple(of: 2)
                PhotoTextOverlay(analysis: text, selection: textSelection, onStep: { onStep($0) }, onExit: { zoomOut() })
                    .frame(width: (isSideways ? size.height : size.width) * scale,
                           height: (isSideways ? size.width : size.height) * scale)
                    .position(x: size.width / 2 + offset.width, y: size.height / 2 + offset.height)
            }
        }
    }

    /// Points the gallery's toolbar buttons at this photo.
    private func connectActions() {
        let id = photo.id
        actions.downloaded = false
        actions.back = { zoomOut() }
        actions.rotate = {
            withAnimation(reduceMotion ? nil : Self.adjust) { rotation -= .degrees(90) }
        }
        actions.download = { [galleryService] in
            galleryService.downloadPhotos([id])
            actions.downloaded = true
        }
    }

    // MARK: - Zoom in and out of the tile

    /// Where the settled photo sits: aspect-fitted inside the padded area,
    /// exactly where photoLayer lays it out, so the hand-over is seamless.
    private func fittedFrame() -> CGRect {
        let bounds = area.insetBy(dx: Self.inset, dy: Self.inset)
        // The photo's own proportions (see `aspect`): the cached thumbnail is
        // a square crop.
        guard let aspect, bounds.width > 0, bounds.height > 0 else { return bounds }
        let size = CGSize(width: aspect, height: 1)
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }

    /// What the user sees now: the fitted photo under the pinch zoom and pan.
    private var visibleRect: CGRect {
        let f = fittedFrame()
        let w = f.width * scale, h = f.height * scale
        return CGRect(x: f.midX - w / 2 + offset.width, y: f.midY - h / 2 + offset.height, width: w, height: h)
    }

    private func zoomIn() {
        guard !closing else { return }
        guard hero != nil else {
            // Reduce Motion, or no tile on screen: fade in place; chrome once the fade is done.
            takesPreview = true
            flight &+= 1
            let gen = flight
            withAnimation(reduceMotion ? Self.reducedFade : Self.backdropIn, completionCriteria: .removed) {
                backdrop = 1
            } completion: {
                if gen == flight, !closing { onChrome(true) }
            }
            return
        }
        withAnimation(Self.backdropIn) { backdrop = 1 }
        settle()
    }

    /// Flies the hero to the fitted frame (open, or a retarget mid-open).
    private func settle() {
        let target = fittedFrame()
        guard target != heading else { return }
        heading = target
        flight &+= 1
        let gen = flight
        var t = Transaction(animation: Self.openSpring)
        // At rest, never in flight: the toolbar rebuild blocks the main thread,
        // which drives this spring (measured: 85 ms freeze, then a pop to 65%).
        t.addAnimationCompletion(criteria: .removed) {
            guard gen == flight, !closing else { return }
            hero = nil
            heading = nil   // hand over to photoLayer: same rect, same picture
            // A frame later, so a waiting preview fades in over that picture.
            DispatchQueue.main.async { if !closing { takesPreview = true } }
            onChrome(true)
        }
        withTransaction(t) { hero = target }
    }

    private func zoomOut() {
        guard !closing else { return }
        closing = true
        onClosing()
        takesPreview = sharp != nil
        flight &+= 1   // an open still in flight never hands over or swaps chrome now
        let id = photo.id
        if reduceMotion {
            if sourceFrame(id) == nil { prepareClose(id) }
            let gen = flight
            withAnimation(Self.reducedFade, completionCriteria: .removed) { backdrop = 0 } completion: {
                if gen == flight { onClosed() }
            }
            return
        }
        withAnimation(Self.backdropOut) { backdrop = 0 }
        if hero != nil, let tile = sourceFrame(id) {
            land(on: tile)   // mid-open: retarget from the current position and speed
            return
        }
        if hero == nil {
            // From the settled photo: start where the user sees it (zoomed, panned, rotated).
            hero = visibleRect
            scale = 1; committedScale = 1; offset = .zero; committedOffset = .zero
        }
        if sourceFrame(id) == nil { prepareClose(id) }
        // One handler's writes land in one pass: the hero must be drawn at
        // visibleRect (and a scrolled tile laid out) before the spring starts. One frame.
        DispatchQueue.main.async { land(on: sourceFrame(id)) }
    }

    /// Flies the hero into its tile; without a tile it shrinks slightly and fades.
    private func land(on tile: CGRect?) {
        flight &+= 1
        let gen = flight
        var t = Transaction(animation: tile == nil ? Self.backdropOut : Self.closeSpring)
        t.addAnimationCompletion(criteria: .removed) { if gen == flight { onClosed() } }
        withTransaction(t) {
            // Nearest upright: -90° turns back 90°, never 270°.
            rotation = .degrees((rotation.degrees / 360).rounded() * 360)
            if let tile {
                hero = tile
            } else if let h = hero {
                heroFades = true
                hero = h.insetBy(dx: h.width * 0.02, dy: h.height * 0.02)
            }
        }
    }

    // MARK: - Zoom and pan

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = max(0.8, min(6, committedScale * value.magnification))
            }
            .onEnded { _ in
                if scale < 1 { resetZoom(animated: true) } else { committedScale = scale }
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(width: committedOffset.width + value.translation.width,
                                height: committedOffset.height + value.translation.height)
            }
            .onEnded { _ in committedOffset = offset }
    }

    private func toggleZoom() {
        if scale > 1 {
            resetZoom(animated: true)
        } else {
            withAnimation(reduceMotion ? nil : Self.adjust) { scale = 2; committedScale = 2 }
        }
    }

    private func resetZoom(animated: Bool) {
        let reset = {
            scale = 1; committedScale = 1
            offset = .zero; committedOffset = .zero
        }
        if animated { withAnimation(reduceMotion ? nil : Self.adjust) { reset() } } else { reset() }
    }
}

/// Scroll state kept out of SwiftUI's observation (see `scrollProbe`).
/// The open photo's toolbar actions, set by the viewer and called from the
/// gallery's one toolbar.
@Observable
@MainActor
private final class ViewerActions {
    var downloaded = false
    @ObservationIgnored var back: () -> Void = {}
    @ObservationIgnored var rotate: () -> Void = {}
    @ObservationIgnored var download: () -> Void = {}
}

private final class ScrollProbe {
    var centerPhoto: String?
    var visibleIDs: [String] = []
    /// Where each tile on screen is, in window coordinates. The tiles and the
    /// viewer measure in .global: a named space on the ZStack resolved
    /// differently for the two (off by the sidebar and the toolbar).
    var tileFrames: [String: CGRect] = [:]
    /// The viewer's frame (the gallery's ZStack), so a new viewer knows its
    /// area on its first frame.
    var viewerArea: CGRect = .zero
}

private struct ScrollRequest: Equatable {
    let id: String
    /// Nil scrolls minimally.
    var anchor: UnitPoint? = .center
    let token = UUID()
}

/// A toolbar button whose symbol changes with the page. Blur Replace takes every
/// symbol through the same blurred crossfade; a symbol replace either shrinks
/// each one to a dot first or (Magic Replace) moves each in its own way.
private struct ToolbarSymbolLabel: View {
    let title: String
    /// Nil shows a spinner in its place.
    let symbol: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// At one font size SF Symbols draws the trash 9% taller than the circles
    /// beside it and the square 10% smaller; side by side that looked wrong.
    private static let opticalSize: [String: CGFloat] = ["trash": 0.92, "arrow.up.forward.app": 1.08]

    var body: some View {
        Label {
            Text(title)
        } icon: {
            ZStack {
                if let symbol {
                    Image(systemName: symbol)
                        .scaleEffect(Self.opticalSize[symbol] ?? 1)
                        .id(symbol)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
                } else {
                    // A symbol, not a ProgressView: for one of those macOS
                    // takes the button out of the group and moves the others.
                    Image(systemName: "progress.indicator")
                        .symbolEffect(.variableColor.iterative, options: .repeat(.continuous))
                        .transition(.opacity)
                }
            }
            // Its own animation: the symbol also changes outside any
            // withAnimation (a photo closed, a download done).
            .animation(.smooth(duration: 0.3), value: symbol)
        }
    }
}
