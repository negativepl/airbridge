import ActivityKit
import SwiftUI
import WidgetKit

/// The phone app's icon, or a phone until it has come.
public struct PhoneAppIconView: View {
    let package: String
    let size: CGFloat

    public init(package: String, size: CGFloat) {
        self.package = package
        self.size = size
    }

    public var body: some View {
        if let icon = PhoneAppIcon.load(package) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.24, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "smartphone")
                .font(.system(size: size * 0.75))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// "4 min", a running timer or "81%".
public struct PhoneActivityBrief: View {
    let state: PhoneActivityState

    public init(state: PhoneActivityState) { self.state = state }

    public var body: some View {
        switch state.brief {
        case .timer(let date, let countsDown):
            // A timer's text asks for all the width there is: it gets that of its time.
            Text(verbatim: state.timerWidth).hidden().overlay {
                if countsDown {
                    Text(timerInterval: Date.now...max(date, .now), countsDown: true)
                } else {
                    Text(timerInterval: date...Date.distantFuture, countsDown: false)
                }
            }
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .minimumScaleFactor(0.6)
            .lineLimit(1)
        case .text, .percent, .nothing:
            // One text for all of them: to the system it only changes its characters.
            if let text = state.brief.words { words(text) }
        }
    }

    /// Digits as wide as the running time's: pausing moves nothing. The words
    /// change at once: the system's blur looks like a blink on text this small.
    private func words(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
            .frame(maxWidth: 80)
    }
}

/// Icon, title, text and progress: the activity opened from the menu bar.
public struct PhoneActivityCard: View {
    let appName: String
    let package: String
    let state: PhoneActivityState

    public init(appName: String, package: String, state: PhoneActivityState) {
        self.appName = appName
        self.package = package
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PhoneAppIconView(package: package, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.title.isEmpty ? appName : state.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(state.text.isEmpty ? appName : state.text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                // The short text usually repeats the title; a timer does not.
                if case .timer = state.brief {
                    PhoneActivityBrief(state: state).font(.title3)
                }
            }
            if let progress = state.progress {
                ProgressView(value: progress)
            }
        }
    }
}

@available(macOS 27.3, *)
public struct PhoneActivityWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: PhoneActivityAttributes.self) { context in
            card(context).padding(14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { card(context) }
            } compactLeading: {
                PhoneAppIconView(package: context.attributes.packageName, size: 16)
            } compactTrailing: {
                PhoneActivityBrief(state: context.state)
            } minimal: {
                PhoneAppIconView(package: context.attributes.packageName, size: 16)
            }
        }
    }

    private func card(_ context: ActivityViewContext<PhoneActivityAttributes>) -> some View {
        PhoneActivityCard(appName: context.attributes.appName, package: context.attributes.packageName, state: context.state)
    }
}
