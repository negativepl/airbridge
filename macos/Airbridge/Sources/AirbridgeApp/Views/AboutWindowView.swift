import SwiftUI
import AppKit

/// Minimalist About window shown from Apple menu → "O aplikacji AirBridge".
///
/// Replaces the default macOS `orderFrontStandardAboutPanel` (old Aqua-style
/// white panel) with a compact, native-feeling SwiftUI window: hero icon +
/// app name + tagline, two credit rows (author, Claude), one primary GitHub
/// button, and a subtle footer with version + MIT. Sized to fit without
/// scrolling.
struct AboutWindowView: View {
    @Environment(\.dismiss) private var dismiss

    private let version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"

    var body: some View {
        VStack(spacing: 18) {
            // Icon
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.2), radius: 16, y: 6)

            // Name + version
            VStack(spacing: 4) {
                Text("AirBridge")
                    .font(.abAppName)
                    .tracking(2)

                Text(L10n.isPL ? "Wersja \(version)" : "Version \(version)")
                    .font(.ab(.footnote))
                    .foregroundStyle(.secondary)
            }

            // Tagline
            Text(L10n.isPL
                 ? "Połącz telefon z komputerem Mac lokalnie, bez chmury."
                 : "Connect your phone with your Mac locally, without the cloud.")
                .font(.ab(.subheadline))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .fixedSize(horizontal: false, vertical: true)

            // Credits — the same team roster as the About tab: Marcin at the
            // top, then the Claude crew with their roles.
            VStack(spacing: 0) {
                creditRow(
                    image: loadBundledImage("logo_negative"),
                    fallback: "person.circle.fill",
                    caption: L10n.isPL ? "Szef projektu" : "Project lead",
                    name: "Marcin Baszewski",
                    url: "https://github.com/negativepl"
                )

                ForEach(ClaudeTeam.members, id: \.name) { member in
                    Divider()
                        .padding(.horizontal, 14)

                    creditRow(
                        image: loadBundledImage("logo_claude"),
                        fallback: "sparkles",
                        caption: member.role,
                        name: member.name,
                        url: "https://anthropic.com"
                    )
                }
            }
            .contentCard(cornerRadius: 14)
            .padding(.horizontal, 20)

            // Primary action
            Button {
                if let url = URL(string: "https://github.com/negativepl/airbridge") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label(L10n.isPL ? "Kod źródłowy na GitHub" : "Source Code on GitHub", systemImage: "curlybraces")
                    .font(.ab(.subheadline, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(.accentColor).interactive(), in: .capsule)
            .padding(.horizontal, 20)

            Spacer(minLength: 0)

            // Footer
            HStack(spacing: 6) {
                Text(L10n.isPL ? "Open source" : "Open source")
                Text("·")
                Text("MIT")
                Text("·")
                Text("© 2026 Marcin Baszewski")
            }
            .font(.ab(.caption2))
            .foregroundStyle(.tertiary)
        }
        .padding(.top, 32)
        .padding(.bottom, 18)
        // Taller than the original two-row layout — the team roster adds three
        // credit rows and the window must still fit without scrolling.
        .frame(width: 360, height: 700)
    }

    // MARK: - Credit row

    private func creditRow(image: NSImage?, fallback: String, caption: String, name: String, url: String) -> some View {
        Button {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: 12) {
                if let img = image {
                    Image(nsImage: img)
                        .resizable()
                        .frame(width: 32, height: 32)
                        .clipShape(Circle())
                } else {
                    Image(systemName: fallback)
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption)
                        .font(.ab(.caption2))
                        .foregroundStyle(.secondary)
                    Text(name)
                        .font(.ab(.subheadline, weight: .medium))
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.ab(.caption, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func loadBundledImage(_ name: String) -> NSImage? {
        guard let url = AppResources.bundle.url(forResource: name, withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
}
