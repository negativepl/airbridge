import SwiftUI
import AppKit
import Observation

// MARK: - Popup presentation state
// Tiny @Observable holding the popup's "is visually presented" flag.
// Driven by `TransferPopup` (the window manager) and observed by
// `TransferPopupView` to drive scale/opacity transitions in SwiftUI.
// This lets the appear/disappear animation happen in SwiftUI (with native
// spring) instead of via NSWindow frame animation, which means the window
// itself stays anchored at the top of the screen — only the content scales.

@Observable
@MainActor
final class TransferPopupPresentation {
    var isPresented: Bool = false
    /// True while the island is on its way out. The geometry differs from
    /// arrival: it is sucked into the notch (genie) rather than shrinking back
    /// the way it came.
    var isExiting: Bool = false
    /// A file drag is hovering over the panel. Set by `IslandDropView` (AppKit),
    /// not by SwiftUI's `.onDrop`: the SwiftUI path activated the app when a
    /// drag lingered, which brought the main window to the front.
    var isDropTargeted: Bool = false
    /// The island shows the file shelf (opened from the peek, by a drag or by
    /// the shortcut). Outranked only by a call and an incoming offer.
    var isShelfOpen: Bool = false
    /// Which half of the shelf is showing: the files or the clipboard history.
    var shelfTab: ShelfTab = .files
    /// Size of the shape the island grows out of on arrival (the peek), or
    /// nil for the usual entrance.
    var entranceOrigin: CGSize?
    /// Size of the shape the island goes back into when it grew out of the
    /// peek: the notch itself (hidden behind it), or a sliver of the top edge.
    var collapseSize: CGSize?
    /// On the way out the island keeps showing what it showed: the services
    /// reset their state right before asking it to hide, and the content
    /// must not swap to the idle one while it goes back into the notch.
    var holdsState: Bool = false
}

// MARK: - IslandDropView
// The panel's content view: an AppKit drag destination hosting the SwiftUI
// island. AppKit drag handling never activates the app or the window, so a
// file can hover here as long as it likes. Accepts file URLs only.

@MainActor
final class IslandDropView: NSView {
    private let presentation: TransferPopupPresentation
    private let onDrop: ([URL]) -> Void

    init(presentation: TransferPopupPresentation, onDrop: @escaping ([URL]) -> Void) {
        self.presentation = presentation
        self.onDrop = onDrop
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(sender).isEmpty else { return [] }
        presentation.isDropTargeted = true
        // A file over the open clipboard: the shelf turns to the files.
        if presentation.isShelfOpen { presentation.shelfTab = .files }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        presentation.isDropTargeted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        presentation.isDropTargeted = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        presentation.isDropTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        presentation.isDropTargeted = false
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }
}

// MARK: - Blur transition
// `AnyTransition` that blurs content as it enters/leaves. Paired with a
// non-bouncy `easeInOut` (no scale, no spring overshoot) it gives the state
// cross-fade a soft, liquid-glass feel without the island pulsing.

private struct BlurTransitionModifier: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.blur(radius: radius)
    }
}

extension AnyTransition {
    static func blurTransition(radius: CGFloat) -> AnyTransition {
        .modifier(
            active: BlurTransitionModifier(radius: radius),
            identity: BlurTransitionModifier(radius: 0)
        )
    }
}

// MARK: - Island shape
// The shell as the hardware notch draws it: square where it meets the top of
// the screen, but flowing out of that edge through two concave "ears", and
// continuous-curvature (G2) corners at the bottom. The ears sit just outside
// the frame on both sides, so the content area keeps the full width.

struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var earRadius: CGFloat

    /// Both radii animate: going back into the notch the shell takes the
    /// notch's own small corners and loses its ears.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, earRadius) }
        set { bottomRadius = newValue.first; earRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        // The corners never outgrow the shape: unclamped, a shell going up
        // into the top edge stopped at the radius's height (13 pt) and could
        // only vanish by fading.
        let r = max(min(bottomRadius, rect.height, rect.width / 2), 0)
        let body = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: r,
            bottomTrailingRadius: r,
            topTrailingRadius: 0,
            style: .continuous
        ).path(in: rect)

        let e = min(earRadius, rect.height / 2)
        guard e > 0 else { return body }
        var ears = Path()
        // Left ear: along the screen edge, then into the side. Control points
        // lie on the edge and the side (35 % in from the corner): the bend is as
        // deep as a circular fillet's, but eases in and out of the straight
        // lines instead of starting with a jump in curvature (squircle-like).
        let k: CGFloat = 0.35
        let tl = CGPoint(x: rect.minX, y: rect.minY)
        ears.move(to: CGPoint(x: tl.x - e, y: tl.y))
        ears.addLine(to: tl)
        ears.addLine(to: CGPoint(x: tl.x, y: tl.y + e))
        ears.addCurve(to: CGPoint(x: tl.x - e, y: tl.y),
                      control1: CGPoint(x: tl.x, y: tl.y + e * k), control2: CGPoint(x: tl.x - e * k, y: tl.y))
        ears.closeSubpath()
        let tr = CGPoint(x: rect.maxX, y: rect.minY)
        ears.move(to: CGPoint(x: tr.x + e, y: tr.y))
        ears.addLine(to: tr)
        ears.addLine(to: CGPoint(x: tr.x, y: tr.y + e))
        ears.addCurve(to: CGPoint(x: tr.x + e, y: tr.y),
                      control1: CGPoint(x: tr.x, y: tr.y + e * k), control2: CGPoint(x: tr.x + e * k, y: tr.y))
        ears.closeSubpath()
        return Path(body.cgPath.union(ears.cgPath))
    }
}

/// The island's outline while it goes back into the notch: the shell keeps
/// its size (nothing is laid out again on the way, which cost frames) and
/// only this outline closes in, top-centred, to the notch's own.
struct CollapseClip: Shape {
    /// Taken off each side, and off the bottom.
    var sideInset: CGFloat
    var bottomInset: CGFloat
    var bottomRadius: CGFloat
    var earRadius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(sideInset, bottomInset), AnimatablePair(bottomRadius, earRadius)) }
        set {
            sideInset = newValue.first.first; bottomInset = newValue.first.second
            bottomRadius = newValue.second.first; earRadius = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let inner = CGRect(x: rect.minX + sideInset, y: rect.minY,
                           width: max(rect.width - sideInset * 2, 0),
                           height: max(rect.height - bottomInset, 0))
        return IslandShape(bottomRadius: bottomRadius, earRadius: earRadius).path(in: inner)
    }
}

// MARK: - NSScreen notch helper

extension NSScreen {
    /// Height of the camera notch on MacBook Pro 14"/16" displays. Returns 0
    /// on displays without a notch. Used to push popup content below the
    /// notch cutout so centered text/icons don't get visually clipped.
    var notchInset: CGFloat {
        if #available(macOS 12.0, *) {
            return safeAreaInsets.top
        }
        return 0
    }
}

// MARK: - TransferPopupView

struct TransferPopupView: View {
    let connectionService: ConnectionService
    let fileTransferService: FileTransferService
    /// Source of the "content arrived from the phone" receipt state.
    let clipboardService: ClipboardService
    /// Top inset for the notch on MacBook Pro 14"/16". Content is pushed down
    /// by this amount so it sits below the notch cutout.
    let notchInset: CGFloat
    /// Drives the appear/disappear scale+opacity animation. Mutated by
    /// TransferPopup (the window manager) inside `withAnimation` blocks.
    let presentation: TransferPopupPresentation
    @AppStorage("islandWidth") private var islandWidth: Double = 560
    @AppStorage("islandHeight") private var islandHeight: Double = 130

