import SwiftUI
import AppKit

/// Hands the hosting `NSWindow` to `onResolve` once the view is in a window,
/// and again on every update, for settings SwiftUI does not expose.
struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                onResolve(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onResolve(window)
            }
        }
    }
}

/// Weak handle to the window hosting a view, for occlusion checks.
@MainActor
final class HostWindow {
    weak var window: NSWindow?

    /// True only while the window is open and at least partly visible.
    var isOnScreen: Bool {
        guard let window, window.isVisible else { return false }
        return window.occlusionState.contains(.visible)
    }
}
