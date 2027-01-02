import SwiftUI
import AppKit
import LiveActivityUI
import Observation
import Protocol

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
    /// The island is open (or opening). Flipped inside `withAnimation`: every
    /// part of the entrance and the exit is read off this one value.
    var isPresented: Bool = false
    /// True while the island is on its way back into the notch. `show()` can
    /// still turn it around.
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
    /// The closed island: the notch itself (it hides behind it), the peek it
    /// grows out of, or a sliver of the top edge on a screen without a notch.
    var restSize: CGSize = .zero
    /// On the way out the island keeps showing what it showed: the services
    /// reset their state right before asking it to hide, and the content
    /// must not swap to the idle one while it goes back into the notch.
    var holdsState: Bool = false
    /// A Live Update that just began on the phone. Any other content outranks it.
    var liveUpdate: LiveUpdate?
    /// Made-up content shown from Settings. Anything real outranks it.
    var preview: TransferPopupState?
    /// The pointer is on the island: it does not leave. Set by `TransferPopup`
    /// from AppKit's tracking, which works whichever app is in front.
    @ObservationIgnored var isHovered: Bool = false
    /// The open island's size, notch included: what counts as "on the island".
    @ObservationIgnored var shownSize: CGSize = .zero
    #if DEBUG
    /// What the view shows, for `IslandDebugRecorder`'s `state`.
    @ObservationIgnored var debugState = ""
    #endif
}

// MARK: - IslandDropView
// The panel's content view: an AppKit drag destination hosting the SwiftUI
// island. AppKit drag handling never activates the app or the window, so a
// file can hover here as long as it likes. Accepts file URLs only.

@MainActor
final class IslandDropView: NSView {
    private let presentation: TransferPopupPresentation
    /// The files and where they were let go, from the top-left corner.
    private let onDrop: ([URL], CGPoint) -> Void
    /// The pointer moved over the window, or left it.
    private let onPointer: () -> Void

    init(presentation: TransferPopupPresentation, onPointer: @escaping () -> Void,
         onDrop: @escaping ([URL], CGPoint) -> Void) {
        self.presentation = presentation
        self.onPointer = onPointer
        self.onDrop = onDrop
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self
        ))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { onPointer() }
    override func mouseMoved(with event: NSEvent) { onPointer() }
    override func mouseExited(with event: NSEvent) { onPointer() }

    private func fileURLs(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return [] }
        if IslandShelfSettings.isEnabled { ShelfStore.shared.prepare(urls) }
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
        let point = convert(sender.draggingLocation, from: nil)
        onDrop(urls, CGPoint(x: point.x, y: bounds.height - point.y))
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

/// The black over the island's glass, fading from the notch downwards. The
/// fade has no edge: like the G2 corners, it leaves the solid black and
/// reaches the bottom with no jump in slope or curvature. A plain gradient
/// changes slope at its stops, and the eye reads that as a line.
enum IslandVeil {
    /// Enough straight pieces that their joints cannot be seen.
    private static let pieces = 24

    /// 0 → 1 with zero first and second derivatives at both ends.
    static func ease(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// Black down to `solid`, then easing to the `bottom` opacity at the bottom edge.
    static func stops(solid: Double, bottom: Double) -> [Gradient.Stop] {
        [.init(color: .black, location: 0)] + (0...pieces).map { i in
            let t = Double(i) / Double(pieces)
            return .init(color: .black.opacity(1 - (1 - bottom) * ease(t)), location: solid + (1 - solid) * t)
        }
    }
}

/// How far each part of the island has come at a given openness (0 = the
/// notch, 1 = open). One value drives them all, so closing runs the same way
/// back, and turning around halfway starts from exactly where things stand.
///
/// The order: the notch spreads sideways, drops, its black clears into glass,
/// and the content comes in last, into room that is already there.
enum IslandMotion {
    /// Opening: there in about 0.2 s, without a bounce. A spring that does not
    /// overshoot takes longer to arrive than one that does, so its duration is
    /// shorter: at 0.3 s the island felt late.
    static let openSpring = Spring(duration: 0.22, bounce: 0)
    static let open: Animation = .spring(openSpring)
    /// Closing: shorter, and at speed to the end. An ease-out tail would
    /// leave a sliver crawling under the notch.
    static func close(isShelf: Bool) -> Animation {
        .timingCurve(0.35, 0, 0.5, 0.95, duration: isShelf ? 0.26 : 0.22)
    }
    /// Reduce Motion: a plain fade, both ways.
    static let fade: Animation = .easeOut(duration: 0.2)

    /// Ahead of the height, and settled before it.
    static func width(_ openness: CGFloat) -> CGFloat {
        let left = 1 - min(max(openness / 0.8, 0), 1)
        return 1 - left * left
    }
    static func height(_ openness: CGFloat) -> CGFloat { pow(min(max(openness, 0), 1), 1.15) }
    /// The black the island is made of while it is part of the notch.
    static func cover(_ openness: CGFloat) -> CGFloat { 1 - ramp(openness, from: 0.35, to: 0.85) }
    static func content(_ openness: CGFloat) -> CGFloat { ramp(openness, from: 0.4, to: 0.92) }

