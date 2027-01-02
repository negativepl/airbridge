import AppKit
import SwiftUI
@preconcurrency import QuickLookThumbnailing

// MARK: - Settings

/// The file shelf under the notch (hover to peek, click or drag a file to
/// open). Off: the island and Quick Drop behave as before — a drop sends at once.
enum IslandShelfSettings {
    static let enabledKey = "islandShelfEnabled"
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }
    static let filesHeight: CGFloat = 186
    /// Tall enough for four history rows.
    static let clipboardHeight: CGFloat = 216

    /// Size of the open shelf showing `tab`: as wide as the island gets, so
    /// switching the tab only changes its height.
    @MainActor static func size(for tab: ShelfTab) -> CGSize {
        CGSize(width: TransferPopupView.fullSize.width, height: tab == .files ? filesHeight : clipboardHeight)
    }

    /// The tallest the shelf gets (the window is laid out for it).
    static var maxHeight: CGFloat { ClipboardHistory.isEnabled ? clipboardHeight : filesHeight }
}

/// The two halves of the shelf: a click on the notch's left side opens the
/// files, on its right side the clipboard history.
enum ShelfTab: Equatable {
    case files, clipboard
}

// MARK: - Shelf store

/// One file waiting on the shelf. Only the reference is kept: nothing is
/// copied, the file goes out from where it lies.
@Observable
@MainActor
final class ShelfItem: Identifiable {
    let id = UUID()
    let url: URL
    let size: Int64
    var thumbnail: NSImage? {
        didSet { dust = nil }
    }
    /// Set when it was dropped here by hand.
    let arrival: ShelfArrival?
    /// Grows with every file, whatever leaves in between.
    let serial: Int
    private static var lastSerial = 0
    @ObservationIgnored private var dust: [Color]?

    init(url: URL, size: Int64, arrival: ShelfArrival? = nil) {
        self.url = url
        self.size = size
        self.arrival = arrival
        Self.lastSerial += 1
        serial = Self.lastSerial
    }

    var picture: NSImage { thumbnail ?? NSWorkspace.shared.icon(forFile: url.path) }

    /// The picture's colours, worked out once, when it falls apart.
    var dustColors: [Color] {
        if let dust { return dust }
        let colors = ShelfDust.colors(of: picture)
        dust = colors
        return colors
    }
}

/// Files put on the shelf. They stay there when the island closes, until they
/// are sent or removed.
@Observable
@MainActor
final class ShelfStore {
    static let shared = ShelfStore()
    private(set) var items: [ShelfItem] = []
    /// Made while the files were still being dragged, so that a dropped one
    /// lands as its picture and does not change on the way.
    @ObservationIgnored private var prepared: [URL: NSImage] = [:]

    /// A drag with these files is over the shelf or the basket.
    func prepare(_ urls: [URL]) {
        prepared = prepared.filter { urls.contains($0.key) }
        for url in urls.prefix(12) where prepared[url] == nil {
            Task { @MainActor in
                if let picture = await Self.thumbnail(of: url) { prepared[url] = picture }
            }
        }
    }

    func isPrepared(_ url: URL) -> Bool { prepared[url] != nil }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    /// Adds regular files; folders and duplicates are skipped. Dropped by hand,
    /// they set off from where they were let go.
    func add(_ urls: [URL], droppedOn surface: ShelfArrival.Surface? = nil, at point: CGPoint = .zero) {
        var added: [ShelfItem] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            let standard = url.standardizedFileURL
            guard !(items + added).contains(where: { $0.url.standardizedFileURL == standard }) else { continue }
            let arrival = surface.map { ShelfArrival(surface: $0, point: point, order: added.count, date: .now) }
            let item = ShelfItem(url: url, size: Int64(values?.fileSize ?? 0), arrival: arrival)
            item.thumbnail = prepared[url]
            added.append(item)
        }
        prepared.removeAll()
        guard !added.isEmpty else { return }
        withAnimation(Self.reduceMotion ? .easeOut(duration: 0.15) : ShelfMotion.makeRoom) { items += added }
        for item in added where item.thumbnail == nil { loadThumbnail(for: item) }
    }

    func remove(_ item: ShelfItem) { leave { $0.id == item.id } }
    func clear() { leave { _ in true } }

    private func leave(_ leaves: (ShelfItem) -> Bool) {
        withAnimation(Self.reduceMotion ? .easeOut(duration: 0.15) : ShelfMotion.closeGap) { items.removeAll(where: leaves) }
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Sends everything as one batch (a single question on the phone) and
    /// empties the shelf.
    func sendAll(using fileTransferService: FileTransferService) {
        let urls = items.map(\.url)
        items.removeAll()
        fileTransferService.sendFiles(urls)
    }

    private func loadThumbnail(for item: ShelfItem) {
        Task { @MainActor in
            guard let picture = await Self.thumbnail(of: item.url) else { return }
            // Not in mid-flight: the icon lands first, then gives way.
            if let arrival = item.arrival {
                let landed = 0.5 + ShelfMotion.stagger(arrival.order)
                try? await Task.sleep(for: .seconds(max(0, landed - Date.now.timeIntervalSince(arrival.date))))
            }
            item.thumbnail = picture
        }
    }

    private static func thumbnail(of url: URL) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 56, height: 56),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .all
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}

