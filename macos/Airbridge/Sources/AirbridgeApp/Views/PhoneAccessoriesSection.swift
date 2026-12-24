import BatteryWidgetUI
import SwiftUI

/// Settings for the devices connected to the phone: which of them the menu and
/// the widget show, and what each one is.
struct PhoneAccessoriesSection: View {
    let connectionService: ConnectionService
    private let accessories = PhoneAccessories.shared

    var body: some View {
        // Of every connected phone, as in the widget.
        let phones = connectionService.connectedDevices.compactMap(\.deviceInfo)
        let devices = phones.flatMap { accessories.all(of: $0) }.withoutRepeats()
        Section {
            if devices.isEmpty {
                Text(phones.contains { $0.accessoriesBlocked == true }
                     ? (L10n.isPL ? "Zezwól aplikacji AirBridge na dostęp do urządzeń w\u{00A0}pobliżu w\u{00A0}ustawieniach telefonu"
                                  : "Allow AirBridge to access nearby devices in the phone’s settings")
                     : connectionService.isConnected
                     ? (L10n.isPL ? "Brak połączonych urządzeń z poziomem baterii" : "No connected devices that report a battery")
                     : (L10n.isPL ? "Telefon niepołączony" : "Phone not connected"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(devices) { row($0) }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.isPL ? "Urządzenia telefonu" : "Phone Devices")
                Text(L10n.isPL ? "Urządzenia połączone z telefonem, które podają poziom baterii. Włączone są widoczne w\u{00A0}menu AirBridge i\u{00A0}w\u{00A0}widżecie Baterie."
                               : "Devices connected to the phone that report their battery level. The ones turned on appear in the AirBridge menu and in the Batteries widget.")
                    .font(.subheadline)
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ device: BatteryDevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: device.kind.symbol)
                .frame(width: 22)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).lineLimit(1)
                Text(verbatim: "\(device.percent)%")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Picker(L10n.isPL ? "Rodzaj urządzenia" : "Device type", selection: Binding(
                get: { device.kind },
                set: { accessories.setKind(device, $0) }
            )) {
                ForEach(BatteryDeviceKind.accessories) { kind in
                    Text(kind.title(polish: L10n.isPL)).tag(kind)
                }
            }
            .labelsHidden()
            .fixedSize()
            Toggle(device.name, isOn: Binding(
                get: { accessories.isShown(device) },
                set: { accessories.setShown(device, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }
}
