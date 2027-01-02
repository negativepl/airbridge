import ActivityKit
import AppKit
import LiveActivityUI
import Protocol

/// The phone's Live Updates as Live Activities of macOS 27.3 (ActivityKit).
/// The widget extension draws them, see `PhoneActivityWidget`.
@available(macOS 27.3, *)
@MainActor
final class SystemLiveActivities: LiveActivityHosting {
    private typealias PhoneActivity = Activity<PhoneActivityAttributes>

    private var activities: [String: PhoneActivity] = [:]
    /// Updates are asynchronous; one after another they cannot overtake.
    private var queue: Task<Void, Never>?

    init() {
        // Left behind by a run that did not end properly.
        enqueue { await Self.endAll() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            // The app is gone in a moment; an activity would stay without it.
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await Self.endAll()
                done.signal()
            }
            _ = done.wait(timeout: .now() + 1)
        }
    }

    // An activity must not cross actors, so these look it up where they run.

    @concurrent private static func endAll() async {
        for activity in PhoneActivity.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    @concurrent private static func end(_ activityID: String) async {
        await PhoneActivity.activities.first { $0.id == activityID }?.end(nil, dismissalPolicy: .immediate)
    }

    @concurrent private static func update(_ activityID: String, _ state: PhoneActivityState) async {
        await PhoneActivity.activities.first { $0.id == activityID }?.update(ActivityContent(state: state, staleDate: nil))
    }

    func status(of id: String) -> LiveActivityStatus {
        switch activities[id]?.activityState {
        case nil, .ended: .none
        case .dismissed: .dismissed
        default: .running
        }
    }

    func start(id: String, _ update: LiveUpdate) throws(LiveActivityStartError) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw .refused("switched off in System Settings") }
        let attributes = PhoneActivityAttributes(key: id, appName: update.appName, packageName: update.packageName)
        do {
            activities[id] = try PhoneActivity.request(attributes: attributes, content: ActivityContent(state: PhoneActivityState(update), staleDate: nil))
        } catch ActivityAuthorizationError.visibility {
            throw .notVisible
        } catch {
            throw .refused("\(error)")
        }
    }

    func update(id: String, _ update: LiveUpdate) {
        guard let activityID = activities[id]?.id else { return }
        enqueue { await Self.update(activityID, PhoneActivityState(update)) }
    }

    func end(id: String) {
        guard let activityID = activities.removeValue(forKey: id)?.id else { return }
        enqueue { await Self.end(activityID) }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        queue = Task { [queue] in
            await queue?.value
            await work()
        }
    }
}

/// Where Live Activities do not exist: nothing to host them.
enum LiveActivityHost {
    @MainActor static func make() -> LiveActivityHosting? {
        guard #available(macOS 27.3, *), !DemoMode.isEnabled, Bundle.main.bundleIdentifier == "com.airbridge.macos" else { return nil }
        return SystemLiveActivities()
    }
}

extension PhoneActivityState {
    init(_ update: LiveUpdate) {
        self.init(title: update.title, text: update.text, shortText: update.shortText, progress: update.progress,
                  timer: update.timerAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }, countsDown: update.countsDown)
    }
}