    @State private var showComplete = false
    /// The pill (glass + content) is in. Held back when growing out of the
    /// peek until the shell has room; otherwise in from the first frame.
    @State private var contentIn = false
    /// Out of the peek: the shell has grown to its state's size.
    @State private var grown = false
    /// Leaving: the shell is being drawn back into the notch (its real size
    /// and corners animate to the notch's; nothing fades).
    @State private var collapsing = false
    /// The last state shown before leaving began.
    @State private var heldState: TransferPopupState?
    private var isTargeted: Bool { presentation.isDropTargeted }
    /// Rejection/failure shake trigger. The motion starts from 0 (no jump on
    /// the first frame): a fast push out, then an underdamped spring back to
    /// centre that does the oscillating and the decay.
    @State private var shakeTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The island morphs: each state gets its own size, the settings hold
    /// the fully expanded one. Compact for a notice, full for anything with
    /// buttons or a progress bar. The window is always laid out for the
    /// expanded size; the shell animates inside it, pinned to the top.
    private func size(for state: TransferPopupState) -> CGSize {
        let w = islandWidth, h = islandHeight
        switch state {
        case .idle(let connected):
            // A file hovering over the zone: the island opens up to catch it.
            if connected && isTargeted { return CGSize(width: w, height: h) }
            return connected ? CGSize(width: w * 0.70, height: h * 0.86) : CGSize(width: w * 0.66, height: h * 0.80)
        case .incoming:
            return CGSize(width: w, height: h)
        // The transfer lane: one height, so the file name never moves up or
        // down; accepting is a clear widening, the result a narrower settle.
        case .transferring:
            return CGSize(width: w, height: h * 0.90)
        case .waiting:
            return CGSize(width: w * 0.80, height: h * 0.90)
        case .complete:
            return CGSize(width: w * 0.74, height: h * 0.90)
        case .rejected, .failed:
            return CGSize(width: w * 0.88, height: h * 0.90)
        case .headphonePrompt:
            return CGSize(width: w, height: h * 0.90)
        case .clipboardReceived:
            return CGSize(width: w * 0.94, height: h)
        case .incomingCall:
            return CGSize(width: w, height: h)
        case .callInProgress:
            return CGSize(width: w * 0.94, height: h * 0.90)
        case .captureWaiting:
            return CGSize(width: w * 0.88, height: h * 0.90)
        case .shelf:
            return IslandShelfSettings.size(for: presentation.shelfTab, base: w)
        }
    }

    /// Height the window is laid out for: the tallest state the island can take.
    static func layoutHeight(islandHeight: Double) -> CGFloat {
        IslandShelfSettings.isEnabled ? max(islandHeight, IslandShelfSettings.maxHeight) : islandHeight
    }

    /// Width the window is laid out for: the widest state.
    static func layoutWidth(islandWidth: Double) -> CGFloat {
        IslandShelfSettings.isEnabled ? IslandShelfSettings.maxWidth(base: islandWidth) : islandWidth
    }

    /// What the island shows: the live state, or while it leaves, the one
    /// it showed when it was asked to go (see `holdsState`).
    private var state: TransferPopupState {
        presentation.holdsState ? (heldState ?? liveState) : liveState
    }

    private var liveState: TransferPopupState {
        // A ringing call outranks everything: it is the one thing that cannot wait.
        if let call = connectionService.incomingCall {
            return .incomingCall(caller: call.caller, canAnswer: call.canAnswer, canDecline: call.canDecline)
        }
        if let call = connectionService.activeCall {
            return .callInProgress(caller: call.caller, startedAt: call.startedAt, headphonesMoved: call.headphonesMoved)
        }
        if fileTransferService.hasIncomingOffer {
            return .incoming(
                filename: fileTransferService.fileTransferFileName,
                sizeBytes: fileTransferService.incomingOfferFileSize
            )
        }
        if presentation.isShelfOpen {
            return .shelf
        }
        if fileTransferService.isRejected {
            return .rejected(filename: fileTransferService.fileTransferFileName)
        }
        if fileTransferService.isFailed {
            return .failed(filename: fileTransferService.fileTransferFileName)
        }
        if fileTransferService.isWaitingForAccept {
            return .waiting(filename: fileTransferService.fileTransferFileName)
        }
        if showComplete {
            return .complete(
                filename: fileTransferService.fileTransferFileName,
                isReceiving: fileTransferService.isReceivingFile
            )
        }
        // Actively transferring as long as progress is non-zero. We treat
        // 1.0 as still .transferring until `showComplete` flips — otherwise
        // the brief moment when progress hits 1.0 (before the .onChange
        // handler fires) computes to .idle and flashes the drop zone.
        let progress = fileTransferService.fileTransferProgress
        if progress > 0 {
            return .transferring(
                filename: fileTransferService.fileTransferFileName.isEmpty ? "file" : fileTransferService.fileTransferFileName,
                progress: progress,
                isReceiving: fileTransferService.isReceivingFile
            )
        }
        // Accepted, but the upload has not sent its first byte yet. Without
        // this the popup would fall through to the idle drop zone and flash
        // "Drop file here" at someone who just accepted a file.
        if fileTransferService.isAwaitingAcceptedTransfer {
            return .transferring(
                filename: fileTransferService.fileTransferFileName,
                progress: 0,
                isReceiving: true
            )
        }
        // Waiting for a scan or photo this Mac asked for.
        if let capture = fileTransferService.pendingCapture {
            return .captureWaiting(isScan: capture.mode == .scan)
        }
        // Clipboard receipt — a transfer in flight still owns the popup, but
        // an arriving link outranks both the headphone question and idle.
        if let preview = clipboardService.incomingPreview {
            return .clipboardReceived(preview: preview, url: clipboardService.incomingURL)
        }
        // Ask-first headphone prompt — below every transfer state (those
        // take priority over the question) but above idle.
        if connectionService.headphonePromptVisible {
            return .headphonePrompt
        }
        // Nothing active → idle drop zone
        return .idle(connected: connectionService.isConnected)
    }

    /// The island's only colour: a result. Green when a file has gone or
    /// arrived, red when a transfer was refused or broke off; every other
    /// state is the plain glass surface.
    private var statusTone: IslandStatusLight.Tone {
        // A clipboard row just copied: a brief green flash.
        if case .shelf = state, ClipboardHistory.shared.copyFlash { return .success }
        switch state {
        case .complete: return .success
        case .rejected, .failed: return .failure
        default: return .none
        }
    }

    /// The content's own size: the state's shell less the pill's insets and
    /// padding (the notch is added above the pill separately).
    private var contentSize: CGSize {
        let full = size(for: state)
        let inset = Self.pillInset * 2 + 24
        return CGSize(width: max(full.width - inset, 0), height: max(full.height - inset, 0))
    }

    /// Arriving out of the peek (see `TransferPopupPresentation.entranceOrigin`).
    private var grownFromPeek: Bool { presentation.entranceOrigin != nil && !reduceMotion }

    /// The shell's size: the state's own, except while growing out of the
    /// peek (it starts at the peek's size) and going back (it ends at the
    /// notch's). Heights here are below the notch; the frame adds it.
    private var shellSize: CGSize {
        let full = size(for: state)
        // Growing out of the peek (and back into the notch) the shell's real
        // size animates, not a scale; `grown` is flipped in withAnimation by
        // the view itself (onAppear / onChange of isExiting).
        guard grownFromPeek, !grown else { return full }
        if let origin = presentation.entranceOrigin {
            return CGSize(width: origin.width, height: max(origin.height - notchInset, 0))
        }
        return full
    }