// MARK: - Shelf view (inside the island's glass pill)

struct IslandShelfView: View {
    let store: ShelfStore
    let tab: ShelfTab
    let isConnected: Bool
    let isTargeted: Bool
    let onSend: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .leading)

    /// One grid for the whole shelf: 16 pt from the glass edge on every side
    /// (the pill pads 12, this 4), 10 pt between the three rows, and the
    /// close button, the first thumbnail and Clear on one leading edge.
    static let inset: CGFloat = 4
    static let rowSpacing: CGFloat = 10
    static let thumbnail: CGFloat = 64
    static let buttonHeight: CGFloat = 32
    /// Height of the toolbar row (its round buttons).
    static let headerHeight: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            // Outside the switch: the buttons stay put while the panel under
            // them changes.
            ShelfToolbar(tab: tab, store: store, history: ClipboardHistory.shared, isConnected: isConnected, onSend: onSend)
            ZStack(alignment: .topLeading) {
                switch tab {
                case .files:
                    files.transition(tabTransition)
                case .clipboard:
                    IslandClipboardList(history: ClipboardHistory.shared).transition(tabTransition)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Self.inset)
    }

    /// The empty state comes in: out of a soft blur, from a hair smaller.
    static let settle: AnyTransition = .opacity
        .combined(with: .scale(scale: 0.94))
        .combined(with: .blurTransition(radius: 6))

    /// Files ⇄ clipboard: the leaving side blurs out as the other blurs in
    /// (plain cross-fade with Reduce Motion).
    private var tabTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .blurTransition(radius: 8))
    }

    private var files: some View {
        ZStack {
            if store.items.isEmpty {
                VStack(spacing: 6) {
                    SwapSymbol(name: isTargeted ? "tray.and.arrow.down.fill" : "tray", size: 24,
                               color: isTargeted ? .accentColor : .secondary)
                        // The two differ in height; the words under them stay.
                        .frame(height: 30)
                    Text(isTargeted ? L10n.shelfReleaseToAdd : L10n.shelfEmpty)
                        .font(.ab(.subheadline, weight: .medium))
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.asymmetric(
                    // After the last file's dust; gone at once under a new one.
                    insertion: Self.settle.animation(.easeOut(duration: 0.25).delay(reduceMotion ? 0 : 0.3)),
                    removal: .opacity.animation(.easeOut(duration: 0.12))
                ))
            }
            // Always there, so the first file lands and the last one falls
            // apart like any other.
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(store.items) { item in
                        ShelfTile(item: item, size: Self.thumbnail) { store.remove(item) }
                            // Each over the next, which slides in under the dust
                            // of the one before; one in flight is over them all.
                            .zIndex(item.arrival?.isFresh(on: .shelf) == true ? 1 : -Double(item.serial))
                            .transition(.asymmetric(insertion: item.arrival == nil || reduceMotion ? .opacity : .identity,
                                                    removal: reduceMotion ? .opacity
                                                        : .shelfDissolve(item, size: Self.thumbnail, cornerRadius: ShelfTile.radius)))
                    }
                }
                // Room for the remove badges, which stick out of the
                // thumbnails' top-right corners; none on the leading side,
                // so the first thumbnail lines up with the title.
                .padding(.top, 7)
                .padding(.trailing, 7)
            }
            .scrollIndicators(.never)
            // A file in flight and the dust cross its edges; the pill clips.
            .scrollClipDisabled()
            .scrollPosition($position)
            .allowsHitTesting(!store.items.isEmpty)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: store.items.count) { old, new in
                // A file past the last visible one: the row moves to show it.
                if new > old { withAnimation(reduceMotion ? nil : ShelfMotion.makeRoom) { position.scrollTo(edge: .trailing) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // A file over a shelf that already holds some: the drop area is outlined.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                // 8 pt clear of the thumbnails on the top and the sides (the
                // list already keeps 7 pt above them for the badges), and as
                // far from the names below as from the buttons under it.
                .padding(EdgeInsets(top: -1, leading: -8, bottom: -4, trailing: -8))
                .opacity(isTargeted && !store.items.isEmpty ? 1 : 0)
                // Gone the moment the file is let go.
                .animation(isTargeted ? .easeOut(duration: 0.15) : nil, value: isTargeted)
        }
    }
}

