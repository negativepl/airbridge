import SwiftUI

/// The apps whose notifications the phones have sent, each with its icon and
/// switch, laid out like an app list in System Settings: a title and
/// explanation, a search field once the list is long, the apps in a rounded
/// box, and Done underneath. The sheet is as tall as its apps need, up to a
/// limit; from there the list scrolls.
struct NotificationAppsSheet: View {
    let notificationService: NotificationService

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var icons: [String: NSImage] = [:]

    private struct App: Identifiable {
        let id: String
        let name: String
    }

    private static let rowHeight: CGFloat = 42
    private static let maxListHeight: CGFloat = 420
    /// From here on finding an app by eye takes longer than typing.
    private static let searchThreshold = 10

    var body: some View {
        let known = notificationService.knownApps
        let apps = matching(known)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.isPL ? "Powiadomienia aplikacji" : "App Notifications")
                    .font(.headline)
                Text(L10n.isPL ? "Wybierz aplikacje, których powiadomienia z telefonu mają być pokazywane na tym Macu."
                               : "Choose the apps whose notifications from the phone are shown on this Mac.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if known.count > Self.searchThreshold {
                SearchField(text: $searchText, prompt: L10n.isPL ? "Szukaj" : "Search")
            }

            // A List, so rows exist only while they are in view.
            List(apps) { app in
                AppRow(notificationService: notificationService, package: app.id, name: app.name, icon: icons[app.id])
                    .frame(height: Self.rowHeight)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            .environment(\.defaultMinListRowHeight, Self.rowHeight)
            // The box of a grouped form section, as on the Settings page
            // behind the sheet. The bordered list style is a square-cornered table.
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10, style: .continuous))
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay {
                if apps.isEmpty { ContentUnavailableView.search(text: searchText) }
            }
            // From all the apps, so the sheet keeps its size during a search.
            .frame(height: min(CGFloat(known.count) * Self.rowHeight + 20, Self.maxListHeight))

            HStack {
                Spacer()
                Button(L10n.isPL ? "Gotowe" : "Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task(id: known.count) { icons = await NotificationAppIcons.load(Array(known.keys)) }
    }

    private func matching(_ known: [String: String]) -> [App] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return known
            .map { App(id: $0.key, name: $0.value) }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// One app. A view of its own, so a flipped switch updates its row alone.
private struct AppRow: View {
    let notificationService: NotificationService
    let package: String
    let name: String
    let icon: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    // Until the app's next notification brings its icon.
                    Image(systemName: "app.fill").resizable().foregroundStyle(Color.secondary.opacity(0.5))
                }
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
            Text(name)
                .lineLimit(1)
                .accessibilityHidden(true)
            Spacer()
            Toggle(name, isOn: Binding(
                get: { !notificationService.disabledApps.contains(package) },
                set: { notificationService.setAppEnabled(package, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            // The size a grouped form gives its switches.
            .controlSize(.mini)
        }
    }
}

/// The app icons the phone sends with its notifications, kept on disk for the list.
enum NotificationAppIcons {
    private static let device = "notification-apps"
    private static let folder = "icons"

    static func save(_ base64: String, package: String) {
        guard let data = Data(base64Encoded: base64), !data.isEmpty else { return }
        DeviceDataCache.shared.saveImage(data, device: device, folder: folder, key: package)
    }

    /// Reads off the main actor.
    @concurrent static func load(_ packages: [String]) async -> [String: NSImage] {
        var icons: [String: NSImage] = [:]
        for package in packages {
            icons[package] = DeviceDataCache.shared.loadImage(device: device, folder: folder, key: package)
        }
        return icons
    }
}

/// AppKit's search field. `.searchable` needs a toolbar to live in, and in a
/// sheet that toolbar is a bar of its own with the field alone in a corner.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        // A sheet focuses its first field as it opens; this one waits for a
        // click or Tab, as the search in System Settings.
        field.refusesFirstResponder = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            field.refusesFirstResponder = false
        }
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        private let text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