    /// The island's one surface, in every state: Liquid Glass under a black
    /// veil that is opaque at the notch (so the top is one with it) and thins
    /// out toward the bottom edge, where the desktop shows through.
    private var glassShell: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            // Opaque only as far as the notch itself; the veil has thinned
            // by the time the pill (and its buttons) starts, 16 pt lower.
            let solid = min(0.8, max(notchInset, 8) / h)
            let thinned = min(0.9, solid + Self.pillInset / h)
            ZStack {
                Color.clear
                    .glassEffect(.regular, in: shellShape)
                shellShape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: solid),
                            .init(color: .black.opacity(0.62), location: thinned),
                            .init(color: .black.opacity(0.18), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            }
        }
    }

    private var isIdleConnected: Bool {
        if case .idle(let connected) = state { return connected }
        return false
    }

    /// Stable identity for the state TYPE — changes only when the popup
    /// switches kinds (idle→waiting→transferring→etc.). Does NOT change
    /// when `fileTransferProgress` updates, so progress ticks don't cause
    /// the view to re-mount and kill the transition.
    private var stateKind: Int {
        switch state {
        case .idle: return 0
        case .incoming: return 1
        case .waiting: return 2
        case .transferring: return 3
        case .complete: return 4
        case .rejected: return 5
        case .headphonePrompt: return 6
        case .failed: return 7
        case .clipboardReceived: return 8
        case .incomingCall: return 9
        case .callInProgress: return 10
        case .captureWaiting: return 11
        case .shelf: return 12
        }
    }

    /// Waiting, transferring and complete are one row whose parts change in
    /// place (Live Activity continuity): the name never fades, the ring
    /// fills. Every other state still swaps as a whole with `stateTransition`.
    private var contentIdentity: Int {
        switch state {
        case .waiting, .transferring, .complete: return 100
        default: return stateKind
        }
    }

    private static func laneParameters(_ state: TransferPopupState)
        -> (phase: TransferPhase, name: String, progress: Double, isReceiving: Bool) {
        switch state {
        case .transferring(let name, let progress, let receiving): (.moving, name, progress, receiving)
        case .complete(let name, let receiving): (.done, name, 1, receiving)
        default: (.waiting, state.filename, 0, false)
        }
    }

    private var isTransferComplete: Bool {
        if case .complete = state { return true }
        return false
    }

    /// Content view for the current state. Extracted as a `@ViewBuilder`
    /// so `.id(stateKind)` can be applied to the whole result — that's
    /// what lets SwiftUI treat each state as a distinct view and actually
    /// fire the `.transition(...)` on add/remove.
    @ViewBuilder
    private func contentForState(_ state: TransferPopupState) -> some View {
        switch state {
        case .idle(let connected):
            idleView(connected: connected)
        case .incoming(let name, let size):
            incomingView(name: name, size: size)
        // One branch for the whole lane: separate `case`s are separate
        // branches of the builder, and SwiftUI would rebuild (and blur-swap)
        // the row on every phase change despite the shared `.id`.
        case .waiting, .transferring, .complete:
            let lane = Self.laneParameters(state)
            transferLane(phase: lane.phase, name: lane.name, progress: lane.progress, isReceiving: lane.isReceiving)
        case .rejected(let name):
            rejectedView(name: name)
        case .failed(let name):
            failedView(name: name)
        case .headphonePrompt:
            headphonePromptView()
        case .clipboardReceived(let preview, let url):
            clipboardReceivedView(preview: preview, url: url)
        case .incomingCall(let caller, let canAnswer, let canDecline):
            incomingCallView(caller: caller, canAnswer: canAnswer, canDecline: canDecline)
        case .callInProgress(let caller, let startedAt, let headphonesMoved):
            callInProgressView(caller: caller, startedAt: startedAt, headphonesMoved: headphonesMoved)
        case .captureWaiting(let isScan):
            captureWaitingView(isScan: isScan)
        case .shelf:
            IslandShelfView(
                store: ShelfStore.shared,
                tab: presentation.shelfTab,
                isConnected: connectionService.isConnected,
                isTargeted: isTargeted
            ) {
                // The shelf hands over to the transfer states as one batch.
                presentation.isShelfOpen = false
                ShelfStore.shared.sendAll(using: fileTransferService)
            }
        }
    }

    /// Outer island shape: square top corners (flush with the screen edge /
    /// notch), rounded bottom corners.
    /// Inset of the glass pill inside the shell, on the sides and the bottom.
    static let pillInset: CGFloat = 16
    /// Shell and pill corners are concentric: inner radius = outer − inset, so
    /// the gap between them is the same in the corners as along the edges.
    static let shellRadius: CGFloat = 34
    static let pillRadius: CGFloat = shellRadius - pillInset
    static let islandShape = IslandShape(bottomRadius: shellRadius, earRadius: 16)
    /// The notch's own outline, which the shell ends in when it goes back
    /// (small bottom corners, no ears beside it on the menu bar).
    static let notchShape = IslandShape(bottomRadius: 9, earRadius: 0)
    private var shellShape: IslandShape { Self.islandShape }

    /// The outline the shell is clipped to: its own, or going back, the
    /// notch's (see `CollapseClip`).
    private func clip(for size: CGSize) -> CollapseClip {
        let open = CollapseClip(sideInset: 0, bottomInset: 0,
                                bottomRadius: Self.islandShape.bottomRadius, earRadius: Self.islandShape.earRadius)
        guard collapsing, let target = presentation.collapseSize else { return open }
        return CollapseClip(sideInset: max((size.width - target.width) / 2, 0),
                            bottomInset: max(size.height + notchInset - target.height, 0),
                            bottomRadius: Self.notchShape.bottomRadius, earRadius: Self.notchShape.earRadius)
    }

    var body: some View {
        let islandSize = shellSize
        Group {
            ZStack {
                // Layer 1: the shell. Square TOP corners hang flush with the
                // screen edge / notch; only the bottom corners are rounded.
                glassShell

                // Layer 2: the status light — the only colour, and only for
                // a result (see `statusTone`).
                IslandStatusLight(tone: statusTone, reduceMotion: reduceMotion,
                                  successLag: isTransferComplete ? 0.12 : 0)
                    // Out with the collapse: no green smear drawn into the notch.
                    .opacity(collapsing ? 0 : 1)
                    .allowsHitTesting(false)

                // Going back, the glass turns into the notch's black as the
                // shell closes in on it (the pill rises into it above this).
                shellShape.fill(.black)
                    .opacity(collapsing ? 1 : 0)
                    .allowsHitTesting(false)

                // Layer 3: inner pill — glass material hosting the content.
                // `.id(stateKind)` + `.transition(...)` so SwiftUI mounts/
                // unmounts per state, firing the morph. Its own glass
                // container: the shelf's glass shell (layer 1) must stay a
                // separate surface, not merge with the pill.
                GlassEffectContainer(spacing: 0) {
                ZStack {
                    // Laid out at the state's final size. Between unrelated
                    // states the row is swapped whole; inside the transfer
                    // lane (one identity) the frame animates with the shell,
                    // so the leading glyph and name ride its edges instead of
                    // being rebuilt.
                    contentForState(state)
                        .frame(width: contentSize.width, height: contentSize.height)
                        .id(contentIdentity)
                        .transition(reduceMotion ? .opacity : Self.stateTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Growing out of the peek, the black shell is there from the
                // first frame (it continues the peek); the content comes in
                // once the shell has room for it, settling down from above
                // like the island itself. (On the content, not the pill: the
                // glass container ignores opacity on the pill.)
                .opacity(contentIn ? 1 : 0)
                .offset(y: contentIn || reduceMotion ? 0 : -8)
                .blur(radius: contentIn ? 0 : 6)
                .padding(12)
                // The pill clips its content: while the shell shrinks, the
                // leaving content stays inside the glass instead of spilling
                // past its edge.
                .clipShape(.rect(cornerRadius: Self.pillRadius, style: .continuous))
                .glassEffect(
                    // Growing out of the peek the shell is plain black (the
                    // notch coming down); the glass materialises with the
                    // content, once the shell is open. Not interactive: the
                    // pill is a surface, not a control, so a click on it must
                    // not bounce it (its buttons react on their own).
                    !contentIn ? .identity
                        : (isTargeted && isIdleConnected
                            ? .regular.tint(.accentColor)
                            : .regular),
                    in: .rect(cornerRadius: Self.pillRadius, style: .continuous)
                )
                }
                // Leaving, the pill rises with the shell's bottom edge and is
                // taken into the notch, instead of fading where it stands.
                .offset(y: collapsing ? -size(for: state).height : 0)
                .padding(EdgeInsets(top: Self.pillInset + notchInset, leading: Self.pillInset,
                                    bottom: Self.pillInset, trailing: Self.pillInset))
            }
            // The shell morphs between the per-state sizes with a spring
            // (interruptible: a state change mid-morph retargets, no restart).
            .frame(width: islandSize.width, height: islandSize.height + notchInset)
            // Nothing leaves the shell: while it is smaller than the pill's
            // own insets (growing out of the peek, going back into the
            // notch) the pill would otherwise spill out below it as a grey box.
            .clipShape(clip(for: islandSize))
            // Black overscan glued to the island's top edge, extending upward
            // off-screen, so no sliver of desktop ever shows above the shell.
            // It scales/fades WITH the island on hide.
            .background(alignment: .top) {
                Color.black
                    .frame(width: islandSize.width + shellShape.earRadius * 2, height: 120)
                    .offset(y: -120)
            }
            // No shadow: it reached past the window's padding and was cut
            // into a square; the glass has its own edge.
        }
        // Rejection / failure shake: sideways only. No rotation — Liquid
        // Glass renders mirrored artefacts when rotated, and a tilt pushed
        // the shell past the panel's edge where it got clipped. The swing is
        // sized to stay inside the panel's side padding.
        // With Reduce Motion the trigger never changes, so the shake never runs.
        .keyframeAnimator(initialValue: CGFloat(0), trigger: reduceMotion ? 0 : shakeTrigger) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                // A quick push, then a fast, underdamped spring back: period
                // ~0.12 s gives three brisk swings that die out inside ~0.4 s
                // (a slower period read as bobbing, not a "no").
                CubicKeyframe(16, duration: 0.04)
                SpringKeyframe(0, duration: 0.36, spring: Spring(response: 0.12, dampingRatio: 0.3))
            }
        }
        // Wyspa ma zawsze czarną skorupę (jak notch), więc jej wnętrze musi
        // renderować się w ciemnym schemacie niezależnie od motywu systemu —
        // inaczej na jasnym motywie glass robi się mleczny, a tekst czarny.
        .environment(\.colorScheme, .dark)
        // Entrance: the shell grows out of the notch — scale anchored at the
        // TOP, so the bounce lands on the bottom and the sides while the top
        // edge never moves (no gap above it). No vertical offset here on
        // purpose: an offset overshoot would pull the top edge off the screen
        // edge. Blur and opacity ride along.
        // Two springs, two axes: height bounces more and settles later than
        // width, so the shell lands like something with give in it instead
        // of a uniform zoom. Opacity and blur clear quickly and without
        // bounce, so they never smear the overshoot.
        .modifier(IslandEntrance(
            presented: presentation.isPresented || reduceMotion,
            exiting: presentation.isExiting && !reduceMotion,
            sizeAnimated: grownFromPeek || (presentation.isExiting && !reduceMotion)
        ))
        // No fade on the way out: the shell ends exactly over the notch
        // (black on black) and the window goes then. Reduce Motion fades.
        .opacity(presentation.isPresented || (grownFromPeek && !presentation.isExiting)
                 || (presentation.isExiting && !reduceMotion) ? 1.0 : 0.0)
        // Arrival: opacity clears fast. Exit: it holds while the shell is being
        // drawn into the notch and only goes at the very end (genie).
        .animation(
            reduceMotion ? .easeOut(duration: 0.2)
                : (presentation.isExiting ? .easeOut(duration: 0.08).delay(0.16) : .easeOut(duration: 0.12)),
            value: presentation.isPresented
        )
        .padding(.horizontal, Self.windowPadding)
        .padding(.top, Self.windowPadding)
        // TOP-align (not center) so the island's top edge stays pinned to the
        // screen edge / notch; the extra room spills to the bottom and sides.
        .frame(
            width: Self.layoutWidth(islandWidth: islandWidth) + Self.windowPadding * 2,
            height: Self.layoutHeight(islandHeight: islandHeight) + notchInset + Self.windowPadding * 2,
            alignment: .top
        )
        .contentShape(Rectangle())
        // Shell size, content and light ride one transaction per change of
        // state; accepting and landing get their own springs (see
        // `stateAnimation`). Keyed on the state KIND so progress ticks never
        // restart it.
        .animation(stateAnimation, value: stateKind)
        // Drag-over: the idle island opens up (and closes again) with a
        // livelier spring. On the shelf nothing changes size, and the drop
        // itself (targeting ends as the file lands) must not bounce.
        .animation(reduceMotion ? .easeOut(duration: 0.2)
                   : (presentation.isShelfOpen ? .easeOut(duration: 0.2) : .spring(duration: 0.25, bounce: 0.25)),
                   value: isTargeted)
        // Files ⇄ clipboard: the shell changes size and the content cross-fades.
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.22, bounce: 0), value: presentation.shelfTab)
        .onAppear {
            // Popup just became visible — kick off the spring-in animation
            // from inside the view (this is the canonical SwiftUI pattern;
            // doing it externally via withAnimation in show() races with the
            // first render and the interpolation gets skipped).
            // The per-property animations live on the modifiers
            // (IslandEntrance, opacity); this just flips the flag.
            presentation.isPresented = true
            heldState = liveState
            if grownFromPeek {
                withAnimation(.spring(duration: 0.3, bounce: 0.1)) { grown = true }
                withAnimation(.easeOut(duration: 0.16).delay(0.12)) { contentIn = true }
            } else {
                contentIn = true
            }
            // Idle auto-hide countdown (also for a clipboard receipt)
            if state.autoHides {
                TransferPopup.shared.resetIdleAutoHideTimer()
            } else {
                TransferPopup.shared.cancelIdleAutoHide()
            }
        }
        .onChange(of: state) { _, newState in
            switch newState {
            case .rejected, .failed:
                shakeTrigger += 1
            default: break
            }
            // Any activity (incoming offer, waiting, transferring, etc.)
            // cancels the idle auto-hide. Returning to idle, or showing a
            // clipboard receipt, (re)starts it — a receipt never holds the island.
            if newState.autoHides {
                if isTargeted {
                    TransferPopup.shared.cancelIdleAutoHide()
                } else {
                    TransferPopup.shared.resetIdleAutoHideTimer()
                }
            } else {
                TransferPopup.shared.cancelIdleAutoHide()
            }
        }
        .onChange(of: liveState) { _, newState in
            if !presentation.holdsState { heldState = newState }
        }
        .onChange(of: presentation.isExiting) { _, exiting in
            // Leaving: content, outline, black fill and the status light go
            // together on one curve into the notch (the reverse of growing
            // out of it).
            guard exiting, !reduceMotion else { return }
            // Starts briskly and keeps its speed to the end: an ease-out
            // tail would leave a sliver crawling under the notch; the last
            // stretch happens behind it anyway.
            // Only the outline and transforms move (no layout per frame);
            // the open shelf travels further and gets a little longer.
            withAnimation(.timingCurve(0.35, 0, 0.5, 0.95, duration: presentation.isShelfOpen ? 0.26 : 0.22)) { collapsing = true }
        }
        .onChange(of: presentation.isDropTargeted) { _, targeted in
            // While a file is hovering over the drop zone, suppress the
            // idle auto-hide — the user is clearly trying to drop.
            // When the drag leaves, restart the countdown (if still idle).
            if targeted {
                TransferPopup.shared.cancelIdleAutoHide()
            } else if state.autoHides {
                TransferPopup.shared.resetIdleAutoHideTimer()
            }
        }
        .onChange(of: fileTransferService.fileTransferProgress) { _, new in
            if new >= 1.0 {
                // The ring closes on 1.0 (0.25 s), then the result lands; the
                // service plays the chime after the same hold.
                Task { @MainActor in
                    try? await Task.sleep(for: Self.landingHold)
                    if fileTransferService.fileTransferProgress >= 1.0 {
                        showComplete = true
                    }
                }
            } else if new == 0 {
                showComplete = false
            }
        }
    }

    static let windowPadding: CGFloat = 40

    /// Timing of a state change. Product UI stays inside ~300 ms; a hair of
    /// bounce keeps the shell physical without a visible wobble.
    static let stateSpring: Animation = .spring(duration: 0.3, bounce: 0.12)
    /// The phone (or the user) accepted: the island opens with a little give.
    static let acceptSpring: Animation = .spring(duration: 0.42, bounce: 0.22)
    /// The result settles into the smaller island: calmer and a touch longer.
    static let landSpring: Animation = .spring(duration: 0.38, bounce: 0.1)
    /// Progress 1.0 → result: long enough for the ring to close (0.25 s).
    /// The service delays the chime by the same amount.
    static let landingHold: Duration = .milliseconds(260)

    /// The animation for a change of state kind. `.animation(_:value:)` takes
    /// the one from the body holding the new value, so the target state picks it.
    private var stateAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.2) }
        switch state {
        case .transferring: return Self.acceptSpring   // from waiting, or from incoming
        case .complete:     return Self.landSpring
        default:            return Self.stateSpring
        }
    }

    /// Whole-row swap between unrelated states. The transfer lane (waiting,
    /// transferring, complete) never uses it: its parts change in place.
    /// Asymmetric on purpose: the new content
    /// materialises with a soft spring (blur + a hair of scale, inside the
    /// clipped glass pill so the shell never bumps), the old one leaves fast.
    /// Slow where the user reads, fast where the system moves on.
    /// One animation drives both the shell morph and this swap (see the
    /// `.animation(value: stateKind)` on the body): per-transition animations
    /// left both sides frozen mid-flight when states changed in quick
    /// succession (offer → transfer), so the asymmetry lives in the values.
    /// The parts of a state do not stagger: the island changes state many
    /// times a day, and one entrance per container is enough. The glyph's own
    /// symbol effect is the only accent, landing with the swap.
    static let stateTransition: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .blurTransition(radius: 8)),
        removal: .opacity
            .combined(with: .blurTransition(radius: 6))
            .combined(with: .scale(scale: 0.97, anchor: .center))
    )

    // MARK: - Subviews per state
    //
    // Every state is the same row: a state glyph in a fixed 40 pt column, a
    // text stack, and the controls pinned to the trailing edge as round icon
    // buttons (✓ accept / confirm, ✕ reject / cancel / close, ↗ open). Same
    // places in every state, so the eye never has to search.

    @ViewBuilder
    private func islandRow<Glyph: View, Texts: View, Controls: View>(
        @ViewBuilder glyph: () -> Glyph,
        @ViewBuilder texts: () -> Texts,
        @ViewBuilder controls: () -> Controls
    ) -> some View {
        HStack(spacing: 16) {
            glyph()
                .frame(width: 40, alignment: .center)
            texts()
            Spacer(minLength: 12)
            HStack(spacing: 10) { controls() }
        }
    }

    private func glyph(_ systemName: String, size: CGFloat = 28, color: Color = .primary) -> some View {
        Image(systemName: systemName)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(color)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.ab(.footnote, weight: .medium)).foregroundStyle(.secondary)
    }

    private func headline(_ text: String, lines: Int = 1) -> some View {
        Text(text)
            .font(.ab(.callout, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(lines)
            .truncationMode(.middle)
    }

    @ViewBuilder
    private func idleView(connected: Bool) -> some View {
        if connected {
            islandRow {
                Image(systemName: isTargeted ? "tray.and.arrow.down.fill" : "arrow.down.doc")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.pulse, options: .repeating, isActive: !isTargeted)
                    .symbolEffect(.bounce, value: isTargeted)
            } texts: {
                Text(isTargeted ? (L10n.isPL ? "Puść, aby wysłać" : "Release to send") : L10n.dropFileHere)
                    .font(.ab(.title3, weight: .semibold))
                    .foregroundStyle(.primary)
                    .contentTransition(.opacity)
            } controls: {
                // Put the drop zone away now instead of waiting out the countdown.
                IslandIconButton(systemName: "xmark", label: L10n.close) {
                    TransferPopup.shared.hide(delay: 0)
                }
            }
        } else {
            islandRow {
                glyph("wifi.slash", color: .secondary)
            } texts: {
                Text(L10n.noDeviceConnected)
                    .font(.ab(.title3, weight: .semibold))
                    .foregroundStyle(.secondary)
            } controls: {
                IslandIconButton(systemName: "xmark", label: L10n.close) {
                    TransferPopup.shared.hide(delay: 0)
                }
            }
        }
    }

    private func incomingView(name: String, size: Int64) -> some View {
        islandRow {
            glyph("arrow.down.doc.fill").symbolEffect(.bounce, value: name)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(L10n.isPL ? "Przychodzący plik" : "Incoming file")
                headline(name)
                Text(formatBytes(size))
                    .font(.ab(.footnote))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: L10n.isPL ? "Odrzuć" : "Reject") {
                fileTransferService.rejectIncomingOffer()
            }
            IslandIconButton(systemName: "checkmark", label: L10n.isPL ? "Akceptuj" : "Accept", prominent: true) {
                fileTransferService.acceptIncomingOffer()
            }
        }
    }

    /// "Sending" — or "Sending 2 of 3" while a batch is on the wire.
    private func transferCaption(isReceiving: Bool) -> String {
        if isReceiving { return L10n.isPL ? "Odbieram" : "Receiving" }
        let count = fileTransferService.batchCount
        let position = fileTransferService.batchPosition
        guard count > 1, position > 0 else { return L10n.isPL ? "Wysyłam" : "Sending" }
        return L10n.isPL ? "Wysyłam \(position) z \(count)" : "Sending \(position) of \(count)"
    }

    /// A trailing control arriving only after the previous one has gone: no
    /// double exposure in the same slot, and no blur.
    private static let slotTransition: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.85, anchor: .trailing))
            .animation(.easeOut(duration: 0.18).delay(0.08)),
        removal: .opacity.combined(with: .scale(scale: 0.85, anchor: .trailing))
            .animation(.easeIn(duration: 0.10))
    )

    private var slot: AnyTransition { reduceMotion ? .opacity : Self.slotTransition }

    private var captionTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: reduceMotion ? 0.15 : 0.16).delay(0.1)),
            removal: .opacity.animation(.easeIn(duration: 0.1))
        )
    }

    /// Waiting, transferring and complete as one row (see `contentIdentity`):
    /// the ring and the name persist; only the glyph, caption and trailing
    /// slot change.
    private func transferLane(phase: TransferPhase, name: String, progress: Double, isReceiving: Bool) -> some View {
        let received = phase == .done && isReceiving ? fileTransferService.lastReceivedFileURL : nil
        return islandRow {
            TransferRing(phase: phase, progress: progress, isReceiving: isReceiving)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                // The old caption leaves before the new one arrives: two
                // different words faded over each other read as a smudge.
                // Keyed on the phase, so the time left updates in place.
                ZStack(alignment: .leading) {
                    Text(laneCaption(phase, isReceiving: isReceiving))
                        .font(.ab(.footnote, weight: phase == .done ? .semibold : .medium))
                        .foregroundStyle(phase == .done ? .primary : .secondary)
                        .id(phase)
                        .transition(captionTransition)
                }
                headline(received?.lastPathComponent ?? name)
                    .contentTransition(.opacity)
                    // A batch's next file: a soft swap, not a cut.
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: name)
            }
        } controls: {
            ZStack(alignment: .trailing) {
                switch phase {
                case .waiting:
                    IslandIconButton(systemName: "xmark", label: L10n.isPL ? "Anuluj" : "Cancel") {
                        fileTransferService.cancelPendingTransfer()
                    }
                    .transition(slot)
                case .moving:
                    let percent = Int(progress * 100)
                    Text("\(percent)%")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(width: 76, alignment: .trailing)
                        // Digits change crisply: progress ticks faster than any
                        // roll could finish, so a rolling number was always mid-blur.
                        // The ring carries the motion.
                        .transition(slot)
                case .done:
                    if received != nil {
                        // Show in Finder (selected) beside Open: opening a
                        // photo starts Preview, which is not always wanted.
                        HStack(spacing: 10) {
                            IslandIconButton(systemName: "folder", label: L10n.isPL ? "Pokaż w Finderze" : "Show in Finder") {
                                fileTransferService.revealLastReceivedFile()
                                TransferPopup.shared.hide(delay: 0)
                            }
                            IslandIconButton(systemName: "arrow.up.forward.app", label: L10n.isPL ? "Otwórz" : "Open", prominent: true) {
                                fileTransferService.openLastReceivedFile()
                                TransferPopup.shared.hide(delay: 0)
                            }
                        }
                        .transition(slot)
                    }
                }
            }
        }
    }

    /// One caption line for the lane; time left rides along while sending.
    private func laneCaption(_ phase: TransferPhase, isReceiving: Bool) -> String {
        switch phase {
        case .waiting:
            return L10n.isPL ? "Czekam na akceptację…" : "Waiting for acceptance…"
        case .moving:
            let base = transferCaption(isReceiving: isReceiving)
            let eta = fileTransferService.transferEta
            guard eta > 0 else { return base }
            let left = eta > 60 ? "\(eta / 60) min \(eta % 60) s" : "\(eta) s"
            return L10n.isPL ? "\(base), pozostało \(left)" : "\(base), \(left) left"
        case .done:
            if isReceiving { return L10n.isPL ? "Plik odebrany" : "File received" }
            return fileTransferService.batchCount > 1
                ? (L10n.isPL ? "Pliki wysłane" : "Files sent")
                : (L10n.isPL ? "Plik wysłany" : "File sent")
        }
    }

    private func rejectedView(name: String) -> some View {
        islandRow {
            glyph("xmark.circle.fill").symbolEffect(.bounce, value: name)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.isPL ? "Przesyłanie odrzucone" : "Transfer rejected")
                    .font(.ab(.headline, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(name).font(.ab(.subheadline)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        } controls: {
            EmptyView()
        }
    }

    private func failedView(name: String) -> some View {
        islandRow {
            glyph("exclamationmark.triangle.fill").symbolEffect(.bounce, value: name)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.isPL ? "Przesyłanie nie powiodło się" : "Transfer failed")
                    .font(.ab(.headline, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(name).font(.ab(.subheadline)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        } controls: {
            EmptyView()
        }
    }

    /// Ask-first: playback started on this Mac while the phone holds idle
    /// headphones. One click confirms — nothing moves until then.
    private func headphonePromptView() -> some View {
        islandRow {
            glyph("headphones").symbolEffect(.bounce)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(L10n.isPL ? "Słuchawki" : "Headphones")
                headline(L10n.isPL ? "Przełączyć na Maca?" : "Switch to this Mac?")
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: L10n.isPL ? "Nie teraz" : "Not now") {
                connectionService.dismissHeadphonePrompt()
            }
            IslandIconButton(systemName: "checkmark", label: L10n.isPL ? "Przełącz" : "Switch", prominent: true) {
                connectionService.confirmHeadphoneSwitch()
            }
        }
    }

    /// A call ringing on the phone, laid out like a phone's call banner:
    /// Decline on the left, who is calling in the middle, Answer on the right.
    /// Both buttons wiggle while it rings. They press the same buttons on the
    /// phone's call notification; the call itself stays on the phone.
    private func incomingCallView(caller: String, canAnswer: Bool, canDecline: Bool) -> some View {
        HStack(spacing: 16) {
            callButtonSlot(visible: canDecline) {
                IslandIconButton(systemName: "phone.down.fill", label: L10n.callDecline, tint: .red, ringing: true) {
                    connectionService.declineCall()
                }
            }
            VStack(spacing: 3) {
                caption(L10n.callIncoming)
                headline(caller.isEmpty ? L10n.callUnknownCaller : caller)
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            callButtonSlot(visible: canAnswer) {
                IslandIconButton(systemName: "phone.fill", label: L10n.callAnswer, tint: .green, ringing: true) {
                    connectionService.answerCall()
                }
            }
        }
    }

    /// Keeps the caller centred when the phone offers only one of the buttons.
    @ViewBuilder
    private func callButtonSlot<B: View>(visible: Bool, @ViewBuilder button: () -> B) -> some View {
        if visible { button() } else { Color.clear.frame(width: 36, height: 36) }
    }

    /// Waiting for the phone: the scanner or camera is open there.
    private func captureWaitingView(isScan: Bool) -> some View {
        islandRow {
            glyph(isScan ? "doc.viewfinder" : "camera.viewfinder").symbolEffect(.pulse, options: .repeating)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(isScan ? L10n.captureScanWaiting : L10n.capturePhotoWaiting)
                headline(L10n.captureOnPhone)
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: L10n.cancel) {
                fileTransferService.cancelCapture()
            }
        }
    }

    /// Answered here: a live voice waveform, who is on the line and for how
    /// long, and End on the right where Answer was. The headphone note (if
    /// they moved) gives way to the timer after a few seconds of the call.
    private func callInProgressView(caller: String, startedAt: Date, headphonesMoved: Bool) -> some View {
        islandRow {
            glyph("waveform", color: .green)
                .symbolEffect(.variableColor.iterative.dimInactiveLayers.reversing, options: .repeating,
                              isActive: !reduceMotion)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                headline(caller.isEmpty ? L10n.callUnknownCaller : caller)
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    let showHeadphones = headphonesMoved && context.date.timeIntervalSince(startedAt) < 4
                    Text("\(showHeadphones ? L10n.callHeadphonesMoved : L10n.callOnPhone)  \(startedAt, style: .timer)")
                        .monospacedDigit()
                        .font(.ab(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(.smooth(duration: 0.25), value: showHeadphones)
                }
            }
        } controls: {
            IslandIconButton(systemName: "phone.down.fill", label: L10n.callEnd, tint: .red) {
                connectionService.endCall()
            }
        }
    }

    /// Receipt for content synced from the phone: it is already on the
    /// pasteboard, this only makes that visible (so no "copy" — there is
    /// nothing left to copy). A plain web link also gets a one-click Open.
    private func clipboardReceivedView(preview: String, url: URL?) -> some View {
        let isLink = url != nil
        return islandRow {
            glyph(isLink ? "link" : "doc.on.clipboard.fill").symbolEffect(.bounce, value: preview)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(isLink ? L10n.clipboardReceivedLinkTitle : L10n.clipboardReceivedTitle)
                if let url {
                    // Domain leads — it is what tells you where the link goes.
                    headline(ClipboardService.linkHost(url))
                    if let detail = ClipboardService.linkDetail(url) {
                        Text(detail).font(.ab(.footnote)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                } else {
                    headline(preview, lines: 2)
                }
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: L10n.close) {
                dismissClipboardReceipt()
            }
            if isLink {
                IslandIconButton(systemName: "arrow.up.right", label: L10n.clipboardOpenLink, prominent: true) {
                    clipboardService.openIncomingURL()
                }
            }
        }
        // The whole receipt is a target: a click anywhere puts it away, the
        // panel is non-activating so Escape only works while the app is frontmost.
        .contentShape(Rectangle())
        .onTapGesture { dismissClipboardReceipt() }
    }

    private func dismissClipboardReceipt() {
        clipboardService.dismissIncomingPreview()
        TransferPopup.shared.hide(delay: 0)
    }

    // MARK: - Helpers

    private func formatBytes(_ size: Int64) -> String {
        if size > 1024 * 1024 { return String(format: "%.1f MB", Double(size) / (1024.0 * 1024.0)) }
        if size > 1024 { return String(format: "%.0f KB", Double(size) / 1024.0) }
        return "\(size) B"
    }
}

// MARK: - IslandIconButton
// The island's one control: a 36 pt round glass button with a symbol. The
// prominent one (accept / confirm / open) is tinted with the accent; the
// plain one (reject / cancel / close) is clear glass. Press feedback is a
// 0.94 scale, 120 ms — the interface heard you.

struct IslandIconButton: View {
    let systemName: String
    let label: String
    var size: CGFloat = 36
    var prominent: Bool = false
    /// A colour of its own (green Answer, red Decline); implies prominent.
    var tint: Color? = nil
    /// Wiggles its symbol on repeat, like a ringing phone (off with Reduce Motion).
    var ringing: Bool = false
    /// The current one of a set (the shelf half showing): accent symbol on
    /// a dark accent disc, like a selected toolbar item.
    var selected: Bool = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 15 / 36, weight: .bold))
                .foregroundStyle(selected ? Color.accentColor : (prominent || tint != nil ? Color.white : Color.primary))
                .symbolEffect(.wiggle, options: .repeating, isActive: ringing && !reduceMotion)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // A coloured action (Answer / Decline) is a solid disc, as on Apple's
        // call screen: a glass tint is too faint to tell green from red.
        .background {
            if let tint { Circle().fill(tint.gradient) }
            else if selected { Circle().fill(Color.accentColor.opacity(0.24)) }
        }
        .glassEffect(
            tint != nil || selected ? .identity
                : (prominent ? .regular.tint(Color.accentColor).interactive() : .regular.interactive()),
            in: .circle
        )
        .scaleEffect(pressed ? 0.94 : 1)
        .animation(.easeOut(duration: 0.12), value: pressed)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in pressed = false }
        )
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - IslandEntrance
// Entrance/exit geometry of the shell. Scale anchored at the TOP so the top
// edge never leaves the screen edge: all the overshoot lands on the bottom
// and the sides. Height and width get their own springs (different bounce,
// different settle) so the arrival has give; leaving uses no bounce.

