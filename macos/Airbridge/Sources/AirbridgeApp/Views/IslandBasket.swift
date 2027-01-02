import AppKit
import SwiftUI

// MARK: - Shake detection

/// Tells a shake (a few quick swings left and right) from an ordinary drag.
/// Fed with the pointer's x while a file is being dragged.
struct DragShakeDetector {
    /// A swing counts once the pointer has gone back this far.
    var minSwing: CGFloat = 28
    /// The reversals must all fall within this window.
    var window: TimeInterval = 0.6
    var reversalsNeeded = 3

    private var extreme: CGFloat?
    private var direction = 0
    private var reversals: [TimeInterval] = []

    mutating func reset() {
        extreme = nil
        direction = 0
        reversals.removeAll()
    }

    /// True once, when the movement so far is a shake.
    mutating func feed(x: CGFloat, at time: TimeInterval) -> Bool {
        guard let extreme else {
            self.extreme = x
            return false
        }
        let dx = x - extreme
        if direction == 0 {
            if abs(dx) >= minSwing {
                direction = dx > 0 ? 1 : -1
                self.extreme = x
            }
            return false
        }
        // Still going the same way: the swing gets longer.
        if (direction > 0 && dx > 0) || (direction < 0 && dx < 0) {
            self.extreme = x
            return false
        }
        guard abs(dx) >= minSwing else { return false }
        direction = -direction
        self.extreme = x
        reversals.append(time)
        reversals.removeAll { time - $0 > window }
        if reversals.count >= reversalsNeeded {
            reset()
            return true
        }
        return false
    }
}

// MARK: - Basket

@Observable
@MainActor
final class IslandBasketModel {
    var presented = false
    var isTargeted = false
}

/// A small glass basket that appears under the pointer when a dragged file
/// is shaken anywhere on screen. What is dropped in it goes on the shelf
/// (the same files the island shows); it stays where it appeared until it is
/// sent, emptied or closed.
@MainActor
final class IslandBasket {
    static let shared = IslandBasket()

    static let enabledKey = "islandShakeBasket"
    static var isEnabled: Bool {
        IslandShelfSettings.isEnabled && (UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true)
    }

    static let size = CGSize(width: 220, height: 176)
    /// Room around the basket inside its panel (the scale-in must not be cut).
    private static let margin: CGFloat = 12

    let model = IslandBasketModel()
    private var panel: NSPanel?
    /// Something was dropped in since it appeared: an empty basket left
    /// behind by a drag that ended elsewhere goes away.
    private(set) var receivedDrop = false
    private var hideTask: Task<Void, Never>?

    private init() {}

    var isShowing: Bool { panel != nil }

    /// Opens the basket centred on `point` (screen coordinates).
    func show(at point: CGPoint) {
        guard panel == nil else { return }
        hideTask?.cancel()
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let width = Self.size.width + Self.margin * 2
        let height = Self.size.height + Self.margin * 2
        var frame = NSRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        if let visible = screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - height)
        }
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.becomesKeyOnlyIfNeeded = true
        panel.hasShadow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let drop = BasketDropView(model: model) { [weak self] urls, point in
            self?.receivedDrop = true
            ShelfStore.shared.add(urls, droppedOn: .basket, at: point)
        }
        drop.frame = NSRect(origin: .zero, size: frame.size)
        let hosting = NSHostingView(rootView: IslandBasketView(model: model, store: ShelfStore.shared))
        hosting.frame = drop.bounds
        hosting.autoresizingMask = [.width, .height]
        drop.addSubview(hosting)
        panel.contentView = drop
        panel.orderFrontRegardless()
        self.panel = panel
        receivedDrop = false
        Diag.log("Island", "basket shown")
        // Next runloop turn, so the view is on screen at its starting state.
        DispatchQueue.main.async { [model] in model.presented = true }
    }

    /// The drag that called the basket up is over. A basket nothing was
    /// dropped in (and with nothing on the shelf) has no reason to stay.
    func dragEnded() {
        guard isShowing else { return }
        // The drop itself arrives a moment after the mouse-up.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.isShowing, !self.receivedDrop, ShelfStore.shared.items.isEmpty else { return }
            self.hide()
        }
    }

    func hide() {
        guard let panel else { return }
        model.presented = false
        model.isTargeted = false
        self.panel = nil
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            panel.orderOut(nil)
        }
    }

    /// The basket's Send: the shelf's batch, followed on the island.
    func send() {
        TransferPopup.shared.sendShelf()
        hide()
    }
}