/// The shelf's text buttons, in the island's glass (as its round buttons):
/// the system bordered / prominent styles turn grey in a panel of an inactive
/// app and read as disabled.
struct ShelfCapsuleButton: View {
    let title: String
    let height: CGFloat
    var prominent = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.ab(.subheadline, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .padding(.horizontal, 16)
                .frame(height: height)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(
            prominent && enabled ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
            in: .capsule
        )
        .opacity(enabled ? 1 : 0.45)
        .disabled(!enabled)
    }
}

/// The shelf's one row of controls, round glass buttons only: close and
/// the two halves (files, clipboard; the one showing is tinted) on the
/// leading side, the half's own actions on the trailing one. One row for both
/// halves: what they share does not go away and come back.
struct ShelfToolbar: View {
    let tab: ShelfTab
    let store: ShelfStore
    let history: ClipboardHistory
    let isConnected: Bool
    let onSend: () -> Void

    private var canSend: Bool { !store.items.isEmpty && isConnected }
    private var canClear: Bool { tab == .files ? !store.items.isEmpty : !history.entries.isEmpty }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            IslandIconButton(systemName: "xmark", label: L10n.close, size: IslandShelfView.headerHeight) {
                TransferPopup.shared.closeShelf()
            }
            if ClipboardHistory.isEnabled {
                // A small gap sets close apart from the switch.
                tabButton(.files, systemImage: "tray", label: L10n.shelfFilesTitle)
                    .padding(.leading, 4)
                tabButton(.clipboard, systemImage: "list.clipboard", label: L10n.clipboardHistoryTitle)
            }
            Spacer(minLength: 8)
            // Shown only while something stops sending.
            if tab == .files, !isConnected {
                Image(systemName: "iphone.slash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: IslandShelfView.headerHeight, height: IslandShelfView.headerHeight)
                    .help(L10n.noDeviceConnected)
                    .accessibilityLabel(L10n.noDeviceConnected)
                    .transition(.opacity)
            }
            // The same button for both; it moves over for Send.
            IslandIconButton(systemName: "trash", label: L10n.shelfClear, size: IslandShelfView.headerHeight) {
                switch tab {
                case .files: store.clear()
                case .clipboard: withAnimation(.easeOut(duration: 0.15)) { history.clear() }
                }
            }
            .disabled(!canClear)
            .animation(.easeOut(duration: 0.15)) { $0.opacity(canClear ? 1 : 0.4) }
            if tab == .files {
                IslandIconButton(systemName: "paperplane.fill", label: L10n.shelfSend, size: IslandShelfView.headerHeight,
                                 prominent: canSend, action: onSend)
                    .disabled(!canSend)
                    .animation(.easeOut(duration: 0.15)) { $0.opacity(canSend ? 1 : 0.4) }
                    // Out of the way before the trash moves in, back once it has left.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.08)),
                                            removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .frame(height: IslandShelfView.headerHeight)
        // Files come and go with an animation of their own; the glass of these
        // buttons must not be drawn into it.
        .animation(nil, value: store.items.count)
        .animation(nil, value: history.entries.count)
    }

    private func tabButton(_ target: ShelfTab, systemImage: String, label: String) -> some View {
        IslandIconButton(systemName: systemImage, label: label, size: IslandShelfView.headerHeight,
                         selected: tab == target) {
            if tab != target { TransferPopup.shared.showShelfTab(target) }
        }
    }
}

struct ShelfTileName: View {
    let item: ShelfItem
    let width: CGFloat

