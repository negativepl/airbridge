import SwiftUI
import UniformTypeIdentifiers
import Protocol
import os
import QuickLook

/// The phone's files, laid out like the Finder: a sortable list (a system
/// Table) or an icon view, Back/Forward in the toolbar, the path bar at the
/// bottom and Quick Look for previews.
struct FilesBrowserView: View {
    let filesBrowserService: FilesBrowserService
    let connectionService: ConnectionService

    @AppStorage("files.viewMode") private var viewModeRaw: String = FileViewMode.list.rawValue
    @State private var searchText: String = ""
    @State private var selection = GridSelection()
    @FocusState private var iconsFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var iconColumns = 1
    @State private var sortOrder: [KeyPathComparator<FileEntry>] = [KeyPathComparator(\.name)]
    /// Which columns show, their order and widths — the header's right-click
    /// menu, as the Finder's; kept with the window.
    @SceneStorage("files.columns") private var columnCustomization = TableColumnCustomization<FileEntry>()
    @State private var entriesPendingDeletion: [FileEntry] = []
    /// A file drag is over the window: the folder takes the drop.
    @State private var isDropTargeted = false
    /// The wait the spinner's delay has run out for; a stale one never
    /// matches the next folder's, so the spinner cannot flash.
    @State private var spinnerDueFor: WaitKey? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var viewMode: FileViewMode { FileViewMode(rawValue: viewModeRaw) ?? .list }
    private var service: FilesBrowserService { filesBrowserService }

    var body: some View {
        withAlerts(withLifecycle(browser))
    }

    private var browser: some View {
        Group {
            if !connectionService.isConnected {
                ContentUnavailableView {
                    Label("Not Connected", systemImage: "wifi.slash")
                } description: {
                    Text("Connect to your phone to browse files.")
                }
            } else {
                VStack(spacing: 0) {
                    content
                        .overlay { dropOutline }
                    Divider()
                    pathBar
                }
                .searchable(
                    text: $searchText,
                    placement: .toolbar,
                    prompt: String(localized: "Search everywhere")
                )
                .searchFocused($searchFocused)
            }
        }
    }

