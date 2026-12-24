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
                Text(L10n.isPL ? "Szerokość" : "Width")
            } minimumValueLabel: {
                Text(L10n.isPL ? "Wąska" : "Narrow").foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text(L10n.isPL ? "Szeroka" : "Wide").foregroundStyle(.secondary)
            }
            Picker(L10n.isPL ? "Tło" : "Background", selection: $settings.background) {
                ForEach(IslandSettings.Background.allCases) { Text($0.title).tag($0) }
            }
            Picker(selection: $settings.displayTime) {
                ForEach(IslandSettings.displayTimes, id: \.self) { seconds in
                    Text("\(Int(seconds)) s").tag(seconds)
                }
            } label: {
                Text(L10n.isPL ? "Czas wyświetlania" : "Display time")
                Text(L10n.isPL ? "Odebrany plik i treść skopiowana na telefonie"
                               : "Received files and content copied on the phone")
            }
            LabeledContent {
                HStack(spacing: 10) {
                    Picker(L10n.isPL ? "Sytuacja" : "Situation", selection: $scenario) {
                        ForEach(IslandPreview.available) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(L10n.isPL ? "Pokaż" : "Show") { TransferPopup.shared.preview(scenario) }
                        .disabled(!canPreview)
                }
            } label: {
                Text(L10n.isPL ? "Podgląd" : "Preview")
                Text(L10n.isPL ? "Przykładowa treść na prawdziwej wyspie" : "Sample content on the real island")
            }
            if !settings.isDefault {
                LabeledContent(L10n.isPL ? "Ustawienia wyspy" : "Island settings") {
                    Button(L10n.isPL ? "Przywróć domyślne" : "Reset to Defaults") { settings.reset() }
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.isPL ? "Wyspa" : "Island")
                Text(L10n.isPL ? "Szersza wyspa mieści dłuższe nazwy, ale zasłania więcej ikon na pasku menu."
                               : "A wider island fits longer names but covers more of the menu bar.")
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
