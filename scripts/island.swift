// Debug builds only: drives the island shelf's debug hooks (IslandDebugRecorder).
//   swift scripts/island.swift rec:<name>:<ms> | add:<path> | open | send | clear
import Foundation
let argument = CommandLine.arguments.dropFirst().first ?? ""
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.airbridge.debug.island"), object: argument, userInfo: nil, deliverImmediately: true)