private struct IslandEntrance: ViewModifier {
    let presented: Bool
    /// Genie exit: the shell is drawn into the notch — width collapses to
    /// about the notch's width first, height follows, all anchored at the
    /// top centre so it converges on the notch itself.
    let exiting: Bool
    /// Out of the peek and back the shell's frame animates instead (see
    /// `shellSize`): no scale, no blur here.
    var sizeAnimated = false

    private var hiddenScaleX: CGFloat { sizeAnimated ? 1 : (exiting ? 0.34 : 0.88) }
    private var hiddenScaleY: CGFloat { sizeAnimated ? 1 : (exiting ? 0.10 : 0.62) }

    func body(content: Content) -> some View {
        content
            // Arrival ~0.3 s, height a beat behind width for the give; leaving
            // is shorter and flat (the user has moved on).
            .scaleEffect(x: 1.0, y: presented ? 1.0 : hiddenScaleY, anchor: .top)
            .animation(
                presented ? .spring(duration: 0.26, bounce: 0.18)
                    : (exiting ? .spring(duration: 0.22, bounce: 0) : .spring(duration: 0.18, bounce: 0)),
                value: presented
            )
            .scaleEffect(x: presented ? 1.0 : hiddenScaleX, y: 1.0, anchor: .top)
            .animation(
                presented ? .spring(duration: 0.24, bounce: 0.1)
                    : (exiting ? .spring(duration: 0.2, bounce: 0) : .spring(duration: 0.18, bounce: 0)),
                value: presented
            )
            .blur(radius: presented || sizeAnimated ? 0 : (exiting ? 14 : 10))
            .animation(presented ? .easeOut(duration: 0.12) : .easeOut(duration: 0.16), value: presented)
    }
}

