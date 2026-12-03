import Foundation

/// Demo mode: the app shows an invented phone with invented photos, files and
/// messages, for screenshots of the app that contain no one's real data.
///
/// Debug builds only, and only when launched with `-AirbridgeDemo YES`. A
/// release build has no demo code at all and this flag is the constant
/// `false`. In demo mode nothing talks to the network or to the system: no
/// servers, no Bonjour, no pairing keys on disk, no global shortcut, no
/// launch at login, no notifications, no clipboard monitoring, no island
/// trigger. Everything it shows lives in memory.
enum DemoMode {
    #if DEBUG
    static let isEnabled = UserDefaults.standard.bool(forKey: "AirbridgeDemo")
    #else
    static let isEnabled = false
    #endif

    /// Where a demo run keeps what the app would otherwise write to
    /// Application Support (diagnostics log, device cache), so it never
    /// touches the installed app's files.
    static let scratchDirectory: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("airbridge-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
}