    private func withLifecycle(_ view: some View) -> some View {
        view
            .navigationTitle(service.breadcrumbs.last ?? String(localized: "Files"))
            .toolbar { toolbar }
            .onChange(of: searchText) { _, new in
                service.setSearchQuery(new)
            }
            .onAppear {
                service.loadPersistedSort()
                sortOrder = [Self.comparator(for: service.sortBy, ascending: service.sortAscending)]
                if connectionService.isConnected && !service.hasLoadedOnce {
                    service.open(path: "")
                }
            }
            .onChange(of: connectionService.isConnected) { _, connected in
                if connected && !service.hasLoadedOnce { service.open(path: "") }
            }
            .onChange(of: connectionService.activeDeviceId) { _, _ in
                // Switched phones — paths differ per device, so reopen the new root.
                if connectionService.isConnected { service.open(path: "") }
            }
            .onChange(of: service.searchQuery) { _, q in
                if q.isEmpty && !searchText.isEmpty { searchText = "" }
            }
            // Back or up selects the folder you came from, as the Finder does.
            .onChange(of: service.currentPath) { _, _ in
                selection.replace(with: service.revealOnOpen.map { [$0] } ?? [])
            }
            // Sorting happens on the phone: a column click asks for the listing
            // in the new order.
            .onChange(of: sortOrder) { _, order in applySort(order) }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }
            // Quick Look, as the Finder's space bar: the panel opens once the file
            // has come over from the phone.
            .quickLookPreview(quickLookItem)
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
                switch note.object as? String {
                case "files-back": service.goBack()
                case "files-up": service.navigateUp()
                case let action? where action.hasPrefix("files-open-"):
                    service.open(path: String(action.dropFirst("files-open-".count)))
                default: break
                }
            }
            #endif
    }

    private var quickLookItem: Binding<URL?> {
        Binding<URL?>(
            get: { service.isPreviewPresented ? service.previewURL : nil },
            set: { url in if url == nil { service.dismissPreview() } }
        )
    }

    private func withAlerts(_ view: some View) -> some View {
        view
            .alert(
                deletionTitle,
                isPresented: Binding(get: { !entriesPendingDeletion.isEmpty },
                                     set: { if !$0 { entriesPendingDeletion = [] } })
            ) {
                Button("Delete", role: .destructive) {
                    entriesPendingDeletion.forEach { service.delete($0) }
                    entriesPendingDeletion = []
                }
                Button("Cancel", role: .cancel) { entriesPendingDeletion = [] }
            } message: {
                Text("This cannot be undone.")
            }
            .alert(
                String(localized: "Delete Failed"),
                isPresented: Binding(get: { service.deleteError != nil }, set: { if !$0 { service.deleteError = nil } })
            ) {
                Button("OK", role: .cancel) { service.deleteError = nil }
            } message: {
                Text("This item could not be deleted. Please try again.")
            }
            .alert(
                String(localized: "Could Not Open the File"),
                isPresented: Binding(get: { service.isPreviewPresented && service.previewFailed },
                                     set: { if !$0 { service.dismissPreview() } })
            ) {
                Button("OK", role: .cancel) { service.dismissPreview() }
            } message: {
                Text("The file could not be fetched from the phone for preview.")
            }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { service.goBack() } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(service.backStack.isEmpty)
            Button { service.goForward() } label: {
                Label("Forward", systemImage: "chevron.forward")
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(service.forwardStack.isEmpty)
        }
        ToolbarItem(placement: .primaryAction) {
            Picker("View", selection: $viewModeRaw) {
                Label("List", systemImage: "list.bullet").tag(FileViewMode.list.rawValue)
                Label("Icons", systemImage: "square.grid.2x2").tag(FileViewMode.grid.rawValue)
            }
            .pickerStyle(.segmented)
        }
        ToolbarItem(placement: .primaryAction) {
            Button { service.reload() } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
    }

    // MARK: - Content

    private enum ContentKind: Hashable { case permission, rows, waiting, failed, empty }

    private var contentKind: ContentKind {
        let s = service
        if s.needsPermission { return .permission }
        if !s.entries.isEmpty { return .rows }
        if s.hasListing { return .empty }
        if s.loadFailed { return .failed }
        return .waiting
    }

    private struct WaitKey: Hashable { let path: String; let query: String; let table: Int }

    private var waitKey: WaitKey? {
        contentKind == .waiting
            ? WaitKey(path: service.currentPath, query: service.searchQuery, table: service.tableID)
            : nil
    }

    /// The list (or icon view) and its column header stay in place across
    /// folders, as the Finder's do: rows show as soon as the phone lists the
    /// folder, sizes fill in after. A folder with nothing to show yet gets a
    /// native spinner in the middle, only if the wait passes 300 ms. Only the
    /// permission request covers the table.
    private var content: some View {
        ZStack {
            switch viewMode {
            case .list: listView
            case .grid: iconView
            }
            stateOverlay
        }
        // ⌫, and ⌘⌫ as the Finder. As key presses: the menu's commands stop
        // at the window here (macOS 27.3), while in the gallery, inside its
        // Info column's split view, they arrive.
        .onKeyPress(keys: [.delete, .deleteForward, "\u{7f}"]) { press in
            guard press.modifiers.isDisjoint(with: [.option, .control, .shift]), !entries(selection.ids).isEmpty else { return .ignored }
            entriesPendingDeletion = entries(selection.ids)
            return .handled
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transaction { $0.animation = nil }
        .task(id: waitKey) {
            guard let key = waitKey else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { spinnerDueFor = key }
        }
    }

    private var stateOverlay: some View {
        stateMessage
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if contentKind == .permission {
                    Color(nsColor: .windowBackgroundColor)
                }
            }
    }

    @ViewBuilder
    private var stateMessage: some View {
        switch contentKind {
        case .permission:
            ContentUnavailableView {
                Label("Grant File Access on Your Phone",
                      systemImage: "folder.badge.questionmark")
            } description: {
                Text("On your phone open AirBridge → Settings → Permissions → Files and allow access to internal storage.")
            } actions: {
                Button("Refresh") { service.reload() }
            }
        case .waiting:
            if waitKey != nil && spinnerDueFor == waitKey {
                ProgressView()
                    .transition(reduceMotion ? .identity : .opacity.animation(.easeOut(duration: 0.15)))
                    .allowsHitTesting(false)
            }
        case .failed:
            ContentUnavailableView {
                Label("Could Not Load Files",
                      systemImage: "exclamationmark.triangle")
            } description: {
                Text("The phone did not respond. Please try again.")
            } actions: {
                Button("Try Again") { service.reload() }
            }
        case .empty:
            if service.isSearching {
                ContentUnavailableView.search(text: service.searchQuery)
            } else {
                ContentUnavailableView(
                    String(localized: "This Folder Is Empty"),
                    systemImage: "folder",
                    description: Text("Drag files here to send them to this folder."))
            }
        case .rows:
            EmptyView()
        }
    }

    // MARK: - List (Table)

    private var listView: some View {
        ScrollViewReader { proxy in table(proxy) }
    }

    private func table(_ proxy: ScrollViewProxy) -> some View {
        Table(service.entries, selection: Binding(get: { selection.ids }, set: { selection.replace(with: $0) }), sortOrder: $sortOrder,
              columnCustomization: $columnCustomization) {
            TableColumn(String(localized: "Name"), value: \.name) { entry in
                HStack(spacing: 6) {
                    FileIcon(entry: entry, thumbnail: service.thumbnail(for: entry.relativePath), size: 18)
                        .accessibilityHidden(true)
                    Text(service.isSearching ? entry.relativePath : entry.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .onAppear { loadMoreIfLast(entry) }
            }
            // Minimums fit the content, as the Finder's columns: a window
            // narrower than all of them scrolls the table sideways instead of
            // cutting dates short.
            .width(min: 200, ideal: 320)
            .customizationID("name")
            .disabledCustomizationBehavior(.visibility)
            TableColumn(String(localized: "Date Modified"), value: \.modified) { entry in
                Text(Self.date(entry.modified)).foregroundStyle(.secondary)
            }
            .width(min: 160, ideal: 170)
            .customizationID("modified")
            TableColumn(String(localized: "Size"), value: \.size) { entry in
                Text(sizeText(entry))
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 90)
            .customizationID("size")
            TableColumn(String(localized: "Kind"), value: \.mimeType) { entry in
                Text(kindText(entry)).foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 130)
            .customizationID("kind")
            TableColumn(String(localized: "Contents")) { entry in
                Text(contentsText(entry))
                    .foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 110)
            .customizationID("contents")
        }
        .contextMenu(forSelectionType: FileEntry.ID.self) { ids in
            contextMenu(for: entries(ids))
        } primaryAction: { ids in
            // Double-click or Return, as the Finder.
            if let entry = entries(ids).first { service.activate(entry) }
        }
        // No stripes while the folder has no rows yet: the header stands alone.
        .alternatingRowBackgrounds(service.entries.isEmpty ? .disabled : .enabled)
        // Inside the table's identity: a fresh table clears its selection
        // when it appears, so the reveal runs once it is on screen.
        .onChange(of: service.entries.count, initial: true) { _, _ in reveal(proxy) }
        // A fresh table per folder, and when a reply replaces or reorders the
        // rows on screen. Replacing every row of one table played its row
        // animation, and a click in the first ~0.5 s waited for it to finish
        // (measured 2026-10-10: 570–580 ms).
        .columnsScrollerWhenNeeded()
        .tableFocus(id: service.tableID, searching: searchFocused)
        .onKeyPress(.space) { previewSelection() }
    }

    // MARK: - Icons

    private var iconView: some View {
        ScrollViewReader { proxy in
            icons(proxy)
                .onChange(of: service.entries.count, initial: true) { _, _ in reveal(proxy) }
        }
    }

    /// Selects and scrolls to the folder you came from once it is listed.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard let id = service.revealOnOpen, service.entries.contains(where: { $0.id == id }) else { return }
        selection.select(id)
        proxy.scrollTo(id, anchor: .center)
        service.consumeReveal()
    }

    nonisolated private static let iconMinWidth: CGFloat = 104
    nonisolated private static let iconSpacing: CGFloat = 8

    private func icons(_ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            // Top-aligned rows: a two-line name grows down, the icons stay level.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.iconMinWidth, maximum: 128), spacing: Self.iconSpacing, alignment: .top)],
                      spacing: 16) {
                ForEach(service.entries) { entry in
                    FileIconItem(entry: entry,
                                 thumbnail: service.thumbnail(for: entry.relativePath),
                                 name: service.isSearching ? entry.relativePath : entry.name,
                                 isSelected: selection.contains(entry.id))
                        .onTapGesture { click(entry) }
                        // On one of several selected icons the menu is for all of them.
                        .contextMenu { contextMenu(for: selection.contains(entry.id) ? entries(selection.ids) : [entry]) }
                        .accessibilityElement()
                        .accessibilityLabel(entry.name)
                        .accessibilityValue(kindText(entry))
                        .accessibilityAddTraits(selection.contains(entry.id) ? .isSelected : [])
                        .accessibilityAction { selection.select(entry.id) }
                        .accessibilityAction(named: Text("Open")) { service.activate(entry) }
                        .onAppear { loadMoreIfLast(entry) }
                        .id(entry.id)
                }
            }
            // As many as the adaptive columns above fit in; the arrow keys go
            // up and down by it.
            .onGeometryChange(for: Int.self) {
                Int(($0.size.width + Self.iconSpacing) / (Self.iconMinWidth + Self.iconSpacing))
            } action: { iconColumns = $0 }
            .padding(16)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            iconsFocused = true
            selection.clear()
        }
        .focusable()
        .focusEffectDisabled()
        .focused($iconsFocused)
        .onAppear { if !searchFocused { iconsFocused = true } }
        // A shortcut of its own, ahead of the menu's Select All, which takes
        // ⌘A and does nothing here. Off while the search field has the focus.
        .background {
            Button { selection.selectAll(service.entries.map(\.id)) } label: { Color.clear }
                .buttonStyle(.plain)
                .keyboardShortcut("a", modifiers: .command)
                .disabled(searchFocused)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onArrowKeys { direction, extending in
            guard let id = selection.move(direction, columns: iconColumns, in: service.entries.map(\.id), extending: extending) else { return }
            proxy.scrollTo(id)
        }
        .onKeyPress(.space) { previewSelection() }
        .onKeyPress(.return) {
            guard let entry = entries(selection.ids).first else { return .ignored }
            service.activate(entry)
            return .handled
        }
    }

    // MARK: - Path bar

    /// The Finder's path bar: clickable segments from the phone's root, and
    /// the download of a file being opened in Quick Look.
    private var pathBar: some View {
        HStack(spacing: 4) {
            Button { service.open(path: "") } label: {
                Label("Phone", systemImage: "smartphone")
            }
            .buttonStyle(.borderless)

            ForEach(Array(service.breadcrumbs.enumerated()), id: \.offset) { index, segment in
                Image(systemName: "chevron.compact.right")
                    .foregroundStyle(.tertiary)
                Button {
                    service.open(path: service.breadcrumbs.prefix(index + 1).joined(separator: "/"))
                } label: {
                    Label(segment, systemImage: "folder.fill")
                }
                .buttonStyle(.borderless)
            }

            Spacer()

            if service.isPreviewPresented && service.previewURL == nil && !service.previewFailed {
                Text(service.previewName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ProgressView(value: service.previewProgress)
                    .controlSize(.small)
                    .frame(width: 100)
            }
        }
        .font(.callout)
        .lineLimit(1)
        // Fixed height: the download progress must not make the bar grow.
        .frame(height: 22)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    /// The whole folder takes a drop; an accent outline marks it, as the
    /// Finder outlines a window about to take one.
    @ViewBuilder
    private var dropOutline: some View {
        if isDropTargeted && !service.needsPermission {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.tint, lineWidth: 3)
                .padding(6)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private func contextMenu(for entries: [FileEntry]) -> some View {
        if entries.count == 1, let entry = entries.first {
            Button("Open") { service.activate(entry) }
        }
        let files = entries.filter { !$0.isDirectory }
        if !files.isEmpty {
            Button("Download") { files.forEach { service.download($0) } }
        }
        if !entries.isEmpty {
            Divider()
            Button("Delete…", role: .destructive) { entriesPendingDeletion = entries }
        }
    }

    private func entries(_ ids: Set<FileEntry.ID>) -> [FileEntry] {
        service.entries.filter { ids.contains($0.id) }
    }

    private func click(_ entry: FileEntry) {
        iconsFocused = true
        let event = NSApp.currentEvent
        let modifiers = event?.modifierFlags ?? []
        selection.click(entry.id, modifiers: modifiers, in: service.entries.map(\.id))
        // Double-click opens; the click count keeps the single click instant.
        if event?.clickCount == 2, modifiers.isDisjoint(with: [.shift, .command]) { service.activate(entry) }
    }

    private func previewSelection() -> KeyPress.Result {
        guard let entry = entries(selection.ids).first(where: { !$0.isDirectory }) else { return .ignored }
        service.preview(entry)
        return .handled
    }

    private func loadMoreIfLast(_ entry: FileEntry) {
        if entry.id == service.entries.last?.id { service.loadNextPage() }
    }

    private var deletionTitle: String {
        guard let first = entriesPendingDeletion.first else { return "" }
        if entriesPendingDeletion.count > 1 {
            return String(localized: "Delete \(entriesPendingDeletion.count) items?")
        }
        return String(localized: "Delete \"\(first.name)\"?")
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !service.needsPermission else { return false }
        // Sendable lock-guarded accumulator: provider completions fire on
        // arbitrary queues, so the collected URLs need synchronized shared state
        // that is safe to capture in the @Sendable completion closures.
        let collected = OSAllocatedUnfairLock<[URL]>(initialState: [])
        let group = DispatchGroup()
        for provider in providers {
            guard provider.canLoadObject(ofClass: URL.self) else { continue }
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collected.withLock { $0.append(url) } }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = collected.withLock { $0 }
            if !urls.isEmpty { service.upload(urls: urls) }
        }
        return true
    }

    // MARK: - Formatting

    private func sizeText(_ entry: FileEntry) -> String {
        if entry.isDirectory {
            guard let stats = service.folderStats[entry.relativePath] else { return "--" }
            return Self.sizeFormatter.string(fromByteCount: stats.totalSize)
        }
        return Self.sizeFormatter.string(fromByteCount: entry.size)
    }

    /// "0 bajtów", not the formatter's worded "Zero KB".
    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f
    }()

    /// "Folder", or the file type's system name ("Obraz JPEG").
    private func kindText(_ entry: FileEntry) -> String {
        if entry.isDirectory { return "Folder" }
        if let known = Self.kindNames[entry.mimeType] { return known }
        let name = UTType(mimeType: entry.mimeType)?.localizedDescription ?? entry.mimeType
        Self.kindNames[entry.mimeType] = name
        return name
    }

    /// Row text is rebuilt on every selection change; the type lookup and
    /// the date formatting are kept so a fast click run stays instant.
    @MainActor private static var kindNames: [String: String] = [:]
    @MainActor private static var dates: [Int64: String] = [:]

    /// A folder's item count ("12 elementów"); empty for files.
    private func contentsText(_ entry: FileEntry) -> String {
        guard entry.isDirectory, let stats = service.folderStats[entry.relativePath] else { return "" }
        return Self.itemCount(stats.dirCount + stats.fileCount)
    }

    private static func itemCount(_ n: Int) -> String { String(localized: "\(n) items") }

    private static func date(_ millis: Int64) -> String {
        if let known = dates[millis] { return known }
        let text = Date(timeIntervalSince1970: TimeInterval(millis) / 1000).formatted(date: .abbreviated, time: .shortened)
        dates[millis] = text
        return text
    }

    // MARK: - Sorting

    private static func comparator(for key: FileSortKey, ascending: Bool) -> KeyPathComparator<FileEntry> {
        let order: SortOrder = ascending ? .forward : .reverse
        switch key {
        case .name: return KeyPathComparator(\.name, order: order)
        case .size: return KeyPathComparator(\.size, order: order)
        case .modified: return KeyPathComparator(\.modified, order: order)
        case .type: return KeyPathComparator(\.mimeType, order: order)
        }
    }

    private func applySort(_ order: [KeyPathComparator<FileEntry>]) {
        guard let first = order.first, let key = Self.sortKey(for: first) else { return }
        service.sortAscending = first.order == .forward
        service.sortBy = key
    }

    private static func sortKey(for comparator: KeyPathComparator<FileEntry>) -> FileSortKey? {
        let keyPath: PartialKeyPath<FileEntry> = comparator.keyPath
        let keys: [(PartialKeyPath<FileEntry>, FileSortKey)] = [
            (\FileEntry.name, .name), (\FileEntry.size, .size),
            (\FileEntry.modified, .modified), (\FileEntry.mimeType, .type),
        ]
        return keys.first { $0.0 == keyPath }?.1
    }
}

/// SF Symbol for a MIME type.
private func fileSymbol(for mime: String) -> String {
    if mime.hasPrefix("image/") { return "photo" }
    if mime.hasPrefix("video/") { return "film" }
    if mime.hasPrefix("audio/") { return "music.note" }
    if mime == "application/pdf" { return "doc.richtext" }
    if mime.hasPrefix("text/") { return "doc.text" }
    return "doc"
}

/// A file's icon: its thumbnail when the phone sent one, otherwise the
/// folder or file-type symbol.
private struct FileIcon: View {
    let entry: FileEntry
    /// Read here, so a thumbnail arriving redraws this icon only.
    let thumbnail: Thumbnail
    let size: CGFloat

    var body: some View {
        Group {
            if let image = thumbnail.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: entry.isDirectory ? "folder.fill" : fileSymbol(for: entry.mimeType))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(entry.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
    }
}

/// An item of the icon view, as the Finder draws one: the icon on a soft
/// highlight and the name in an accent capsule when selected.
private struct FileIconItem: View {
    let entry: FileEntry
    let thumbnail: Thumbnail
    let name: String
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            FileIcon(entry: entry, thumbnail: thumbnail, size: 64)
                .padding(6)
                .background(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                            in: .rect(cornerRadius: 8, style: .continuous))
            Text(name)
                .font(.callout)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear),
                            in: .rect(cornerRadius: 4, style: .continuous))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help(name)
    }
}
