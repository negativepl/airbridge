// Debug builds only: asks the running AirBridge to screenshot a tab
// (home, send, gallery, files, messages, mirror, settings) or "menu".
// Output: /tmp/airbridge-snap/<target>.png
import Foundation
let target = CommandLine.arguments.dropFirst().first ?? "home"
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.airbridge.debug.snapshot"), object: target, userInfo: nil, deliverImmediately: true)
