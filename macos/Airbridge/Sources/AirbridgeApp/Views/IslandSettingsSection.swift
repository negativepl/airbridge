import SwiftUI

/// Settings › Island: how it looks, how long it stays, and any situation
/// shown on the real island. Changing a setting shows it at once.
struct IslandSettingsSection: View {
    @Bindable private var settings = IslandSettings.shared
    @State private var scenario: IslandPreview = .incomingFile

    var body: some View {
        // Off while the island is in use: a preview never covers the real thing.
        let canPreview = TransferPopup.shared.canPreview
        Section {
            Slider(value: Binding(
                get: { settings.width },
                set: { settings.width = ($0 / 10).rounded() * 10 }
            ), in: IslandSettings.widths) {
                Text("Width")
            } minimumValueLabel: {
                Text("Narrow").foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("Wide").foregroundStyle(.secondary)
            }
            Picker("Background", selection: $settings.background) {
                ForEach(IslandSettings.Background.allCases) { Text($0.title).tag($0) }
            }
            Picker(selection: $settings.displayTime) {
                ForEach(IslandSettings.displayTimes, id: \.self) { seconds in
                    Text("\(Int(seconds)) s").tag(seconds)
                }
            } label: {
                Text("Display time")
                Text("Received files and content copied on the phone")
            }
            LabeledContent {
                HStack(spacing: 10) {
                    Picker("Situation", selection: $scenario) {
                        ForEach(IslandPreview.available) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Show") { TransferPopup.shared.preview(scenario) }
                        .disabled(!canPreview)
                }
            } label: {
                Text("Preview")
                Text("Sample content on the real island")
            }
            if !settings.isDefault {
                LabeledContent("Island settings") {
                    Button("Reset to Defaults") { settings.reset() }
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Island")
                Text("A wider island fits longer names but covers more of the menu bar.")
                    .font(.subheadline)
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: settings.width) { TransferPopup.shared.settingsChanged(showing: scenario) }
        .onChange(of: settings.background) { TransferPopup.shared.settingsChanged(showing: scenario) }
        .onChange(of: settings.displayTime) { TransferPopup.shared.settingsChanged(showing: scenario) }
        // The shelf was switched off with its preview selected.
        .onChange(of: IslandPreview.available) { _, available in
            if !available.contains(scenario) { scenario = .incomingFile }
        }
    }
}
