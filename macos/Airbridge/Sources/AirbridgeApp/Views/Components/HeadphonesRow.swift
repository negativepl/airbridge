import SwiftUI

/// The headphones shared with the phone, laid out like a device in the
/// Bluetooth settings: where they are under the name, the move beside them.
struct HeadphonesRow: View {
    let name: String
    let onPhone: Bool
    let phase: HeadphoneHandoffPhase
    let moveToMac: () -> Void
    let moveToPhone: () -> Void

    private var moving: Bool { phase == .inProgress }
    /// Only a move to the Mac can fail here, so it is the one to try again.
    private var toMac: Bool { onPhone || phase == .failed }

    var body: some View {
        HStack(spacing: 12) {
            // As large as the battery rings above it.
            Image(systemName: "earbuds")
                .font(.system(size: 22))
                .frame(width: 44, height: 44)
                .background(.quaternary, in: .circle)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.title3.weight(.medium))
                Text(moving ? String(localized: "Moving…")
                     : onPhone ? String(localized: "On the phone") : String(localized: "On this Mac"))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 12)

            // The button keeps its place under the spinner, so the row stays still.
            Button(toMac ? String(localized: "Move to Mac") : String(localized: "Move to Phone"),
                   action: toMac ? moveToMac : moveToPhone)
                .fixedSize()
                .opacity(moving ? 0 : 1)
                .disabled(moving)
                .overlay(alignment: .trailing) {
                    if moving { ProgressView().controlSize(.small) }
                }
        }
        .padding(.vertical, 2)
        .animation(.default, value: moving)
        .animation(.default, value: onPhone)
    }
}