// MARK: - IslandStatusLight
// The island's only colour, and only for a result: light rising from the
// bottom edge (a soft band inside it and a bright rim on it), green when a
// file has gone or arrived, red when a transfer was refused or broke off.
// It flashes in fast (the system reacting) and settles slowly to a low glow
// that stays while the result is on screen (asymmetric: in 0.14 s, out
// 0.9 s). With Reduce Motion it fades in and out without the flash.

/// The transfer lane's phases (file scope so TransferRing can see it).
private enum TransferPhase: Hashable { case waiting, moving, done }

/// The lane's glyph: an empty track while waiting, filling with progress,
/// closing into a white disc with the checkmark. Same diameter as
/// IslandIconButton (36 pt), so it reads as one family in the row.
private struct TransferRing: View {
    let phase: TransferPhase
    let progress: Double
    let isReceiving: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbol: String {
        switch phase {
        case .waiting: "hourglass"
        case .moving: isReceiving ? "arrow.down" : "arrow.up"
        case .done: "checkmark"
        }
    }

    var body: some View {
        let done = phase == .done
        let fill = done ? 1 : (phase == .moving ? max(progress, 0.02) : 0)
        ZStack {
            Circle().inset(by: 1.5)
                .stroke(Color.primary.opacity(phase == .waiting ? 0.12 : 0.22), lineWidth: 3)
            Circle().inset(by: 1.5)
                .trim(from: 0, to: fill)
                .stroke(Color.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: fill)
            // Explicit white: `.primary` inside the glass pill comes out
            // vibrant grey, and the disc must read as a solid result.
            Circle().fill(Color.white)
                .scaleEffect(done || reduceMotion ? 1 : 0.55)
                .opacity(done ? 1 : 0)
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(done ? Color.black : Color.primary)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace.downUp.byLayer))
                .symbolEffect(.pulse, options: .repeating, isActive: phase == .waiting && !reduceMotion)
                // Fires because the view persists and `done` changes.
                .symbolEffect(.bounce.up, options: .nonRepeating, value: reduceMotion ? false : done)
        }
        .frame(width: 36, height: 36)
        // The % text and the caption carry the meaning.
        .accessibilityHidden(true)
    }
}

