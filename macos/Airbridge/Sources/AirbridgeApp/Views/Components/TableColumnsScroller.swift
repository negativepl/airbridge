import SwiftUI

extension View {
    /// A table's horizontal scroll bar only when its columns do not fit. As
    /// the sidebar slides, the columns' rounded widths add up to 1–3 pt more
    /// than the room there is, and the bar blinked on and off over the whole
    /// width, then stayed (measured 2027-01-01 on macOS 27.3).
    func columnsScrollerWhenNeeded() -> some View {
        modifier(ColumnsScroller())
    }
}

private struct ColumnsScroller: ViewModifier {
    @State private var overflows = false

    func body(content: Content) -> some View {
        content
            .scrollIndicators(overflows ? .automatic : .never, axes: .horizontal)
            .background(ColumnsOverflowReader(overflows: $overflows))
    }
}

/// Reads the widths from the AppKit table under SwiftUI's: a Table never calls
/// `onScrollGeometryChange` (macOS 27.3).
private struct ColumnsOverflowReader: NSViewRepresentable {
    @Binding var overflows: Bool

    func makeNSView(context: Context) -> ReaderView { ReaderView() }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.report = { if overflows != $0 { overflows = $0 } }
    }

    final class ReaderView: NSView {
        /// Above the rounding, below anything worth scrolling to.
        private static let slack: CGFloat = 8

        var report: (Bool) -> Void = { _ in }
        private weak var table: NSTableView?
        private var isCheckPending = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { checkSoon() }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            checkSoon()
        }

        @objc private func widthsChanged(_ note: Notification) { checkSoon() }

        /// Once the layout pass is over: in the middle of it the room has
        /// already changed and the columns have not.
        private func checkSoon() {
            guard !isCheckPending else { return }
            isCheckPending = true
            Task { [weak self] in self?.check() }
        }

        private func check() {
            isCheckPending = false
            guard window != nil else { return }
            if table == nil { attach() }
            guard let table, let scroll = table.enclosingScrollView else { return }
            let room = scroll.contentView.bounds.width - scroll.contentInsets.left - scroll.contentInsets.right
            report(table.frame.width > room + Self.slack)
        }

        private func attach() {
            guard let found = nearestTable(), let clip = found.enclosingScrollView?.contentView else { return }
            table = found
            // Columns dragged wider, and the sidebar taking room from the table.
            clip.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(widthsChanged), name: NSView.frameDidChangeNotification, object: found)
            center.addObserver(self, selector: #selector(widthsChanged), name: NSView.boundsDidChangeNotification, object: clip)
        }

        /// The table this view is the background of: the first one met going
        /// up. The sidebar is a source list, never that.
        private func nearestTable() -> NSTableView? {
            var ancestor = superview
            while let view = ancestor {
                if let found = Self.table(in: view) { return found }
                ancestor = view.superview
            }
            return nil
        }

        private static func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table.effectiveStyle == .sourceList ? nil : table }
            return view.subviews.lazy.compactMap(table).first
        }
    }
}
