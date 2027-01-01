import SwiftUI
import VisionKit

/// Finds the text in a photo, on this Mac.
enum PhotoText {
    /// Nil when there is none. `quarterTurns`: how the photo is shown, in
    /// turns to the left, so a photo turned upright reads as it looks.
    @MainActor
    static func analysis(of image: NSImage, quarterTurns: Int) async -> ImageAnalysis? {
        guard ImageAnalyzer.isSupported,
              let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let found = try? await ImageAnalyzer().analyze(picture, orientation: orientation(quarterTurns),
                                                             configuration: .init([.text])),
              found.hasResults(for: .text) else { return nil }
        return found
    }

    static func orientation(_ quarterTurns: Int) -> CGImagePropertyOrientation {
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: .left
        case 2: .down
        case 3: .right
        default: .up
        }
    }
}

/// What is selected in a photo's text, for the keys that reach the photo first.
@MainActor
final class PhotoTextSelection {
    fileprivate weak var live: ImageAnalysisOverlayView?

    var isActive: Bool { live?.hasActiveTextSelection ?? false }
    func clear() { live?.resetSelection() }
}

/// The system's Live Text over a photo, as in Photos and Preview: text can be
/// selected, copied, looked up and translated. Lies exactly over the photo.
struct PhotoTextOverlay: NSViewRepresentable {
    let analysis: ImageAnalysis
    let selection: PhotoTextSelection
    /// ← and → while the text has the keyboard.
    let onStep: (Int) -> Void
    /// Esc with nothing selected.
    let onExit: () -> Void

    func makeNSView(context: Context) -> TextLayer { TextLayer() }

    func updateNSView(_ view: TextLayer, context: Context) {
        selection.live = view.live
        view.onStep = onStep
        view.onExit = onExit
        if view.live.analysis !== analysis { view.live.analysis = analysis }
    }

    final class TextLayer: NSView, ImageAnalysisOverlayViewDelegate {
        let live = ImageAnalysisOverlayView()
        var onStep: (Int) -> Void = { _ in }
        var onExit: () -> Void = {}

        override init(frame: NSRect) {
            super.init(frame: frame)
            live.preferredInteractionTypes = .automaticTextOnly
            live.delegate = self
            live.autoresizingMask = [.width, .height]
            live.frame = bounds
            addSubview(live)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not from a nib") }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            live.setContentsRectNeedsUpdate()
        }

        /// Only the text and the Live Text button take the mouse, the rest of
        /// the photo keeps its zoom and pan. With text selected a click
        /// anywhere deselects it.
        override func hitTest(_ point: NSPoint) -> NSView? {
            let inside = convert(point, from: superview)
            guard bounds.contains(inside) else { return nil }
            // The overlay says it is not flipped, yet takes its points from
            // the top (macOS 27.3).
            let fromTop = NSPoint(x: inside.x, y: isFlipped ? inside.y : bounds.height - inside.y)
            guard live.hasActiveTextSelection || live.hasInteractiveItem(at: fromTop)
                    || live.hasSupplementaryInterface(at: fromTop) else { return nil }
            return super.hitTest(point)
        }

        // Once clicked, the text has the keyboard. The keys that belong to the
        // photo come here, up from it.
        func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldHandleKeyDownEvent event: NSEvent) -> Bool {
            !isPhotoKey(event)
        }

        override func keyDown(with event: NSEvent) {
            let isDelete = event.specialKey == .delete || event.specialKey == .deleteForward
            // It would seem to delete the text, but asked to delete the photo.
            if isDelete, live.hasActiveTextSelection { return }
            guard isPhotoKey(event) else { return super.keyDown(with: event) }
            switch event.specialKey {
            case .leftArrow: onStep(-1)
            case .rightArrow: onStep(1)
            default: if live.hasActiveTextSelection { live.resetSelection() } else { onExit() }
            }
        }

        private static let escape: UInt16 = 53

        /// Esc, and the plain arrows; with Shift they extend the selection.
        private func isPhotoKey(_ event: NSEvent) -> Bool {
            guard event.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control]) else { return false }
            switch event.specialKey {
            case .leftArrow, .rightArrow: return true
            default: return event.keyCode == Self.escape
            }
        }
    }
}