    var body: some View {
        Text(item.url.lastPathComponent)
            .font(.ab(.caption, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(width: width)
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    let size: CGFloat
    let onRemove: () -> Void
    static let radius: CGFloat = 8
    static let nameSpacing: CGFloat = 4

    var body: some View {
        VStack(spacing: Self.nameSpacing) {
            // Square tiles: a wide screenshot fitted into the square left the
            // picture floating, away from its name and its remove badge.
            Image(nsImage: item.picture)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                }
                .overlay(alignment: .topTrailing) {
                    Button(action: onRemove) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color(white: 0.35))
                    }
                    .buttonStyle(.plain)
                    // Centred on the thumbnail's corner.
                    .offset(x: 7, y: -7)
                    .help(L10n.remove)
                    .accessibilityLabel(L10n.remove)
                }
                .landing(item, on: .shelf)
            ShelfTileName(item: item, width: size)
        }
        .help(item.url.lastPathComponent)
    }
}

// MARK: - Peek (hover over the notch)

@Observable
@MainActor
final class IslandPeekModel {
    var expanded = false
    /// The shelf is growing out of the peek: its glyphs step aside first.
    var opening = false
    /// The side under the pointer, with the clipboard history on: that
    /// wing is lit and a click opens its panel.
    var side: ShelfTab?
}

/// What hovering over the notch shows: the black notch grows a few points to
/// the sides (and down), with the tray on the left and the count on the right.
/// Without a notch: a small pill hanging from the top edge.
struct IslandPeekView: View {
    let model: IslandPeekModel
    let store: ShelfStore
    /// Notch size; `.zero` on a screen without one.
    let notchSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Room on each side of the notch. With the clipboard history the left
    /// wing holds the tray and the count side by side.
    static var wing: CGFloat { ClipboardHistory.isEnabled ? 46 : 30 }
    static let pillSize = CGSize(width: 140, height: 26)

    static func expandedSize(notch: CGSize) -> CGSize {
        notch.width > 0
            // Exactly the notch's height: it widens to the sides only (any
            // extra height showed as a black strip under the notch).
            ? CGSize(width: notch.width + wing * 2, height: notch.height)
            : pillSize
    }

    private var hasNotch: Bool { notchSize.width > 0 }

    /// One wing's glyph, lit while the pointer is on its side.
    private func wingGlyph<Content: View>(_ side: ShelfTab, @ViewBuilder content: () -> Content) -> some View {
        let lit = model.side == side
        return content()
            .foregroundStyle(lit ? Color.white : Color(white: 0.62))
            .padding(.horizontal, 7)
            .frame(height: max((hasNotch ? notchSize.height : Self.pillSize.height) - 8, 18))
            .background {
                Capsule().fill(Color.white.opacity(lit ? 0.16 : 0))
            }
            .animation(.easeOut(duration: 0.12), value: lit)
    }
    private var glyphsShown: Bool { model.expanded && !model.opening }
    private var glyphAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        if model.opening { return .easeOut(duration: 0.06) }
        return glyphsShown ? .spring(duration: 0.2, bounce: 0).delay(0.04) : .easeOut(duration: 0.1)
    }

    /// Without a notch there is nothing to land behind: going back, the peek
    /// retracts all the way into the top edge (height 0) and only then goes.
    /// It keeps its speed to the end and does not bounce (a spring overshot
    /// past zero height). With a notch the end happens behind it anyway.
    private var collapsesIntoEdge: Bool { !hasNotch && !model.expanded && !reduceMotion }