struct IslandStatusLight: View {
    enum Tone: Equatable { case none, success, failure }

    let tone: Tone
    var reduceMotion: Bool = false
    /// Delay before a success peak, so it lands on the settled checkmark
    /// (0 for the shelf's copy flash, which answers a click).
    var successLag: Double = 0

    @State private var level: Double = 0
    @State private var color: Color = .green
    @State private var settle: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let shape = TransferPopupView.islandShape
            let bottomEdge = LinearGradient(
                stops: [.init(color: .clear, location: 0.55), .init(color: .black, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: color.opacity(0.55 * level), location: 0),
                        .init(color: color.opacity(0.16 * level), location: 0.45),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .bottom, endPoint: .top
                )
                .frame(height: min(h * 0.6, 96))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .blur(radius: 14)
                shape.stroke(color.opacity(0.9 * level), lineWidth: 2.5)
                    .mask(bottomEdge)
                shape.stroke(color.opacity(0.55 * level), lineWidth: 12)
                    .blur(radius: 8)
                    .mask(bottomEdge)
            }
            .frame(width: geo.size.width, height: h)
            .clipShape(shape)
            .blendMode(.plusLighter)
        }
        .onAppear { light(tone) }
        .onChange(of: tone) { _, new in light(new) }
    }

    private func light(_ tone: Tone) {
        settle?.cancel()
        guard tone != .none else {
            withAnimation(.easeOut(duration: 0.25)) { level = 0 }
            return
        }
        let new: Color = tone == .success ? .green : .red
        // From dark the colour is just set; lit, it crossfades.
        if level < 0.01 { color = new } else { withAnimation(.easeOut(duration: 0.2)) { color = new } }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) { level = 0.45 }
            return
        }
        let lag = tone == .success ? successLag : 0
        withAnimation(.easeOut(duration: 0.14).delay(lag)) { level = 1 }
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170 + Int(lag * 1000)))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.9)) { level = 0.35 }
        }
    }
}