    private static func ramp(_ value: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        let t = min(max((value - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// The island's outline between the closed shape and the open shell. The shell
/// is always laid out at its full size (laying it out on every frame cost
/// frames); only this outline moves, top-centred.
struct IslandOutline: Shape {
    var openness: CGFloat
    var restSize: CGSize
    /// Runs on above the top edge, so no sliver of desktop shows there.
    var overscan: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(openness, restSize.animatableData) }
        set { openness = newValue.first; restSize.animatableData = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = IslandMotion.width(openness), h = IslandMotion.height(openness)
        let closed = TransferPopupView.notchShape, open = TransferPopupView.islandShape
        let size = CGSize(width: restSize.width + (rect.width - restSize.width) * w,
                          height: restSize.height + (rect.height - restSize.height) * h)
        let frame = CGRect(x: rect.midX - size.width / 2, y: rect.minY, width: size.width, height: size.height)
        let shape = IslandShape(bottomRadius: closed.bottomRadius + (open.bottomRadius - closed.bottomRadius) * h,
                                earRadius: closed.earRadius + (open.earRadius - closed.earRadius) * w)
        var path = shape.path(in: frame)
        if overscan > 0 {
            let ears = min(shape.earRadius, frame.height / 2)
            path.addRect(CGRect(x: frame.minX - ears, y: rect.minY - overscan, width: frame.width + ears * 2, height: overscan))
        }
        return path
    }
}

/// The whole shell on its way: black while it is still the notch, clipped to
/// the outline.
private struct IslandReveal: ViewModifier, Animatable {
    nonisolated var openness: CGFloat
    let restSize: CGSize

    nonisolated var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func body(content: Content) -> some View {
        content
            // Above the pill too: a glass container ignores opacity, so this
            // is what hides its glass and brings it out of the black.
            .overlay {
                Color.black
                    .padding(EdgeInsets(top: 0, leading: -40, bottom: 0, trailing: -40))
                    .opacity(IslandMotion.cover(openness))
                    .allowsHitTesting(false)
            }
            // Black above the top edge, off the screen.
            .overlay(alignment: .top) {
                Color.black.frame(height: 40).padding(.horizontal, -40).offset(y: -40)
                    .allowsHitTesting(false)
            }
            .clipShape(IslandOutline(openness: openness, restSize: restSize, overscan: 40))
    }
}

/// The content settles down into the open shell, and goes back up first.
private struct IslandContentReveal: ViewModifier, Animatable {
    nonisolated var openness: CGFloat

    nonisolated var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func body(content: Content) -> some View {
        let shown = IslandMotion.content(openness)
        content
            .opacity(shown)
            .blur(radius: (1 - shown) * 6)
            .offset(y: (shown - 1) * 10)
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
    /// Open or closed, and what is showing. Owned by TransferPopup (the window
    /// manager), which outlives this view.
    let presentation: TransferPopupPresentation

    @State private var showComplete = false
    /// The last state shown before leaving began.
    @State private var heldState: TransferPopupState?
    private var isTargeted: Bool { presentation.isDropTargeted }
    /// Rejection/failure shake trigger. The motion starts from 0 (no jump on
    /// the first frame): a fast push out, then an underdamped spring back to
    /// centre that does the oscillating and the decay.
    @State private var shakeTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The island at its widest. Whatever reaches past the notch covers the
    /// menu bar (the icons on one side, the app's menus on the other), so by
    /// default this is as narrow as a glyph, a file name and two buttons
    /// allow, and four thumbnails on the shelf.
    static var fullSize: CGSize { CGSize(width: IslandSettings.shared.width, height: 122) }

    /// The island morphs: each state gets its own size, up to `fullSize`.
    /// Compact for a notice, full for anything with buttons or a progress
    /// bar. The window is always laid out for the expanded size; the shell
    /// animates inside it, pinned to the top.
    private func size(for state: TransferPopupState) -> CGSize {
        let w = Self.fullSize.width, h = Self.fullSize.height
        switch state {
        case .idle(let connected):
            // A file hovering over the zone: the island opens up to catch it.
            if connected && isTargeted { return CGSize(width: w, height: h) }
            return connected ? CGSize(width: w * 0.86, height: h * 0.86) : CGSize(width: w, height: h * 0.80)
        case .incoming:
            return CGSize(width: w, height: h)
        // The transfer lane: one size (and the shelf's width), so the ring and
        // the file name stay where they are from the first step to the last.
        case .transferring, .waiting, .complete:
            return CGSize(width: w, height: h * 0.90)
        case .rejected, .failed:
            return CGSize(width: w, height: h * 0.90)
        case .headphonePrompt:
            return CGSize(width: w, height: h * 0.90)
        case .clipboardReceived, .clipboardFailed, .notSent, .liveUpdate:
            return CGSize(width: w, height: h)
        case .incomingCall:
            return CGSize(width: w, height: h)
        case .callInProgress:
            return CGSize(width: w, height: h * 0.90)
        case .captureWaiting:
            return CGSize(width: w, height: h * 0.90)
        case .shelf:
            return IslandShelfSettings.size(for: presentation.shelfTab)
        }
    }

    /// Height the window is laid out for: the tallest state the island can take.
    static var layoutHeight: CGFloat {
        IslandShelfSettings.isEnabled ? max(fullSize.height, IslandShelfSettings.maxHeight) : fullSize.height
    }

    /// What the island shows: the live state, or while it leaves, the one
    /// it showed when it was asked to go (see `holdsState`).
    private var state: TransferPopupState {
        presentation.holdsState ? (heldState ?? liveState) : liveState
    }

    /// What is showing is made up (see `TransferPopup.preview`).
    private var isPreviewing: Bool { presentation.preview.map { $0 == state } ?? false }

    /// A preview leaves on its own whatever it shows: nothing waits for it.
    private func leavesOnItsOwn(_ state: TransferPopupState) -> Bool {
        state.autoHides || presentation.preview == state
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
                filename: fileTransferService.incomingOfferName,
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
            return .clipboardReceived(preview: preview, url: clipboardService.incomingURL, link: clipboardService.incomingLink)
        }
        if let failure = clipboardService.pullFailure {
            return .clipboardFailed(failure)
        }
        if let problem = fileTransferService.sendProblem {
            return .notSent(problem)
        }
        // Ask-first headphone prompt — below every transfer state (those
        // take priority over the question) but above idle.
        if connectionService.headphonePromptVisible {
            return .headphonePrompt
        }
        if let update = presentation.liveUpdate {
            return .liveUpdate(update)
        }
        if let preview = presentation.preview {
            return preview
        }
        // Nothing active → idle drop zone
        return .idle(connected: connectionService.isConnected)
    }

    /// The island's only colour: a result. Green when a file has gone or
    /// arrived, red when a transfer was refused or broke off; every other
    /// state is the plain glass surface.
    private var statusTone: IslandStatusLight.Tone {
        // A clipboard row just copied: the light comes up and goes again.
        if case .shelf = state, ClipboardHistory.shared.copyFlash { return .success }
        switch state {
        case .complete, .clipboardReceived(_, _, .copied): return .success
        case .rejected, .failed, .clipboardFailed, .notSent: return .failure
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

    /// 0 = the notch, 1 = open (see `IslandMotion`). Reduce Motion never moves
    /// the shell; it fades.
    private var openness: CGFloat { presentation.isPresented || reduceMotion ? 1 : 0 }

    /// The island's one surface, in every state: Liquid Glass under a black
    /// veil that is opaque at the notch (so the top is one with it) and clears
    /// in one curve toward the bottom edge, where the desktop shows through.
    private var glassShell: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            // Opaque only as far as the notch itself.
            let solid = min(0.8, max(notchInset, 8) / h)
            let shell = IslandOutline(openness: openness, restSize: presentation.restSize)
            ZStack {
                Color.clear
                    .glassEffect(.regular, in: shell)
                Rectangle().fill(
                    LinearGradient(
                        stops: IslandVeil.stops(solid: solid, bottom: IslandSettings.shared.background.bottomVeil),
                        startPoint: .top, endPoint: .bottom
                    )
                )
                // Over the ears as well; the outline cuts it.
                .padding(.horizontal, -Self.islandShape.earRadius)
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
        case .clipboardFailed: return 13
        case .notSent: return 14
        case .liveUpdate: return 15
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
        case .clipboardReceived(let preview, let url, let link):
            clipboardReceivedView(preview: preview, url: url, link: link)
        case .clipboardFailed(let failure):
            noticeView(L10n.clipboardPullFailed, failure.message)
        case .notSent(let problem):
            noticeView(L10n.notSentToPhone, problem.message)
        case .liveUpdate(let update):
            liveUpdateView(update)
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
    static let pillInset: CGFloat = 12
    /// Shell and pill corners are concentric: inner radius = outer − inset, so
    /// the gap between them is the same in the corners as along the edges.
    nonisolated static let shellRadius: CGFloat = 34
    static let pillRadius: CGFloat = shellRadius - pillInset
    nonisolated static let islandShape = IslandShape(bottomRadius: shellRadius, earRadius: 16)
    /// The notch's own outline, which the shell ends in when it goes back
    /// (small bottom corners, no ears beside it on the menu bar).
    nonisolated static let notchShape = IslandShape(bottomRadius: 9, earRadius: 0)
    var body: some View {
        let islandSize = size(for: state)
        Group {
            ZStack {
                // Layer 1: the shell. Square TOP corners hang flush with the
                // screen edge / notch; only the bottom corners are rounded.
                glassShell

                // Layer 2: the status light — the only colour, and only for
                // a result (see `statusTone`).
                IslandStatusLight(tone: statusTone, reduceMotion: reduceMotion)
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
                .modifier(IslandContentReveal(openness: openness))
                .padding(12)
                // The pill clips its content: while the shell shrinks, the
                // leaving content stays inside the glass instead of spilling
                // past its edge.
                .clipShape(.rect(cornerRadius: Self.pillRadius, style: .continuous))
                .glassEffect(
                    // Not interactive: the pill is a surface, not a control, so
                    // a click on it must not bounce it (its buttons react on
                    // their own).
                    isTargeted && isIdleConnected ? .regular.tint(.accentColor) : .regular,
                    in: .rect(cornerRadius: Self.pillRadius, style: .continuous)
                )
                }
                .padding(EdgeInsets(top: Self.pillInset + notchInset, leading: Self.pillInset,
                                    bottom: Self.pillInset, trailing: Self.pillInset))
            }
            // The shell morphs between the per-state sizes with a spring
            // (interruptible: a state change mid-morph retargets, no restart).
            .frame(width: islandSize.width, height: islandSize.height + notchInset)
            .modifier(IslandReveal(openness: openness, restSize: presentation.restSize))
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
                // A small push and an underdamped spring back: two soft swings
                // inside ~0.4 s. Further out it jolted; slower it read as
                // bobbing, not a "no".
                CubicKeyframe(7, duration: 0.06)
                SpringKeyframe(0, duration: 0.4, spring: Spring(response: 0.16, dampingRatio: 0.35))
            }
        }
        // Wyspa ma zawsze czarną skorupę (jak notch), więc jej wnętrze musi
        // renderować się w ciemnym schemacie niezależnie od motywu systemu —
        // inaczej na jasnym motywie glass robi się mleczny, a tekst czarny.
        .environment(\.colorScheme, .dark)
        .environment(\.isIslandPreview, isPreviewing)
        // Closed, the shell is black on the black notch (or has no height), so
        // only Reduce Motion fades.
        .opacity(reduceMotion && !presentation.isPresented ? 0 : 1)
        .padding(.horizontal, Self.windowPadding)
        .padding(.top, Self.windowPadding)
        // TOP-align (not center) so the island's top edge stays pinned to the
        // screen edge / notch; the extra room spills to the bottom and sides.
        .frame(
            width: Self.fullSize.width + Self.windowPadding * 2,
            height: Self.layoutHeight + notchInset + Self.windowPadding * 2,
            alignment: .top
        )
        .contentShape(Rectangle())
        // Shell size, content and light ride one transaction per change of
        // state; landing gets a spring of its own (see
        // `stateAnimation`). Keyed on the state KIND so progress ticks never
        // restart it.
        .animation(stateAnimation, value: stateKind)
        // Drag-over: the idle island opens up (and closes again). On the shelf
        // nothing changes size.
        .animation(reduceMotion ? .easeOut(duration: 0.2)
                   : (presentation.isShelfOpen ? .easeOut(duration: 0.2) : .spring(duration: 0.25, bounce: 0)),
                   value: isTargeted)
        // Files ⇄ clipboard: the shell changes size and the content cross-fades.
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.22, bounce: 0), value: presentation.shelfTab)
        .onAppear {
            // Opened from inside the view: from `show()` it would race the first
            // render and the island would simply be there.
            withAnimation(reduceMotion ? IslandMotion.fade : IslandMotion.open) { presentation.isPresented = true }
            heldState = liveState
            // Idle auto-hide countdown (also for a clipboard receipt)
            if leavesOnItsOwn(state) {
                TransferPopup.shared.resetIdleAutoHideTimer()
            } else {
                TransferPopup.shared.cancelIdleAutoHide()
            }
        }
        .onChange(of: islandSize, initial: true) { _, size in
            presentation.shownSize = CGSize(width: size.width, height: size.height + notchInset)
        }
        #if DEBUG
        .onChange(of: state, initial: true) { _, newState in presentation.debugState = "\(newState)" }
        #endif
        .onChange(of: state) { _, newState in
            switch newState {
            case .rejected, .failed, .clipboardFailed, .notSent:
                shakeTrigger += 1
            default: break
            }
            // Any activity (incoming offer, waiting, transferring, etc.)
            // cancels the idle auto-hide. Returning to idle, or showing a
            // clipboard receipt, (re)starts it — a receipt never holds the island.
            if leavesOnItsOwn(newState) {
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
            // Something real took over: the preview must not come back after it.
            if let preview = presentation.preview, newState != preview { TransferPopup.shared.endPreview() }
            if presentation.liveUpdate != nil {
                if case .liveUpdate = newState {} else { presentation.liveUpdate = nil }
            }
        }
        .onChange(of: presentation.isExiting) { _, exiting in
            // Turned around on its way out: what it shows now decides again
            // whether it may leave on its own.
            guard !exiting else { return }
            heldState = liveState
            if leavesOnItsOwn(state) {
                TransferPopup.shared.resetIdleAutoHideTimer()
            } else {
                TransferPopup.shared.cancelIdleAutoHide()
            }
        }
        .onChange(of: presentation.isDropTargeted) { _, targeted in
            // While a file is hovering over the drop zone, suppress the
            // idle auto-hide — the user is clearly trying to drop.
            // When the drag leaves, restart the countdown (if still idle).
            if targeted {
                TransferPopup.shared.cancelIdleAutoHide()
            } else if leavesOnItsOwn(state) {
                TransferPopup.shared.resetIdleAutoHideTimer()
            }
        }
        // `initial`: a small file can be complete before the island is up.
        .onChange(of: fileTransferService.fileTransferProgress, initial: true) { _, new in
            if new >= 1.0 {
                // The ring closes on 1.0 (0.25 s), then the result lands; the
                // service plays the chime after the same hold.
                Task { @MainActor in
                    try? await Task.sleep(for: Self.landingHold)
                    if fileTransferService.fileTransferProgress >= 1.0 {
                        showComplete = true
                    }
                }
            } else {
                // Also the next of several files, which starts above zero.
                showComplete = false
            }
        }
    }

    static let windowPadding: CGFloat = 40

    /// Timing of a state change, without a bounce: nothing on the island jumps.
    static let stateSpring: Animation = .spring(duration: 0.3, bounce: 0)
    /// The result: the disc fills the ring a touch more slowly.
    static let landSpring: Animation = .spring(duration: 0.38, bounce: 0)
    /// Progress 1.0 → result: long enough for the ring to close (0.25 s).
    /// The service delays the chime by the same amount.
    static let landingHold: Duration = .milliseconds(260)

    /// The animation for a change of state kind. `.animation(_:value:)` takes
    /// the one from the body holding the new value, so the target state picks it.
    private var stateAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.2) }
        switch state {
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
    /// times a day, and one entrance per container is enough.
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
        HStack(spacing: 12) {
            glyph()
                .frame(width: 40, alignment: .center)
            texts()
            // The row's own spacing already keeps the text off the controls.
            Spacer(minLength: 0)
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
                SwapSymbol(name: isTargeted ? "tray.and.arrow.down.fill" : "arrow.down.doc", size: 30,
                           color: isTargeted ? .accentColor : .secondary, pulses: !isTargeted)
            } texts: {
                Text(isTargeted ? String(localized: "Release to send") : L10n.dropFileHere)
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
                    .font(.ab(.callout, weight: .semibold))
                    .lineLimit(2)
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
            glyph("arrow.down.doc.fill")
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(String(localized: "Incoming file"))
                // Two lines: the name is what the answer depends on.
                headline(name, lines: 2)
                Text(formatBytes(size))
                    .font(.ab(.footnote))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: String(localized: "Reject")) {
                fileTransferService.rejectIncomingOffer()
            }
            IslandIconButton(systemName: "checkmark", label: String(localized: "Accept"), prominent: true) {
                fileTransferService.acceptIncomingOffer()
            }
        }
    }

    /// "Sending" — or "Sending 2 of 3" while a batch is on the wire.
    private func transferCaption(isReceiving: Bool) -> String {
        if isReceiving { return String(localized: "Receiving") }
        let count = isPreviewing ? 0 : fileTransferService.batchCount
        let position = fileTransferService.batchPosition
        guard count > 1, position > 0 else { return String(localized: "Sending") }
        return String(localized: "Sending \(position) of \(count)")
    }

    /// A trailing control arriving only after the previous one has gone: no
    /// double exposure in the same slot, and no blur.
    private static let slotTransition: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.85, anchor: .trailing))
            .animation(.easeOut(duration: 0.18).delay(0.08)),
        removal: .opacity.combined(with: .scale(scale: 0.85, anchor: .trailing))
            .animation(.easeOut(duration: 0.08))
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
        let received = phase == .done && isReceiving && !isPreviewing ? fileTransferService.lastReceivedFileURL : nil
        let hasFile = received != nil || (phase == .done && isReceiving && isPreviewing)
        let isPacking = phase == .waiting && fileTransferService.isPacking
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
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .id(LaneCaptionID(phase: phase, isPacking: isPacking))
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
                    IslandIconButton(systemName: "xmark", label: String(localized: "Cancel")) {
                        fileTransferService.cancelPendingTransfer()
                    }
                    .transition(slot)
                case .moving:
                    TransferPercent(value: Int(progress * 100))
                        // Digits change crisply: progress ticks faster than any
                        // roll could finish, so a rolling number was always mid-blur.
                        // The ring carries the motion.
                        .transition(slot)
                case .done:
                    if hasFile {
                        // Show in Finder (selected) beside Open: opening a
                        // photo starts Preview, which is not always wanted.
                        HStack(spacing: 10) {
                            IslandIconButton(systemName: "folder", label: String(localized: "Show in Finder")) {
                                fileTransferService.revealLastReceivedFile()
                                TransferPopup.shared.hide(delay: 0)
                            }
                            IslandIconButton(systemName: "arrow.up.forward.app", label: String(localized: "Open"), prominent: true) {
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
        case .waiting where fileTransferService.isPacking && !isPreviewing:
            return String(localized: "Packing the folder…")
        case .waiting:
            return String(localized: "Waiting for acceptance…")
        case .moving:
            let base = transferCaption(isReceiving: isReceiving)
            let eta = isPreviewing ? 8 : fileTransferService.transferEta
            guard eta > 0 else { return base }
            // Whole minutes, rounded up: seconds of a long wait are noise.
            let left = eta > 60 ? String(localized: "\((eta + 59) / 60) min") : String(localized: "\(eta) s")
            return String(localized: "\(base), \(left) left")
        case .done:
            if isReceiving { return String(localized: "File received") }
            return fileTransferService.batchCount > 1 && !isPreviewing
                ? String(localized: "Files sent")
                : String(localized: "File sent")
        }
    }

    private func rejectedView(name: String) -> some View {
        islandRow {
            glyph("xmark.circle.fill")
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Transfer rejected")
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
            glyph("exclamationmark.triangle.fill")
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Transfer failed")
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
            glyph("headphones")
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(String(localized: "Headphones"))
                headline(String(localized: "Switch to this Mac?"))
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: String(localized: "Not now")) {
                connectionService.dismissHeadphonePrompt()
            }
            IslandIconButton(systemName: "checkmark", label: String(localized: "Switch"), prominent: true) {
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
                    // The note takes the whole line; the time follows it.
                    (showHeadphones ? Text(L10n.callHeadphonesMoved) : Text("\(L10n.callOnPhone)  \(startedAt, style: .timer)"))
                        .monospacedDigit()
                        .font(.ab(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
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
    /// A link kept from opening is not on the pasteboard: it gets Copy instead.
    private func clipboardReceivedView(preview: String, url: URL?, link: IncomingLink) -> some View {
        let isLink = url != nil
        return islandRow {
            SwapSymbol(name: isLink ? "link" : "doc.on.clipboard.fill", size: 28)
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
                switch link {
                case .opens:
                    IslandIconButton(systemName: "arrow.up.right", label: L10n.clipboardOpenLink, prominent: true) {
                        clipboardService.openIncomingURL()
                    }
                case .copies, .copied:
                    IslandIconButton(systemName: link == .copied ? "checkmark" : "doc.on.doc",
                                     label: L10n.clipboardHistoryCopy, prominent: true) {
                        clipboardService.copyIncomingLink()
                    }
                }
            }
        }
        // The whole receipt is a target: a click anywhere puts it away, the
        // panel is non-activating so Escape only works while the app is frontmost.
        .contentShape(Rectangle())
        .onTapGesture { dismissClipboardReceipt() }
    }

    private func liveUpdateView(_ update: LiveUpdate) -> some View {
        islandRow {
            PhoneAppIconView(package: update.packageName, size: 34)
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                caption(update.appName)
                headline(update.title.isEmpty ? update.text : update.title)
                if !update.title.isEmpty, !update.text.isEmpty {
                    Text(update.text).font(.ab(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .contentTransition(.opacity)
        } controls: {
            IslandIconButton(systemName: "xmark", label: L10n.close) { TransferPopup.shared.hide(delay: 0) }
        }
        .contentShape(Rectangle())
        .onTapGesture { TransferPopup.shared.hide(delay: 0) }
    }

    private func noticeView(_ title: String, _ message: String) -> some View {
        islandRow {
            glyph("exclamationmark.triangle.fill")
        } texts: {
            VStack(alignment: .leading, spacing: 3) {
                headline(title)
                Text(message).font(.ab(.subheadline)).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        } controls: {
            IslandIconButton(systemName: "xmark", label: L10n.close) { dismissClipboardReceipt() }
        }
        .contentShape(Rectangle())
        .onTapGesture { dismissClipboardReceipt() }
    }

    private func dismissClipboardReceipt() {
        clipboardService.dismissIncomingPreview()
        fileTransferService.dismissSendProblem()
        TransferPopup.shared.hide(delay: 0)
    }

    // MARK: - Helpers

    private func formatBytes(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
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
    @Environment(\.isIslandPreview) private var isPreview

    @State private var pressed = false

    var body: some View {
        // In a preview there is nothing to accept, answer or open.
        Button { if isPreview { TransferPopup.shared.hide(delay: 0) } else { action() } } label: {
            SwapSymbol(name: systemName, size: size * 15 / 36, weight: .bold,
                       color: selected ? .accentColor : (prominent || tint != nil ? .white : .primary))
                .symbolEffect(.wiggle, options: .repeating, isActive: ringing && !reduceMotion)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // A coloured action (Answer / Decline) is a solid disc, as on Apple's
        // call screen: a glass tint is too faint to tell green from red.
        .background {
            if let tint { Circle().fill(tint.gradient) }
            else { Circle().fill(Color.accentColor.opacity(selected ? 0.24 : 0)) }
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

// MARK: - IslandStatusLight
// The island's only colour, and only for a result: light rising from the
// bottom edge (a soft band inside it and a faint rim on it), green when a
// file has gone or arrived, red when a transfer was refused or broke off.
// It comes up, swells once (a little higher and brighter) and sinks back to
// the even light that stays while the result is on screen. All of it slow:
// light that goes up and straight back down reads as a flash. With Reduce
// Motion it fades in where it is and does not swell.

/// The transfer lane's phases (file scope so TransferRing can see it).
private enum TransferPhase: Hashable { case waiting, moving, done }

/// Packing and waiting share a phase but not a caption.
private struct LaneCaptionID: Hashable { let phase: TransferPhase; let isPacking: Bool }

/// The share transferred, in a slot always as wide as "100%": a fixed width
/// was too narrow for it and broke the line before the sign. The language
/// decides the width too ("100 %" in German and French).
struct TransferPercent: View {
    let value: Int

    var body: some View {
        ZStack(alignment: .trailing) {
            Text(100, format: .percent).hidden()
            Text(value, format: .percent)
        }
        .font(.system(size: 20, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(.primary)
        .lineLimit(1)
        .fixedSize()
    }
}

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
            SwapSymbol(name: symbol, size: 15, weight: .bold, color: done ? .black : .primary, pulses: phase == .waiting)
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

    /// 0 = dark, 1 = up.
    @State private var level: Double = 0
    @State private var color: Color = .green
    /// The one swell on top of it: 0 → 1 → 0.
    @State private var swell: Double = 0

    /// Begins while the light is still coming up, so there is no stop between.
    private static let swellUp: Animation = .easeInOut(duration: 0.65).delay(0.2)
    private static let swellDown: Animation = .easeInOut(duration: 1)

    /// Starts with the result and is still coming up when its symbol has
    /// settled, so the two read as one movement.
    private static let rise: Animation = .smooth(duration: 0.55)
    private static let fall: Animation = .smooth(duration: 0.45)
    /// How far below its place the band starts.
    private static let travel: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let shape = TransferPopupView.islandShape
            let glow = level * (1 + 0.5 * swell)
            let bottomEdge = LinearGradient(
                stops: [.init(color: .clear, location: 0.55), .init(color: .black, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: color.opacity(0.34 * glow), location: 0),
                        .init(color: color.opacity(0.11 * glow), location: 0.45),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .bottom, endPoint: .top
                )
                .frame(height: min(h * 0.6, 96))
                .scaleEffect(y: 1 + 0.45 * swell, anchor: .bottom)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .blur(radius: 14)
                .offset(y: reduceMotion ? 0 : (1 - level) * Self.travel)
                shape.stroke(color.opacity(0.42 * glow), lineWidth: 2)
                    .mask(bottomEdge)
                shape.stroke(color.opacity(0.28 * glow), lineWidth: 12)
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
        guard tone != .none else {
            withAnimation(Self.fall) { level = 0; swell = 0 }
            return
        }
        let new: Color = tone == .success ? .green : .red
        // From dark the colour is just set; lit, it crossfades.
        if level < 0.01 { color = new } else { withAnimation(.easeOut(duration: 0.2)) { color = new } }
        withAnimation(Self.rise) { level = 1 }
        guard !reduceMotion else { return }
        withAnimation(Self.swellUp) { swell = 1 } completion: {
            withAnimation(Self.swellDown) { swell = 0 }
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
    private var previewTask: Task<Void, Never>?
    private var escapeMonitor: Any?
    /// Open or closed, and what is showing. Persists across show/hide; the
    /// motion itself runs inside the view, the window never moves.
    private let presentation = TransferPopupPresentation()
    /// Counts the times a leaving island was turned around: an exit that
    /// began before must not close the island that came back.
    private var turnarounds = 0
    /// Counts the times waiting hides were called off (`callOffPendingHide`).
    private var hideCalloffs = 0
    /// When the countdown would have ended without the pointer on the island.
    private var idleDeadline = Date.distantPast
    /// A result whose time is up stays only because the pointer is on it. Its
    /// service has moved on, so the view holds the picture (`holdsState`).
    private var heldByPointer = false
    /// The island was last closed by hand, not by a timer.
    private(set) var wasDismissed = false

    private init() {}

    var isShowing: Bool { isVisible }
    #if DEBUG
    var debugState: String { isVisible && !presentation.isExiting ? presentation.debugState : "hidden" }
    func debugReceipt() { clipboardService?.showReceipt(preview: "receipt", url: nil) }
    #endif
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
        if isVisible && !presentation.isExiting {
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
    func showShelf(on screen: NSScreen?, tab: ShelfTab? = nil, growingFrom origin: CGSize? = nil) {
        if let tab { presentation.shelfTab = ClipboardHistory.isEnabled ? tab : .files }
        if !ClipboardHistory.isEnabled { presentation.shelfTab = .files }
        show(on: screen, growingFrom: origin, asShelf: true)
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

    // MARK: Preview (Settings › Island)

    /// Nothing real is on the island or about to be: a preview may show.
    var canPreview: Bool {
        guard let connectionService, let fileTransferService, let clipboardService else { return false }
        let transfers = fileTransferService
        return connectionService.incomingCall == nil && connectionService.activeCall == nil
            && !connectionService.headphonePromptVisible && clipboardService.incomingPreview == nil
            && clipboardService.pullFailure == nil && transfers.sendProblem == nil
            && !transfers.hasIncomingOffer && !transfers.isWaitingForAccept && !transfers.isAwaitingAcceptedTransfer
            && !transfers.isRejected && !transfers.isFailed && transfers.fileTransferProgress == 0
            && transfers.pendingCapture == nil && presentation.liveUpdate == nil
    }

    /// Shows a situation on the island, on the screen Settings is on. Only the
    /// picture: no service is touched, and anything real takes over at once.
    func preview(_ scenario: IslandPreview) {
        guard canPreview else { return }
        endPreview()
        let screen = NSApp.keyWindow?.screen
        let steps = scenario.steps()
        guard let first = steps.first else {
            showShelf(on: screen, tab: .files)
            return
        }
        show(on: screen, preview: first.state)
        presentation.isShelfOpen = false
        // The same situation again is no change of state: start its time over here.
        resetIdleAutoHideTimer()
        previewTask = Task { [weak self] in
            for (step, next) in zip(steps, steps.dropFirst()) {
                try? await Task.sleep(for: .seconds(step.seconds))
                guard let self, !Task.isCancelled, !self.presentation.holdsState else { return }
                self.presentation.preview = next.state
            }
        }
    }

    // MARK: Live Updates

    /// Shows what just began on the phone, for the usual time of a notice. Does
    /// not take the keyboard: nobody on this Mac asked for it. With something
    /// else on the island it stays away.
    func showLiveUpdate(_ update: LiveUpdate) {
        guard canPreview || presentation.liveUpdate != nil, !isShelfOpen else { return }
        show(takesKeyboard: false)
        guard isVisible else { return }
        presentation.liveUpdate = update
        resetIdleAutoHideTimer()
    }

    /// The one on the island changed.
    func refreshLiveUpdate(_ update: LiveUpdate) {
        guard let shown = presentation.liveUpdate, shown.key == update.key, !presentation.holdsState else { return }
        presentation.liveUpdate = update
    }

    func endPreview() {
        previewTask?.cancel()
        previewTask = nil
        presentation.preview = nil
    }

    /// The island's settings changed: what is up takes them on, and with
    /// nothing up the chosen situation shows what the change does.
    func settingsChanged(showing scenario: IslandPreview) {
        if isVisible, !presentation.isExiting, let panel, let screen = panel.screen {
            let (x, y, width, height) = computeLayout(screen: screen)
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
            restartIdleAutoHide()
        } else {
            preview(scenario)
        }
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

    /// Show the popup. Safe to call repeatedly — while it is up this is a
    /// no-op (SwiftUI handles state transitions internally from the observed
    /// services), and while it is leaving it comes back.
    func show(on preferredScreen: NSScreen? = nil, growingFrom origin: CGSize? = nil, asShelf: Bool = false,
              preview: TransferPopupState? = nil, takesKeyboard: Bool = true) {
        if isVisible {
            guard presentation.holdsState else {
                if let preview { presentation.preview = preview }
                return
            }
            if let preferredScreen, preferredScreen != panel?.screen {
                finishHiding()
            } else {
                turnAround(asShelf: asShelf, preview: preview, takesKeyboard: takesKeyboard)
                return
            }
        }
        guard let connectionService, let fileTransferService, let clipboardService else { return }
        guard let screen = preferredScreen ?? NSScreen.main else { return }
        isVisible = true
        wasDismissed = false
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
        let dropView = IslandDropView(presentation: presentation, onPointer: { [weak self] in self?.updateHover() }) { [weak self, weak fileTransferService, weak connectionService] urls, point in
            // With the shelf on, a drop lands on the shelf; sending is its button.
            if IslandShelfSettings.isEnabled {
                ShelfStore.shared.add(urls, droppedOn: .shelf, at: point)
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
        #if DEBUG
        if DebugSnapshot.isBackstage { window.level = DebugSnapshot.backstageLevel }
        #endif
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.acceptsMouseMovedEvents = true
        window.ignoresMouseEvents = false

        // The window goes up at its full frame and stays put. The view mounts
        // closed and opens itself (`onAppear`).
        presentation.restSize = origin ?? Self.closedSize(on: screen)
        presentation.isPresented = false
        presentation.isExiting = false
        presentation.holdsState = false
        presentation.isDropTargeted = false
        presentation.isShelfOpen = false
        presentation.isHovered = false
        heldByPointer = false
        presentation.preview = preview
        presentation.liveUpdate = nil
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        window.alphaValue = 1
        window.orderFrontRegardless()
        // A preview leaves the keyboard to Settings (its slider takes arrows).
        if preview == nil, takesKeyboard { window.makeKey() }

        self.panel = window
        watchEscape()

        // Auto-hide when idle for too long
        resetIdleAutoHideTimer()
    }

    /// What the island closes into: the notch, or a sliver of the top edge.
    private static func closedSize(on screen: NSScreen) -> CGSize {
        let notch = IslandShelfTrigger.notchSize(of: screen)
        return notch.width > 0 ? notch : CGSize(width: IslandPeekView.pillSize.width * 0.6, height: 0)
    }

    /// Escape closes the island.
    private func watchEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.hide(delay: 0, force: true)
                return nil
            }
            return event
        }
    }

    /// Asked for again while it was leaving: it opens from where it is.
    private func turnAround(asShelf: Bool, preview: TransferPopupState?, takesKeyboard: Bool) {
        turnarounds += 1
        hideCalloffs += 1
        wasDismissed = false
        heldByPointer = false
        presentation.holdsState = false
        // Set once: off and on again would flash the idle state's content.
        if presentation.isShelfOpen != asShelf { presentation.isShelfOpen = asShelf }
        if preview == nil { endPreview() } else { presentation.preview = preview }
        presentation.isDropTargeted = false
        panel?.ignoresMouseEvents = false
        presentation.liveUpdate = nil
        if preview == nil, takesKeyboard { panel?.makeKey() }
        watchEscape()
        resetIdleAutoHideTimer()
        guard presentation.isExiting else { return }
        presentation.isExiting = false
        withAnimation(Self.reduceMotion ? IslandMotion.fade : IslandMotion.open) { presentation.isPresented = true }
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func finishHiding() {
        turnarounds += 1
        // A hide still waiting was meant for this window, not the next one.
        hideCalloffs += 1
        cancelIdleAutoHide()
        panel?.orderOut(nil)
        panel = nil
        isVisible = false
        presentation.isShelfOpen = false
        presentation.liveUpdate = nil
        endPreview()
    }

    /// Reset the idle auto-hide countdown. Called while the popup is in the
    /// idle state; transfer states suppress auto-hide via cancelIdleAutoHide().
    func resetIdleAutoHideTimer() {
        let time = IslandSettings.shared.displayTime
        idleDeadline = Date(timeIntervalSinceNow: time)
        leave(after: time)
    }

    /// Time to move on after the pointer leaves, or to come back.
    private static let pointerGrace: TimeInterval = 1.5

    private func leave(after time: TimeInterval) {
        idleAutoHideTimer?.invalidate()
        idleAutoHideTimer = Timer.scheduledTimer(withTimeInterval: time, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                // Cancelled between the timer and now.
                guard let self, self.idleAutoHideTimer != nil else { return }
                self.updateHover()
                // Under the pointer it stays. Looked at again rather than left
                // to the tracking alone: a missed exit must not keep it for good.
                if self.presentation.isHovered { return self.leave(after: 0.5) }
                // Not forced: an offer or the shelf may have just come up.
                self.hide(delay: 0)
            }
        }
    }

    // MARK: Pointer

    /// Is the pointer on the island? Asked on every move over its window,
    /// which is larger than the island itself.
    private func updateHover() {
        guard isVisible, !presentation.isExiting, let panel else { return }
        let hovered = Self.isOnIsland(NSEvent.mouseLocation, panel: panel.frame, island: presentation.shownSize,
                                      wasOn: presentation.isHovered)
        guard hovered != presentation.isHovered else { return }
        presentation.isHovered = hovered
        // Left: what remained of its time, but never at once.
        if !hovered, idleAutoHideTimer != nil {
            leave(after: max(Self.pointerGrace, idleDeadline.timeIntervalSinceNow))
        }
    }

    /// `wasOn` widens the edge: slipping just past it is not leaving.
    static func isOnIsland(_ point: CGPoint, panel: CGRect, island: CGSize, wasOn: Bool) -> Bool {
        guard island.width > 0 else { return false }
        let slack: CGFloat = wasOn ? 10 : 0
        let top = panel.maxY - TransferPopupView.windowPadding
        // The top row of the screen reports the edge itself.
        return abs(point.x - panel.midX) <= island.width / 2 + slack
            && point.y >= top - island.height - slack && point.y <= top + 1
    }

    /// Starts the countdown over, but only if one is running: what is showing
    /// may be something that stays (the shelf, an offer, a transfer).
    func restartIdleAutoHide() {
        guard idleAutoHideTimer != nil else { return }
        resetIdleAutoHideTimer()
    }

    func cancelIdleAutoHide() {
        idleAutoHideTimer?.invalidate()
        idleAutoHideTimer = nil
    }

    /// Puts the island away early when only a notice was on it. No countdown
    /// means a transfer, a call or the pointer holds it.
    func hideIfIdle() {
        if idleAutoHideTimer != nil { hide(delay: 0) }
    }

    /// Something new took the island: a hide still waiting was meant for what
    /// was there before.
    func callOffPendingHide() {
        hideCalloffs += 1
        if heldByPointer {
            heldByPointer = false
            cancelIdleAutoHide()
        }
        if !presentation.isExiting { presentation.holdsState = false }
    }

    /// `force` closes an open shelf or an unanswered offer too. Without it (a
    /// transfer finishing, say) what the user is looking at stays. A `delay`
    /// waits for the pointer to leave as well, unless `evenUnderPointer`: the
    /// user just finished with the island by clicking it.
    func hide(delay: TimeInterval = 2.5, force: Bool = false, evenUnderPointer: Bool = false) {
        guard isVisible, panel != nil, !presentation.isExiting else { return }
        if presentation.isShelfOpen && !force { return }

        idleAutoHideTimer?.invalidate()
        idleAutoHideTimer = nil

        // Callers reset their state just before this: keep showing the old.
        if delay == 0 { presentation.holdsState = true }
        let calloffsAtStart = hideCalloffs

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let panel = self.panel, !self.presentation.isExiting else { return }
            // Something newer is showing, or it was shown again.
            guard self.hideCalloffs == calloffsAtStart else { return }
            // A ringing call or one in progress keeps the island: a transfer
            // finishing underneath must not take its buttons away. The call
            // clears its own state before asking to hide.
            if let calls = self.connectionService, calls.incomingCall != nil || calls.activeCall != nil {
                self.presentation.holdsState = false
                return
            }
            // The shelf was opened while this hide was pending, or one side is
            // waiting for the other's answer: it stays.
            let transfers = self.fileTransferService
            if !force, self.presentation.isShelfOpen || transfers?.hasIncomingOffer == true || transfers?.isWaitingForAccept == true {
                self.presentation.holdsState = false
                return
            }
            self.presentation.holdsState = true
            if delay > 0, !force, !evenUnderPointer {
                self.updateHover()
                if self.presentation.isHovered {
                    self.heldByPointer = true
                    self.idleDeadline = .distantPast
                    self.leave(after: 0.5)
                    return
                }
            }
            self.heldByPointer = false
            self.wasDismissed = force
            // Only now: a hide that is still waiting, or was called off, leaves
            // Escape working.
            if let monitor = self.escapeMonitor {
                NSEvent.removeMonitor(monitor)
                self.escapeMonitor = nil
            }
            // On its way out it is not in the way: clicks go to what is below.
            panel.ignoresMouseEvents = true
            // A receipt lives as long as the popup that shows it. The view
            // holds what it shows from here on; left in the service, it would
            // come back with whatever the island opens for next.
            self.clipboardService?.dismissIncomingPreview()
            self.fileTransferService?.dismissSendProblem()
            self.presentation.isExiting = true
            self.presentation.isHovered = false
            #if DEBUG
            IslandHitchProbe.run(on: panel.contentView, label: "exit")
            #endif
            let exit = self.turnarounds
            withAnimation(Self.reduceMotion ? IslandMotion.fade : IslandMotion.close(isShelf: self.presentation.isShelfOpen)) {
                self.presentation.isPresented = false
                self.presentation.restSize = panel.screen.map(Self.closedSize(on:)) ?? .zero
            } completion: {
                // Turned around: this exit no longer counts.
                guard self.turnarounds == exit else { return }
                self.finishHiding()
            }
        }
    }

    private func computeLayout(screen: NSScreen) -> (x: Double, y: Double, width: Double, height: Double) {
        let defaults = UserDefaults.standard
        let offsetFromTop = defaults.object(forKey: "islandOffsetY") as? Double ?? 0

        // Extend the visible pill height by the notch inset so content can be
        // pushed below the notch cutout. The top of the pill sits under the
        // notch (invisible) and the pill visually "grows out of" the notch.
        let notchInset = screen.notchInset
        let pillHeight = TransferPopupView.layoutHeight + notchInset

        // Window is larger than the visible glass pill so the drop shadow
        // can render without being clipped at the window edges. The SwiftUI
        // body pads by `windowPadding` on each side to center the pill.
        let padding = TransferPopupView.windowPadding
        // Laid out for the widest state.
        let width = TransferPopupView.fullSize.width + padding * 2
        let height = pillHeight + padding * 2

        let screenFrame = screen.frame
        let x = screenFrame.midX - width / 2
        let y = screenFrame.maxY - offsetFromTop - pillHeight - padding

        return (x, y, width, height)
    }
}
