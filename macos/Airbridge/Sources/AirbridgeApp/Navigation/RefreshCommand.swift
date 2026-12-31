import SwiftUI

extension FocusedValues {
    /// The tab of the front window that ⌘R refreshes; nil when there is none.
    @Entry var refreshableTab: NavigationItem?
}

/// Tells the View menu what ⌘R refreshes. A modifier of its own, so opening a
/// photo re-evaluates this and not the whole window in the middle of its zoom.
struct RefreshableTab: ViewModifier {
    let tab: NavigationItem
    let connectionService: ConnectionService
    let galleryService: GalleryService
    let viewer: GalleryViewer

    func body(content: Content) -> some View {
        content.focusedSceneValue(\.refreshableTab, connectionService.isConnected
            ? Self.target(tab, photoOpen: viewer.photo != nil, deleting: !galleryService.deletingPhotos.isEmpty) : nil)
    }

    /// Over an open photo ⌘R rotates it, as in Photos. While photos are being
    /// deleted the gallery keeps its listing, which the deletion works on.
    static func target(_ tab: NavigationItem, photoOpen: Bool, deleting: Bool) -> NavigationItem? {
        switch tab {
        case .files, .messages: tab
        case .gallery: photoOpen || deleting ? nil : tab
        default: nil
        }
    }
}

/// View ▸ Refresh, ⌘R.
struct RefreshMenuButton: View {
    let galleryService: GalleryService
    let filesBrowserService: FilesBrowserService
    let smsService: SmsService
    @FocusedValue(\.refreshableTab) private var tab

    var body: some View {
        Button("Refresh") {
            switch tab {
            case .gallery: galleryService.clearAndReload()
            case .files: filesBrowserService.reload()
            case .messages: smsService.refresh()
            default: break
            }
        }
        // None while there is nothing to refresh: it belongs to Rotate then.
        .keyboardShortcut(tab == nil ? nil : KeyboardShortcut("r", modifiers: .command))
        .disabled(tab == nil)
    }
}
