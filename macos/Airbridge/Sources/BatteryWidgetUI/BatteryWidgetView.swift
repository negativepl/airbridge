import SwiftUI
import WidgetKit

/// The batteries of the phone and of what is connected to it, laid out like
/// the system's Batteries widget: a ring per device with its icon inside.
public struct BatteryWidgetView: View {
    let devices: [BatteryDevice]
    let isWide: Bool
    let polish: Bool

    public init(devices: [BatteryDevice], isWide: Bool, polish: Bool) {
        self.devices = devices
        self.isWide = isWide
        self.polish = polish
    }

    public var body: some View {
        if devices.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: BatteryDeviceKind.phone.symbol)
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(polish ? "Telefon niepołączony" : "Phone not connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else if isWide {
            HStack(alignment: .top, spacing: 8) {
                ForEach(devices.prefix(4)) { column($0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if devices.count == 1 {
            single(devices[0])
        } else {
            VStack(alignment: .leading, spacing: devices.count == 2 ? 14 : 6) {
                ForEach(devices.prefix(3)) { row($0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func single(_ device: BatteryDevice) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            BatteryRing(device: device, size: 58)
            Spacer(minLength: 4)
            percent(device).font(.system(.title, design: .rounded, weight: .medium))
            name(device)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .modifier(Spoken(device: device, polish: polish))
    }

    private func row(_ device: BatteryDevice) -> some View {
        HStack(spacing: 10) {
            BatteryRing(device: device, size: devices.count == 2 ? 46 : 38)
            VStack(alignment: .leading, spacing: 0) {
                percent(device).font(.system(.title3, design: .rounded, weight: .medium))
                name(device, lines: devices.count == 2 ? 2 : 1)
            }
        }
        .modifier(Spoken(device: device, polish: polish))
    }

    private func column(_ device: BatteryDevice) -> some View {
        VStack(spacing: 6) {
            BatteryRing(device: device, size: 58)
            VStack(spacing: 0) {
                percent(device).font(.system(.title3, design: .rounded, weight: .medium))
                name(device).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(Spoken(device: device, polish: polish))
    }

    private func percent(_ device: BatteryDevice) -> some View {
        Text(verbatim: "\(device.percent)%").monospacedDigit().lineLimit(1)
    }

    /// A long name takes a second line. Three rows leave no height for one,
    /// so there it gets a little smaller instead.
    private func name(_ device: BatteryDevice, lines: Int = 2) -> some View {
        Text(device.name)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(lines)
            .minimumScaleFactor(lines == 1 ? 0.85 : 1)
    }

    private struct Spoken: ViewModifier {
        let device: BatteryDevice
        let polish: Bool
        func body(content: Content) -> some View {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(device.name)
                .accessibilityValue("\(device.percent)%" + (device.isCharging ? (polish ? ", ładowanie" : ", charging") : ""))
        }
    }
}

/// The system's circular gauge, with the device in the middle and a bolt at
/// the top while it charges.
public struct BatteryRing: View {
    let device: BatteryDevice
    let size: CGFloat

    public init(device: BatteryDevice, size: CGFloat) {
        self.device = device
        self.size = size
    }

    /// The gauge style draws at one size only.
    private static let natural: CGFloat = 58

    public var body: some View {
        Gauge(value: Double(device.percent), in: 0...100) {
            EmptyView()
        } currentValueLabel: {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 22, weight: .regular))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(device.isLow ? .red : .green)
        .widgetAccentable()
        .overlay(alignment: .top) {
            if device.isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13, weight: .bold))
                    .offset(y: -5)
            }
        }
        .frame(width: Self.natural, height: Self.natural)
        .scaleEffect(size / Self.natural)
        .frame(width: size, height: size)
    }
}
