import AppKit
import CoreGraphics
import Observation
import ScreenCaptureKit
import UserNotifications
import notify

/// The questions `PermissionCenter` asks macOS, separate from it for tests.
@MainActor
protocol PermissionSystem {
    func probe() async -> PermissionProbe?
    /// Another app's window title is readable, which needs Screen Recording.
    func seesOtherWindowTitles() -> Bool
    func notificationStatus() async -> UNAuthorizationStatus
    /// A real capture request. Shows a prompt when access is missing.
    func canCapture() async -> Bool
}

/// The one owner of AirBridge's macOS permissions: what is allowed right now,
/// and the only place that asks for more.
///
/// - Asks only from a click, never because the app started or a phone
///   connected.
/// - Reads the state live (see `PermissionProbe`), so a switch flipped in
///   System Settings shows up here without restarting AirBridge.
/// - Offers a restart only when macOS says "allowed" and capture still fails.
@MainActor
@Observable
final class PermissionCenter {
    static let shared = PermissionCenter()

    enum ScreenRecording: Equatable { case unknown, missing, granted, needsRelaunch }
    /// `limited`: allowed for chosen apps only, which is not enough.
    enum Control: Equatable { case unknown, missing, limited, granted }
    enum Notifications: Equatable { case unknown, notAsked, denied, granted }

    private(set) var screenRecording = ScreenRecording.unknown
    private(set) var control = Control.unknown
    private(set) var notifications = Notifications.unknown

    /// Asked for since launch: the rows then explain what to do in Settings.
    private(set) var askedScreenRecording = false
    private(set) var askedControl = false

    @ObservationIgnored private let system: any PermissionSystem
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    /// Something changed, so a refused capture is worth one more try. Not on
    /// every read: a refused attempt may bring up a system prompt.
    @ObservationIgnored private var mayRetryCapture = false
    @ObservationIgnored private var notifyToken = NOTIFY_TOKEN_INVALID

    init(system: any PermissionSystem = LivePermissionSystem()) {
        self.system = system
        if DemoMode.isEnabled {
            screenRecording = .granted
            control = .granted
            notifications = .notAsked
            // `-AirbridgeDemoNoAccess YES`: how it looks before anything is allowed.
            if UserDefaults.standard.bool(forKey: "AirbridgeDemoNoAccess") {
                screenRecording = .missing
                control = .missing
                askedScreenRecording = true
                askedControl = true
            }
        }
    }

    // MARK: - Reading

    /// Starts watching for changes made in System Settings. Call once at launch.
    func start() {
        guard !DemoMode.isEnabled, notifyToken == NOTIFY_TOKEN_INVALID else { return }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { PermissionCenter.shared.setNeedsRefresh() }
        }
        // Undocumented, so only a hint to look again; becoming active and
        // `watch()` cover its absence.
        notify_register_dispatch("com.apple.tcc.access.changed", &notifyToken, .main) { _ in
            MainActor.assumeIsolated { PermissionCenter.shared.setNeedsRefresh() }
        }
        setNeedsRefresh()
    }

    /// The user came back to the app, or macOS reported a permission change.
    func setNeedsRefresh() {
        mayRetryCapture = true
        Task { await refresh() }
    }

    /// Reads everything again. One read runs at a time; a request that arrives
    /// meanwhile repeats it, so the latest change is never missed.
    func refresh() async {
        guard !DemoMode.isEnabled else { return }
        if let refreshing {
            refreshAgain = true
            await refreshing.value
            return
        }
        let task = Task {
            repeat {
                refreshAgain = false
                await read()
            } while refreshAgain
            refreshing = nil
        }
        refreshing = task
        await task.value
    }

    /// Keeps the state live while a permission row is on screen. SwiftUI keeps
    /// the task running in a covered or minimised window, hence `host`.
    func watch(in host: HostWindow) async {
        while !Task.isCancelled {
            if host.isOnScreen { await refresh() }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    private func read() async {
        let status = await system.notificationStatus()
        let newNotifications: Notifications = switch status {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .granted
        }
        if notifications != newNotifications { notifications = newNotifications }

        guard let probe = await system.probe() else { return }
        let newControl: Control = probe.fullControl ? .granted : probe.someControl ? .limited : .missing
        if control != newControl {
            Diag.log("Permissions", "control \(control) -> \(newControl)")
            control = newControl
        }

        let allowed = probe.screenRecording || system.seesOtherWindowTitles()
        let newScreen: ScreenRecording
        switch (allowed, screenRecording) {
        case (false, _): newScreen = .missing
        case (true, .missing):
            // Allowed while running. Capture normally works at once; if this
            // process is still refused, only a restart helps.
            newScreen = await system.canCapture() ? .granted : .needsRelaunch
        case (true, .needsRelaunch) where mayRetryCapture:
            newScreen = await system.canCapture() ? .granted : .needsRelaunch
        case (true, .needsRelaunch): newScreen = .needsRelaunch
        case (true, _): newScreen = .granted
        }
        mayRetryCapture = false
        if screenRecording != newScreen {
            Diag.log("Permissions", "screen recording \(screenRecording) -> \(newScreen)")
            screenRecording = newScreen
        }
    }

    // MARK: - For the features

    /// Whether the screen may be captured now. Never shows a prompt.
    func canRecordScreen() async -> Bool {
        await refresh()
        return screenRecording == .granted
    }

    /// Whether input from the phone may be passed on to the Mac.
    var allowsControl: Bool { control == .granted }

    // MARK: - Asking (only from a click)

    func requestNotifications() {
        guard !DemoMode.isEnabled else { return }
        Task {
            await refresh()
            if notifications == .denied {
                // macOS asks once; after a refusal only Settings can change it.
                let id = Bundle.main.bundleIdentifier ?? "com.airbridge.macos"
                Self.openSettings("com.apple.Notifications-Settings.extension?id=\(id)")
            } else {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await refresh()
            }
        }
    }

    func requestScreenRecording() {
        guard !DemoMode.isEnabled else { return }
        // The first click tries to capture, which puts AirBridge on the list and
        // shows the system prompt with its own button for System Settings.
        // macOS shows it once; after that only Settings can change the answer.
        if askedScreenRecording {
            Self.openSettings("com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")
        } else {
            askedScreenRecording = true
            Task { _ = await system.canCapture() }
        }
    }

    func requestControl() {
        guard !DemoMode.isEnabled else { return }
        askedControl = true
        if #available(macOS 27.3, *) {
            // Shows nothing itself, but offers AirBridge under "Recently
            // Requested" when the user clicks + in System Settings.
            _ = CGRequestPostEventAccess()
            Self.openSettings("com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
        } else {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }

    private static func openSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The real macOS.
struct LivePermissionSystem: PermissionSystem {
    func probe() async -> PermissionProbe? { await PermissionProbe.readInFreshProcess() }

    func seesOtherWindowTitles() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return windows.contains {
            ($0[kCGWindowOwnerPID as String] as? Int32) != ownPID
                && ($0[kCGWindowLayer as String] as? Int) == 0
                && ($0[kCGWindowName as String] as? String)?.isEmpty == false
        }
    }

    func notificationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func canCapture() async -> Bool {
        (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)) != nil
    }
}