    private var sizeAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        if collapsesIntoEdge { return .timingCurve(0.35, 0, 0.5, 0.95, duration: 0.22) }
        return .spring(duration: 0.24, bounce: 0.1)
    }

    private var opacityAnimation: Animation {
        if model.expanded { return .linear(duration: 0.03) }
        // Fading at 0.12 s cut the retraction off halfway on a screen
        // without a notch; there the opacity only clears what is left.
        if collapsesIntoEdge { return .linear(duration: 0.03).delay(0.21) }
        return .easeOut(duration: 0.08).delay(0.12)
    }

    var body: some View {
        let full = Self.expandedSize(notch: notchSize)
        let collapsed = hasNotch ? notchSize : CGSize(width: full.width * 0.6, height: 0)
        let size = model.expanded ? full : collapsed
        // The shape alone decides the size; the glyphs ride on it. (In a
        // ZStack their fixed height held it at 13 pt over the top edge on a
        // screen without a notch, so it could only vanish by fading.)
        IslandShape(bottomRadius: hasNotch ? 12 : 13, earRadius: hasNotch ? 8 : 6)
            .fill(Color.black)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) {
            Group {
                if ClipboardHistory.isEnabled {
                    HStack(spacing: 0) {
                        wingGlyph(.files) {
                            HStack(spacing: 4) {
                                Image(systemName: "tray")
                                if !store.items.isEmpty {
                                    Text("\(store.items.count)").monospacedDigit()
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        wingGlyph(.clipboard) { Image(systemName: "list.clipboard") }
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "tray")
                        // With a notch the two sit in the wings on either side of it.
                        if hasNotch { Spacer(minLength: 0) }
                        if !store.items.isEmpty {
                            Text("\(store.items.count)").monospacedDigit()
                        }
                    }
                }
            }
            .foregroundStyle(Color(white: 0.78))
            .padding(.horizontal, hasNotch ? (ClipboardHistory.isEnabled ? 4 : 10) : (ClipboardHistory.isEnabled ? 4 : 0))
            .frame(height: hasNotch ? notchSize.height : full.height)
            .frame(maxWidth: .infinity)
            // The glyphs come down from the top edge, the way the shape
            // itself comes out of it, a beat after it starts to widen (so
            // they land in room that is already there); leaving, they go
            // back up, quicker.
            .offset(y: glyphsShown ? 0 : -12)
            .blur(radius: glyphsShown ? 0 : 3)
            .opacity(glyphsShown ? 1 : 0)
            .animation(glyphAnimation, value: glyphsShown)
            .clipped()
            .frame(height: size.height, alignment: .top)
            .clipped()
            }
        // The size's own animation sits right on the frame. (An .animation
        // further out only reaches what no inner one claims: put the opacity's
        // 0.03 s inside it and the growth became a one-frame jump.)
        .animation(sizeAnimation, value: model.expanded)
        // (Clicks are taken by `PeekClickView`: a SwiftUI tap gesture does not
        // get the first click in a panel of an inactive app.)
        // Resting, nothing is drawn (a black shape over the notch would show
        // at its corners). Waking, it appears at once at the notch's own size,
        // hidden behind it, and grows out; going back, it fades as it lands.
        .opacity(model.expanded ? 1 : 0)
        .animation(opacityAnimation, value: model.expanded)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Trigger (hover / drag at the top edge)

/// Takes the click on the peek in AppKit: first click, no activation.
private final class PeekClickView: NSView {
    private let onClick: () -> Void
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Inclusive of the top row (the pointer pressed against the screen edge).
        frame.insetBy(dx: 0, dy: -1).contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) { onClick() }
}

/// Lies invisibly over the notch and tells when the pointer comes to it or
/// clicks it. Listening to the mouse everywhere for that cost the app's own
/// windows their hover: while a global monitor for mouse moves runs, macOS
/// hands them only about one move in five (measured on macOS 27.3), and the
/// highlight in the menu bar menu trailed behind the pointer.
final class NotchSensorView: NSView {
    private let onHover: (Bool) -> Void
    private let onClick: () -> Void

    init(onHover: @escaping (Bool) -> Void, onClick: @escaping () -> Void) {
        self.onHover = onHover
        self.onClick = onClick
        super.init(frame: .zero)
        // Moves too: after the island closes under a resting pointer, the next
        // move wakes the peek again without leaving the notch first.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseMoved(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func mouseDown(with event: NSEvent) { onClick() }
}

/// A panel AppKit does not push below the menu bar: the peek has to sit in
/// the notch itself.
private final class TopEdgePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Waits for the pointer at the top centre of every screen. Resting, nothing
/// is visible; an invisible sensor lies over the notch, where there is nothing
/// to click. Only drags are followed across the whole screen.
/// Hover over the notch (or the top-edge strip on a screen without one) for
/// 60 ms → the peek; a click on it (or on the notch before it shows) → the
/// shelf. With the clipboard history on, the notch has two sides: the left
/// opens the files, the right the clipboard, on a click. Once the shelf is
/// open only its buttons switch it: the notch hides the pointer, so a side
/// picked by hovering there changed by accident. A file dragged there opens the files at once. Over a full-screen app (see `isUsable`) the shelf stays away.
@MainActor
final class IslandShelfTrigger {
    static let shared = IslandShelfTrigger()

    @MainActor
    private final class ScreenSlot {
        let screen: NSScreen
        let panel: NSPanel
        /// Over the hover zone, under the peek's panel.
        let sensor: NSPanel
        let model = IslandPeekModel()
        let notchSize: CGSize
        init(screen: NSScreen, panel: NSPanel, sensor: NSPanel, notchSize: CGSize) {
            self.screen = screen
            self.panel = panel
            self.sensor = sensor
            self.notchSize = notchSize
        }
    }

    private var monitors: [Any] = []
    private var slots: [ScreenSlot] = []
    private var screenObserver: Any?
    private var spaceObservers: [Any] = []
    private var hoverTask: Task<Void, Never>?
    private var peekSlot: ScreenSlot?
    private var pollTimer: Timer?
    private var dragChangeCount = 0
    private var isFileDrag = false
    /// While the peek shows: the side under the pointer (lit; a click
    /// opens its panel).
    private var restingSide: ShelfTab?
    /// A dragged file shaken anywhere on screen calls up the basket.
    private var shake = DragShakeDetector()

    private init() {}

    /// Starts or stops everything according to the setting.
    func refresh() {
        stop()
        // A demo run leaves the notch to the installed app.
        guard IslandShelfSettings.isEnabled, !DemoMode.isEnabled else { return }
        rebuildSlots()
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
            return event
        }) { monitors.append(local) }
        Diag.log("Island", "shelf trigger on: \(slots.count) screen(s), \(monitors.count) monitor(s)")
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildSlots() }
        }
        spaceObservers = [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification].map {
            NSWorkspace.shared.notificationCenter.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wakeSensors() }
            }
        }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        for observer in spaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        spaceObservers.removeAll()
        hoverTask?.cancel()
        hoverTask = nil
        stopPolling()
        peekSlot = nil
        for slot in slots { remove(slot) }
        slots.removeAll()
    }

    // MARK: Geometry

    static func notchSize(of screen: NSScreen) -> CGSize {
        let top = screen.safeAreaInsets.top
        // Developer check of the no-notch pill on a notched Mac:
        // `defaults write com.airbridge.macos islandDebugNoNotch -bool true`.
        guard top > 0, !UserDefaults.standard.bool(forKey: "islandDebugNoNotch"),
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else { return .zero }
        let width = screen.frame.width - left.width - right.width
        return width > 0 ? CGSize(width: width, height: top) : .zero
    }

    /// Where a resting pointer wakes the peek: the notch itself, or a thin
    /// strip at the very top edge of a screen without one.
    private func hoverZone(_ slot: ScreenSlot) -> CGRect {
        Self.hoverZone(screen: slot.screen.frame, notch: slot.notchSize)
    }

    static func hoverZone(screen frame: CGRect, notch: CGSize) -> CGRect {
        let size = notch.width > 0 ? notch : CGSize(width: 200, height: 6)
        return CGRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// The hover zone and a little beyond the screen's edge: the pointer
    /// pressed against the edge is on the line a window there leaves out.
    static func sensorFrame(screen: CGRect, notch: CGSize) -> CGRect {
        var frame = hoverZone(screen: screen, notch: notch)
        frame.size.height += 2
        return frame
    }

    /// Where a dragged file opens the shelf: more generous than the hover zone.
    private func dragZone(_ slot: ScreenSlot) -> CGRect {
        let frame = slot.screen.frame
        let width = max(slot.notchSize.width, 200) + 120
        let height = max(slot.notchSize.height, 24) + 16
        return CGRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
    }

    /// The peek's visible shape on screen, with a little slack for leaving it.
    private func peekRect(_ slot: ScreenSlot) -> CGRect {
        let frame = slot.screen.frame
        let size = IslandPeekView.expandedSize(notch: slot.notchSize)
        return CGRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
            .insetBy(dx: -6, dy: -6)
    }

    /// Point-in-rect that includes the top edge. At the very top of the
    /// screen the pointer's y is exactly the screen's maxY, which
    /// NSMouseInRect leaves out: hovering or clicking on the topmost row of
    /// the notch did nothing.
    private static func contains(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x < rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    private func slot(containing point: CGPoint) -> ScreenSlot? {
        slots.first { Self.contains($0.screen.frame, point) }
    }

    /// False while the screen shows a full-screen app. Read from the window
    /// list (owners and bounds only, no screen recording needed): a full-screen
    /// space has a window covering the whole screen (below the notch, on a
    /// notched one) and no Dock window. The Dock check is what tells it apart
    /// from a zoomed window with the Dock hidden, which has the same bounds.
    private func isUsable(_ slot: ScreenSlot) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return true }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? slot.screen.frame.height
        let frame = slot.screen.frame
        let screenCG = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        let safeTop = slot.screen.safeAreaInsets.top
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        var dockPresent = false
        var covered = false
        for window in list {
            guard let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.intersects(screenCG),
                  let layer = window[kCGWindowLayer as String] as? Int else { continue }
            if layer == dockLevel, window[kCGWindowOwnerName as String] as? String == "Dock" {
                dockPresent = true
            } else if layer == 0,
                      abs(bounds.minX - screenCG.minX) <= 1, bounds.width >= screenCG.width - 1,
                      bounds.maxY >= screenCG.maxY - 1, bounds.minY <= screenCG.minY + safeTop + 1 {
                covered = true
            }
        }
        return !(covered && (safeTop == 0 || !dockPresent))
    }

    // MARK: Panels

    private func rebuildSlots() {
        let wasPeeking = peekSlot != nil
        peekSlot = nil
        stopPolling()
        for slot in slots { remove(slot) }
        slots = NSScreen.screens.map(makeSlot)
        if wasPeeking { hoverTask?.cancel() }
    }

    private func remove(_ slot: ScreenSlot) {
        slot.panel.orderOut(nil)
        slot.sensor.orderOut(nil)
    }

    private func makeSensor(for screen: NSScreen, notch: CGSize) -> NSPanel {
        let frame = Self.sensorFrame(screen: screen.frame, notch: notch)
        let sensor = TopEdgePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        sensor.level = .statusBar
        sensor.becomesKeyOnlyIfNeeded = true
        sensor.hasShadow = false
        sensor.isOpaque = false
        sensor.backgroundColor = .clear
        sensor.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        // Said outright: a clear window otherwise lets the mouse through.
        sensor.ignoresMouseEvents = false
        return sensor
    }

    /// Full-screen apps may have left since a sensor stepped aside.
    private func wakeSensors() {
        for slot in slots where slot.sensor.ignoresMouseEvents { slot.sensor.ignoresMouseEvents = false }
    }

    private func makeSlot(for screen: NSScreen) -> ScreenSlot {
        let notch = Self.notchSize(of: screen)
        let full = IslandPeekView.expandedSize(notch: notch)
        let width = full.width + 40
        let height = full.height + 12
        let frame = NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height)
        let panel = TopEdgePanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Above the menu bar, below the island itself (popUpMenu level).
        // (Not `isFloatingPanel`: setting it drops the level back to .floating.)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.becomesKeyOnlyIfNeeded = true
        panel.hasShadow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        let sensor = makeSensor(for: screen, notch: notch)
        let slot = ScreenSlot(screen: screen, panel: panel, sensor: sensor, notchSize: notch)
        let hosting = NSHostingView(rootView: IslandPeekView(model: slot.model, store: ShelfStore.shared, notchSize: notch))
        let click = PeekClickView { [weak self, weak slot] in
            guard let self, let slot else { return }
            self.openShelf(from: slot, tab: self.side(of: slot, at: NSEvent.mouseLocation))
        }
        click.frame = NSRect(origin: .zero, size: frame.size)
        hosting.frame = click.bounds
        hosting.autoresizingMask = [.width, .height]
        click.addSubview(hosting)
        panel.contentView = click
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        sensor.contentView = NotchSensorView { [weak self, weak slot] inside in
            guard let self, let slot else { return }
            inside ? self.pointerCame(to: slot) : self.pointerLeft()
        } onClick: { [weak self, weak slot] in
            // Opens the shelf straight away, without waiting for the peek,
            // which takes its own click once it shows (PeekClickView).
            guard let self, let slot, self.peekSlot == nil, !TransferPopup.shared.isShowing, self.isUsable(slot) else { return }
            self.openShelf(from: slot, tab: self.side(of: slot, at: NSEvent.mouseLocation))
        }
        sensor.orderFrontRegardless()
        return slot
    }

    // MARK: Events

    private func handle(_ type: NSEvent.EventType) {
        let point = NSEvent.mouseLocation
        switch type {
        case .leftMouseDown:
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            isFileDrag = false
            shake.reset()
        case .leftMouseUp:
            isFileDrag = false
            shake.reset()
            IslandBasket.shared.dragEnded()
        case .leftMouseDragged:
            if !isFileDrag {
                let pasteboard = NSPasteboard(name: .drag)
                if pasteboard.changeCount != dragChangeCount,
                   pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
                    isFileDrag = true
                }
            }
            guard isFileDrag else { return }
            if IslandBasket.isEnabled, !IslandBasket.shared.isShowing,
               shake.feed(x: point.x, at: ProcessInfo.processInfo.systemUptime) {
                IslandBasket.shared.show(at: point)
                return
            }
            guard let slot = slot(containing: point), Self.contains(dragZone(slot), point) else { return }
            guard !TransferPopup.shared.isShelfOpen, isUsable(slot) else { return }
            openShelf(from: slot, tab: .files)
        default:
            break
        }
    }

    private func pointerCame(to slot: ScreenSlot) {
        guard peekSlot == nil, hoverTask == nil, !TransferPopup.shared.isShowing else { return }
        // A short dwell, so the pointer sweeping across the top edge does
        // not wake it; short, because under the notch there is nothing
        // of the menu bar it could cover.
        hoverTask = Task { @MainActor [weak self, weak slot] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled, let slot else { return }
            self.hoverTask = nil
            guard Self.contains(self.hoverZone(slot), NSEvent.mouseLocation),
                  !TransferPopup.shared.isShowing else { return }
            guard self.isUsable(slot) else {
                Diag.log("Island", "peek skipped: full-screen space")
                // Without a notch the strip lies over the app's own content:
                // its clicks go to the app until something else comes up.
                if slot.notchSize == .zero { slot.sensor.ignoresMouseEvents = true }
                return
            }
            self.showPeek(slot)
        }
    }

    private func pointerLeft() {
        hoverTask?.cancel()
        hoverTask = nil
    }

    /// The half of the notch the pointer is over (the files on the left,
    /// the clipboard on the right).
    private func side(of slot: ScreenSlot, at point: CGPoint) -> ShelfTab {
        guard ClipboardHistory.isEnabled else { return .files }
        return point.x < slot.screen.frame.midX ? .files : .clipboard
    }

    private func showPeek(_ slot: ScreenSlot) {
        peekSlot = slot
        restingSide = nil
        slot.panel.ignoresMouseEvents = false
        slot.model.expanded = true
        startPolling()
    }

    private func hidePeek(after delay: Duration = .zero) {
        guard let slot = peekSlot else { return }
        peekSlot = nil
        stopPolling()
        slot.panel.ignoresMouseEvents = true
        slot.model.side = nil
        if delay == .zero {
            slot.model.expanded = false
        } else {
            // Opening the shelf: it grows over the peek from the same notch,
            // so the peek just goes once it is covered.
            Task { @MainActor in
                try? await Task.sleep(for: delay)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    slot.model.expanded = false
                    slot.model.opening = false
                }
            }
        }
    }

    private func openShelf(from slot: ScreenSlot, tab: ShelfTab) {
        hoverTask?.cancel()
        hoverTask = nil
        // The shelf grows out of the peek's shape (or, for a drag that did
        // not wake the peek, out of the notch it would have been).
        slot.model.opening = slot.model.expanded
        let peek = IslandPeekView.expandedSize(notch: slot.notchSize)
        TransferPopup.shared.showShelf(
            on: slot.screen,
            tab: tab,
            growingFrom: peek
        )
        hidePeek(after: .milliseconds(220))
    }

    private func startPolling() {
        stopPolling()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func poll() {
        guard let slot = peekSlot else { return stopPolling() }
        let point = NSEvent.mouseLocation
        if TransferPopup.shared.isShowing || !Self.contains(peekRect(slot), point) {
            hidePeek()
            return
        }
        guard ClipboardHistory.isEnabled else { return }
        // Two wings, two panels: the lit side follows the pointer; only a
        // click opens it (hovering just shows what a click would open).
        let side = side(of: slot, at: point)
        if side != restingSide {
            restingSide = side
            slot.model.side = side
        }
    }
}
