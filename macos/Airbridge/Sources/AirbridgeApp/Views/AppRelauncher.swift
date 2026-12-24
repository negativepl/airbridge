import AppKit
import Darwin

/// Starts AirBridge again after it quits. Needed only when macOS allows Screen
/// Recording but keeps refusing the running process (see `PermissionCenter`).
enum AppRelauncher {
    @MainActor
    static func relaunch() {
        guard openAgainAfterExit() else { return }
        NSApp.terminate(nil)
    }

    /// Leaves a helper behind that waits for this process to end and opens the
    /// app again. Harmless when something else has already reopened it.
    @discardableResult
    static func openAgainAfterExit() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            #"i=0; while kill -0 "$1" 2>/dev/null && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; exec /usr/bin/open "$2""#,
            "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath
        ]
        do { try task.run() } catch {
            Diag.log("Relaunch", "helper failed to start: \(error)")
            return false
        }
        return true
    }

    /// Whether System Settings is quitting the app, which is what its
    /// "Quit & Reopen" button does after a permission changes.
    @MainActor
    static var isQuitFromSystemSettings: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication),
              let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value else { return false }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(sender, &buffer, UInt32(buffer.count))
        guard length > 0 else { return false }
        let path = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        return path.contains("SecurityPrivacyExtension") || path.contains("System Settings.app")
    }
}