// MARK: - TransferPopup singleton
// Unified popup — handles both the Quick Drop (idle) drop zone and all
// in-flight transfer states in a single NSWindow. A `configure()` call at
// app startup wires both services so `show()`/`toggle()`/`hide()` can be
// called from anywhere without passing services each time.

@MainActor
final class TransferPopup {

    static let shared = TransferPopup()

    private var panel: NSWindow?
    private var isVisible = false
    private weak var connectionService: ConnectionService?
    private weak var fileTransferService: FileTransferService?
    #if DEBUG
    /// The island's window, for DebugSnapshot.
    var debugPanel: NSWindow? { panel }
    /// Debug hook (`island.swift send`): the shelf's send button without a click.
    func debugSendShelf() {
        guard let fileTransferService else { return }
        presentation.isShelfOpen = false
        ShelfStore.shared.sendAll(using: fileTransferService)
    }
    #endif
    private weak var clipboardService: ClipboardService?
    private var idleAutoHideTimer: Timer?
    private let idleAutoHideDelay: TimeInterval = 5.0
    private var escapeMonitor: Any?
    /// Drives the SwiftUI scale+opacity present/dismiss animation. Lives on
    /// `TransferPopup` so it persists across show/hide; the same instance
    /// is handed to the `TransferPopupView` so the spring animation runs
    /// inside SwiftUI (anchored at top of pill — window stays put).
    private let presentation = TransferPopupPresentation()
    // animationTimer is gone — replaced by SwiftUI's withAnimation+spring
    // running inside the popup view itself.


    private init() {}

    var isShowing: Bool { isVisible }
    var isShelfOpen: Bool { isVisible && presentation.isShelfOpen }

    func configure(
        connectionService: ConnectionService,
        fileTransferService: FileTransferService,
        clipboardService: ClipboardService
    ) {
        self.connectionService = connectionService
        self.fileTransferService = fileTransferService
        self.clipboardService = clipboardService
    }

