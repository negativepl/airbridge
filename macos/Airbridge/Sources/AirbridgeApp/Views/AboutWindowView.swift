import SwiftUI

/// The About window from the app menu: what the app is, its version, and where
/// to find the rest. The team is in Settings (`AboutSection`).
struct AboutWindowView: View {
    private static let repository = URL(string: "https://github.com/negativepl/airbridge")!

    private let version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)

            Text(verbatim: "AirBridge")
                .font(.abAppName)
                .padding(.top, 12)

            Text("Version \(version)")
                .font(.ab(.subheadline))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 2)

            Text("Connect your phone with your Mac locally, without the cloud.")
                .font(.ab(.body))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
                .padding(.top, 14)

            Form {
                row("Source code", value: "GitHub", to: Self.repository)
                row("What's new", to: Self.repository.appending(path: "releases"))
                row("Report an Issue", to: Self.repository.appending(path: "issues"))
                row("License", value: "MIT", to: AboutSection.licenseURL)
                row("Author", value: "Marcin Baszewski", to: URL(string: "https://github.com/negativepl")!)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
        .frame(width: 340)
    }

    /// The whole row opens the page.
    private func row(_ title: LocalizedStringKey, value: String = "", to url: URL) -> some View {
        Link(destination: url) {
            // Not LabeledContent: with the arrow in it, its value sat lower than the title.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                Spacer()
                Text(verbatim: value).foregroundStyle(.secondary)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
