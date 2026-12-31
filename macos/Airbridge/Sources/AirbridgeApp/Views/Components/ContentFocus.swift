import SwiftUI

extension View {
    /// Gives a table the keyboard as its tab comes on screen, so ⌘A, the
    /// arrows and ⌫ work at once, and again each time `id` replaces it with a
    /// fresh one, except while `searching`.
    func tableFocus(id: Int, searching: Bool) -> some View {
        modifier(TableFocus(id: id, searching: searching))
    }
}

private struct TableFocus: ViewModifier {
    let id: Int
    let searching: Bool
    /// By table, not a Bool: a fresh table is a new view, which a value that
    /// is already true would not give the keyboard to.
    @FocusState private var focused: Int?

    func body(content: Content) -> some View {
        content
            .focused($focused, equals: id)
            .id(id)
            .onAppear { if !searching { focused = id } }
            .onChange(of: id) { _, id in if !searching { focused = id } }
    }
}

extension NSWindow {
    /// The sidebar never takes the keyboard, as the Finder's: the chosen tab
    /// stays gray instead of flashing blue before its content gets the focus.
    func keepKeyboardOutOfSidebar() {
        guard let sidebar = contentView.flatMap(Self.sidebarList), !sidebar.refusesFirstResponder else { return }
        sidebar.refusesFirstResponder = true
        if firstResponder === sidebar { makeFirstResponder(nil) }
    }

    /// The sidebar is a source list; the tables in the tabs are not.
    static func sidebarList(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table.effectiveStyle == .sourceList ? table : nil }
        return view.subviews.lazy.compactMap(sidebarList).first
    }
}