/// AppKit drag destination around the basket (no app activation while a
/// file hovers, as for the island).
private final class BasketDropView: NSView {
    private let model: IslandBasketModel
    /// The files and where they were let go, from the top-left corner.
    private let onDrop: ([URL], CGPoint) -> Void

    init(model: IslandBasketModel, onDrop: @escaping ([URL], CGPoint) -> Void) {
        self.model = model
        self.onDrop = onDrop
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return [] }
        ShelfStore.shared.prepare(urls)
        model.isTargeted = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        model.isTargeted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { model.isTargeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { model.isTargeted = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        model.isTargeted = false
        guard !urls.isEmpty else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        onDrop(urls, CGPoint(x: point.x, y: bounds.height - point.y))
        return true
    }
}

struct IslandBasketView: View {
    let model: IslandBasketModel
    let store: ShelfStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let radius: CGFloat = 22
    private static let outlineInset: CGFloat = 6

    var body: some View {
        ZStack {
            // Always there: put in with the first file, it would fade that
            // file's landing.
            filled
            if store.items.isEmpty {
                dropHint
                    .transition(.opacity)
            }
        }
        .padding(12)
        .frame(width: IslandBasket.size.width, height: IslandBasket.size.height)
        .background(Color.black.opacity(0.35), in: .rect(cornerRadius: Self.radius, style: .continuous))
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius, style: .continuous))
        // Dragged by its body, as a Finder window by its background; the
        // buttons keep their clicks.
        .gesture(WindowDragGesture())
        .overlay {
            // One drop outline, always in the same place, concentric with
            // the basket: grey while an empty basket waits, accent while a
            // file is over it, none on a basket that holds files.
            RoundedRectangle(cornerRadius: Self.radius - Self.outlineInset, style: .continuous)
                .strokeBorder(model.isTargeted ? Color.accentColor : Color.white.opacity(0.3),
                              style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .padding(Self.outlineInset)
                .opacity(model.isTargeted || store.items.isEmpty ? 1 : 0)
                // Gone the moment the file is let go.
                .animation(model.isTargeted ? .easeOut(duration: 0.12) : nil, value: model.isTargeted)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.15), value: store.items.isEmpty)
        .animation(.easeOut(duration: 0.12), value: model.isTargeted)
        // Grows out from under the pointer; leaves quicker than it came.
        .scaleEffect(model.presented || reduceMotion ? 1 : 0.9)
        .opacity(model.presented ? 1 : 0)
        .animation(model.presented ? .spring(duration: 0.2, bounce: 0) : .easeOut(duration: 0.15), value: model.presented)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .onChange(of: store.items.isEmpty) { _, empty in
            // Sent or emptied from the island: the basket's work is done.
            if empty && IslandBasket.shared.receivedDrop { IslandBasket.shared.hide() }
        }
    }

    private var dropHint: some View {
        VStack(spacing: 6) {
            SwapSymbol(name: model.isTargeted ? "tray.and.arrow.down.fill" : "tray", size: 24,
                       color: model.isTargeted ? .accentColor : .secondary)
                .frame(height: 30)
            Text(L10n.basketDropHere)
                .font(.ab(.subheadline, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filled: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L10n.filesCount(store.items.count))
                        .font(.ab(.footnote, weight: .semibold))
                        .contentTransition(.numericText())
                    Text(ByteCountFormatter.string(fromByteCount: store.totalSize, countStyle: .file))
                        .font(.ab(.caption, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                IslandIconButton(systemName: "xmark", label: L10n.close, size: 24) {
                    IslandBasket.shared.hide()
                }
            }
            .modifier(chrome)
            stack
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            ShelfCapsuleButton(
                title: L10n.shelfSend,
                height: 32,
                prominent: true,
                enabled: TransferPopup.shared.canSendShelf
            ) {
                IslandBasket.shared.send()
            }
            .frame(maxWidth: .infinity)
            .modifier(chrome)
        }
    }

    /// The count and the buttons, there once the basket holds something.
    private var chrome: BasketChrome { BasketChrome(shown: !store.items.isEmpty) }

    /// The last few files as a loose pile of thumbnails.
    private var stack: some View {
        let shown = Array(store.items.suffix(3))
        return ZStack {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                let turn = Double(index - (shown.count - 1)) * 6 + (shown.count > 1 ? 3 : 0)
                Image(nsImage: item.thumbnail ?? NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .clipShape(.rect(cornerRadius: 7, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
                    .landing(item, on: .basket)
                    .rotationEffect(.degrees(turn))
                    .offset(x: CGFloat(index - (shown.count - 1)) * 10)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(.spring(duration: 0.22, bounce: 0), value: shown.map(\.id))
    }
}

private struct BasketChrome: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}
