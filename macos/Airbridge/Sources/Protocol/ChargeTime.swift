import Foundation

/// The remaining charging time in short form: "45 min", "2 hr" or "1 hr 20 min".
/// The caller leaves the time out when `ms` is not above zero.
public func formatChargeTime(_ ms: Int64) -> String {
    let (hours, minutes) = Int(ms / 60_000).quotientAndRemainder(dividingBy: 60)
    if hours == 0 { return String(localized: "\(minutes) min") }
    if minutes == 0 { return String(localized: "\(hours) hr") }
    return String(localized: "\(hours) hr \(minutes) min")
}
