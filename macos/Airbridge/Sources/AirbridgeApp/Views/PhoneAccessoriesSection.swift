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
                     ? String(localized: "Allow AirBridge to access nearby devices in the phone’s settings")
                     : connectionService.isConnected
                     ? String(localized: "No connected devices that report a battery")
                     : String(localized: "Phone not connected"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(devices) { row($0) }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Phone Devices")
                Text("Devices connected to the phone that report their battery level. The ones turned on appear in the AirBridge menu and in the Batteries widget.")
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
                Text(device.percent, format: .percent)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Picker("Device type", selection: Binding(
                get: { device.kind },
                set: { accessories.setKind(device, $0) }
            )) {
                ForEach(BatteryDeviceKind.accessories) { kind in
                    Text(kind.title).tag(kind)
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
