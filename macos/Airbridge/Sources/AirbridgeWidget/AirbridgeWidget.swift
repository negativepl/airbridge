import BatteryWidgetUI
import SwiftUI
import WidgetKit

private let isPolish = Locale.preferredLanguages.first?.hasPrefix("pl") ?? false

struct BatteryEntry: TimelineEntry {
    let date: Date
    let devices: [BatteryDevice]

    /// What the gallery shows, and the widget before there is anything to show.
    static let example = BatteryEntry(date: .now, devices: [
        BatteryDevice(id: "phone", name: isPolish ? "Telefon" : "Phone", kind: .phone, percent: 82),
        BatteryDevice(id: "watch", name: isPolish ? "Zegarek" : "Watch", kind: .watch, percent: 64),
    ])

    static func current() -> BatteryEntry {
        let snapshot = BatterySnapshot.load()
        return BatteryEntry(date: .now, devices: snapshot.map { $0.isCurrent(at: .now) ? $0.devices : [] } ?? [])
    }
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        let entry = BatteryEntry.current()
        completion(context.isPreview && entry.devices.isEmpty ? .example : entry)
    }

    /// The app asks for a reload when something changes. The regular one is
    /// for an app that is gone and cannot.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        completion(Timeline(entries: [.current()], policy: .after(.now + 2 * BatterySnapshot.lifetime)))
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: BatterySnapshot.widgetKind, provider: BatteryProvider()) { entry in
            BatteryWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(isPolish ? "Baterie" : "Batteries")
        .description(isPolish ? "Poziom baterii telefonu i połączonych z nim urządzeń."
                              : "Battery level of your phone and the devices connected to it.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct BatteryWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BatteryEntry

    var body: some View {
        BatteryWidgetView(devices: entry.devices, isWide: family == .systemMedium, polish: isPolish)
            .containerBackground(.background, for: .widget)
    }
}

@main
struct AirbridgeWidgets: WidgetBundle {
    var body: some Widget { BatteryWidget() }
}