    /// Toggle for the global shortcut — shows in idle state (or the shelf,
    /// when it is on), hides if visible.
    func toggle() {
        if isVisible {
            hide(delay: 0, force: true)
        } else if IslandShelfSettings.isEnabled {
            let pointer = NSEvent.mouseLocation
            showShelf(on: NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) })
        } else {
            show()
        }
    }

    /// Opens the file shelf, in the island already up or in a new one. It
    /// stays open until closed (its ✕, Escape, the shortcut) or sent: going
    /// to Finder for a file must not put it away.
    /// `growingFrom`: the size of the shape it grows out of (the peek), so
    /// the shelf continues it instead of appearing over it.
    func showShelf(on screen: NSScreen?, tab: ShelfTab? = nil, growingFrom origin: CGSize? = nil, collapsingTo collapse: CGSize? = nil) {
        if let tab { presentation.shelfTab = ClipboardHistory.isEnabled ? tab : .files }
        if !ClipboardHistory.isEnabled { presentation.shelfTab = .files }
        if !isVisible {
            presentation.entranceOrigin = origin
            presentation.collapseSize = collapse
            show(on: screen)
        }
        guard isVisible else { return }
        presentation.isShelfOpen = true
        cancelIdleAutoHide()
    }

    /// The shelf's files can go: something on it and a phone to take them.
    var canSendShelf: Bool { connectionService?.isConnected == true && !ShelfStore.shared.items.isEmpty }

    /// Sends the shelf as one batch from outside the island (the basket);
    /// the island comes up to follow the transfer.
    func sendShelf() {
        guard let fileTransferService, canSendShelf else { return }
        presentation.isShelfOpen = false
        ShelfStore.shared.sendAll(using: fileTransferService)
        let pointer = NSEvent.mouseLocation
        show(on: NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) })
    }

    /// Switches the open shelf between the files and the clipboard.
    func showShelfTab(_ tab: ShelfTab) {
        guard isShelfOpen, ClipboardHistory.isEnabled || tab == .files, presentation.shelfTab != tab else { return }
        presentation.shelfTab = tab
    }

    var shelfTab: ShelfTab { presentation.shelfTab }

    /// The shelf's ✕.
    func closeShelf() {
        hide(delay: 0, force: true)
    }

    /// Show the popup. Safe to call repeatedly — subsequent calls while
    /// already visible are a no-op (SwiftUI handles state transitions
    /// internally from the observed services).
    func show(on preferredScreen: NSScreen? = nil) {
        if isVisible { return }
        guard let connectionService, let fileTransferService, let clipboardService else { return }
        guard let screen = preferredScreen ?? NSScreen.main else { return }
        isVisible = true
        let notchInset = screen.notchInset
        let (x, y, width, height) = computeLayout(screen: screen)

        let view = TransferPopupView(
            connectionService: connectionService,
            fileTransferService: fileTransferService,
            clipboardService: clipboardService,
            notchInset: notchInset,
            presentation: presentation
        )
        let hostingView = NSHostingView(rootView: view)
        // AppKit drag destination around the SwiftUI island (see IslandDropView).
        let dropView = IslandDropView(presentation: presentation) { [weak self, weak fileTransferService, weak connectionService] urls in
            // With the shelf on, a drop lands on the shelf; sending is its button.
            if IslandShelfSettings.isEnabled {
                ShelfStore.shared.add(urls)
                self?.showShelf(on: nil, tab: .files)
                return
            }
            guard connectionService?.isConnected == true else { return }
            fileTransferService?.sendFiles(urls)
        }
        dropView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hostingView.frame = dropView.bounds
        hostingView.autoresizingMask = [.width, .height]
        dropView.addSubview(hostingView)

        // A non-activating panel: clicking its buttons (Accept/Reject) must NOT
        // activate the app, otherwise the SwiftUI WindowGroup restores the main
        // window on top. The whole flow stays inside the popup.
        let window = NSPanel(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.contentView = dropView
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.popUpMenuWindow)))
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.acceptsMouseMovedEvents = true
        window.ignoresMouseEvents = false

        // The window goes up immediately at full target frame (no NSWindow
        // animation). The visual appear animation happens entirely inside
        // SwiftUI via `presentation.isPresented` driving scale+opacity with
        // anchor `.top` — so the popup grows downward from the notch and
        // never detaches from the top edge of the screen.
        // Reset to false so the view mounts in the "before" state and the
        // .onAppear withAnimation can interpolate up to true.
        presentation.isPresented = false
        presentation.isExiting = false
        presentation.holdsState = false
        presentation.isDropTargeted = false
        presentation.isShelfOpen = false
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.makeKey()

        self.panel = window
        // The view's .onAppear will trigger withAnimation { isPresented = true }
        // — that's where the spring animation actually fires.

        // Escape key to dismiss from idle state
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.hide(delay: 0, force: true)
                return nil
            }
            return event
        }

        // Auto-hide when idle for too long
        resetIdleAutoHideTimer()
    }

    /// Reset the idle auto-hide countdown. Called while the popup is in the
    /// idle state; transfer states suppress auto-hide via cancelIdleAutoHide().
    func resetIdleAutoHideTimer() {
        idleAutoHideTimer?.invalidate()
        idleAutoHideTimer = Timer.scheduledTimer(withTimeInterval: idleAutoHideDelay, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.hide(delay: 0, force: true)
            }
        }
    }

    func cancelIdleAutoHide() {
        idleAutoHideTimer?.invalidate()
        idleAutoHideTimer = nil
    }

    /// `force` closes an open shelf too. Without it (a transfer finishing,
    /// say) the shelf the user is looking at stays.
    func hide(delay: TimeInterval = 2.5, force: Bool = false) {
        guard isVisible, panel != nil else { return }
        if presentation.isShelfOpen && !force { return }

        idleAutoHideTimer?.invalidate()
        idleAutoHideTimer = nil

        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
            escapeMonitor = nil
        }
        // Callers reset their state just before this: keep showing the old.
        if delay == 0 { presentation.holdsState = true }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let panel = self.panel else { return }
            // A ringing call or one in progress keeps the island: a transfer
            // finishing underneath must not take its buttons away. The call
            // clears its own state before asking to hide.
            if let calls = self.connectionService, calls.incomingCall != nil || calls.activeCall != nil {
                self.presentation.holdsState = false
                return
            }
            // The shelf was opened while this hide was pending: it stays.
            if self.presentation.isShelfOpen && !force {
                self.presentation.holdsState = false
                return
            }
            self.presentation.holdsState = true
            // Hide animation runs entirely in SwiftUI: scale + opacity reverse
            // back to 0 with a spring (slight anticipation via the spring's
            // overshoot in the opposite direction). On completion the window
            // is orderOut'd. The window itself never moves.
            // Exit is faster than entrance: the system is moving on, not arriving.
            // Exit: the modifiers' own animations key on this flag (scale
            // springs without bounce on the way out, opacity eases out).
            // Genie: the modifiers read `isExiting` to pick the into-the-notch
            // geometry and their own timings; this transaction just flips it.
            if self.presentation.collapseSize == nil {
                let notch = panel.screen.map(IslandShelfTrigger.notchSize(of:)) ?? .zero
                self.presentation.collapseSize = notch.width > 0 ? notch : CGSize(width: 120, height: 0)
            }
            self.presentation.isExiting = true
            #if DEBUG
            IslandHitchProbe.run(on: panel.contentView, label: "exit")
            #endif
            // The window goes when the slowest of the exit animations is
            // done (they carry their own timings, up to ~0.25 s). A spring
            // here reported "complete" after ~70 ms and the window was
            // ordered out mid-flight: the exit read as a cut.
            withAnimation(.linear(duration: self.presentation.isShelfOpen ? 0.28 : 0.24)) {
                self.presentation.isPresented = false
            } completion: {
                panel.orderOut(nil)
                self.panel = nil
                self.isVisible = false
                self.presentation.isShelfOpen = false
                self.presentation.entranceOrigin = nil
                self.presentation.collapseSize = nil
                // The receipt lives exactly as long as the popup that shows
                // it — otherwise a stale preview would re-appear the next
                // time the popup opens for something else.
                self.clipboardService?.dismissIncomingPreview()
            }
        }
    }

    private func computeLayout(screen: NSScreen) -> (x: Double, y: Double, width: Double, height: Double) {
        let defaults = UserDefaults.standard
        let offsetFromTop = defaults.object(forKey: "islandOffsetY") as? Double ?? 0
        let islandWidth = defaults.object(forKey: "islandWidth") as? Double ?? 560
        let islandHeight = defaults.object(forKey: "islandHeight") as? Double ?? 130

        // Extend the visible pill height by the notch inset so content can be
        // pushed below the notch cutout. The top of the pill sits under the
        // notch (invisible) and the pill visually "grows out of" the notch.
        let notchInset = screen.notchInset
        let pillHeight = TransferPopupView.layoutHeight(islandHeight: islandHeight) + notchInset

        // Window is larger than the visible glass pill so the drop shadow
        // can render without being clipped at the window edges. The SwiftUI
        // body pads by `windowPadding` on each side to center the pill.
        let padding = TransferPopupView.windowPadding
        // Laid out for the widest state.
        let layoutWidth = TransferPopupView.layoutWidth(islandWidth: islandWidth)
        let width = layoutWidth + padding * 2
        let height = pillHeight + padding * 2

        let screenFrame = screen.frame
        let x = screenFrame.midX - width / 2
        let y = screenFrame.maxY - offsetFromTop - pillHeight - padding

        return (x, y, width, height)
    }
}
