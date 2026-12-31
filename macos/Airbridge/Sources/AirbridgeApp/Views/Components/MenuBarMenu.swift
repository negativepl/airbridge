import AppKit

/// Closes the menu of the app's menu bar icon, as choosing an item does in a
/// system menu. `MenuBarExtra(.window)` has no way of its own (macOS 27.3).
@MainActor
enum MenuBarMenu {
    static func close() {
        let open = statusItems.filter(isOpen)
        if open.isEmpty { Diag.log("MenuBar", "no open menu found to close") }
        for item in open {
            if #available(macOS 27.0, *) {
                // Lets the menu bar end its tracking and the icon's highlight.
                item.expandedInterfaceSession?.cancel()
            } else {
                // The icon's own click, which keeps SwiftUI's state right:
                // closing the window behind its back would cost a click later.
                item.button?.performClick(nil)
            }
        }
    }

    private static func isOpen(_ item: NSStatusItem) -> Bool {
        if #available(macOS 27.0, *) { return item.expandedInterfaceSession != nil }
        return item.button.map { $0.state != .off } ?? false
    }

    /// SwiftUI keeps the status item to itself; its window in the menu bar
    /// (one per display) knows it.
    private static var statusItems: [NSStatusItem] {
        let key = "statusItem"
        return NSApp.windows
            .filter { $0.className.contains("StatusBarWindow") && $0.responds(to: NSSelectorFromString(key)) }
            .compactMap { $0.value(forKey: key) as? NSStatusItem }
    }
}
