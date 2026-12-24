import Foundation

/// The sound of received files: one for a whole series, once its last file is
/// here. A chime per file made ten shared photos sound like an error.
///
/// The Mac knows how many files to expect: it accepted their offers or asked
/// for them. Files arrive side by side and one may never come, so a series
/// that has gone quiet ends without it.
@MainActor
final class ReceiveChime {
    private let play: () -> Void
    /// From the last file to the sound: it lands with the result on the island.
    private let landing: Duration
    /// How long a series may stand still before it counts as over.
    private let patience: Duration

    private var expected = 0
    private var arriving: Set<String> = []
    /// Something was saved and has not been announced yet.
    private var isDue = false
    private var lastActivity: ContinuousClock.Instant?
    private var wait: Task<Void, Never>?

    init(landing: Duration = TransferPopupView.landingHold, patience: Duration = .seconds(5), play: @escaping () -> Void) {
        self.landing = landing
        self.patience = patience
        self.play = play
    }

    /// Files were accepted or asked for.
    func expect(_ count: Int) {
        // What an earlier series still waited for is not coming.
        if arriving.isEmpty, !isDue, let lastActivity, lastActivity.duration(to: .now) > patience { expected = 0 }
        expected += count
        lastActivity = .now
        if isDue { schedule() }
    }

    /// Bytes of a file came in.
    func progressed(_ key: String) {
        let isNew = arriving.insert(key).inserted
        let now = ContinuousClock.now
        // Reported many times a second; the wait needs moving only now and then.
        guard isNew || (lastActivity.map { $0.duration(to: now) > patience / 5 } ?? true) else { return }
        lastActivity = now
        if isDue { schedule() }
    }

    /// A file is saved, or broke off.
    func settled(_ key: String, saved: Bool) {
        arriving.remove(key)
        expected = max(expected - 1, 0)
        lastActivity = .now
        if saved { isDue = true }
        schedule()
    }

    /// The phone is gone: nothing more is coming.
    func connectionLost() {
        expected = 0
        arriving = []
        schedule()
    }

    private func schedule() {
        wait?.cancel()
        guard isDue else { return }
        let time = expected == 0 && arriving.isEmpty ? landing : patience
        wait = Task { [weak self] in
            try? await Task.sleep(for: time)
            guard let self, !Task.isCancelled else { return }
            self.expected = 0
            self.arriving = []
            self.isDue = false
            self.play()
        }
    }
}
