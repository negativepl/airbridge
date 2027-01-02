import SwiftUI

/// A symbol that gives way to another in the same place. The old one shrinks
/// away a little while the new one grows in, and neither is ever larger than
/// it ends up. The system's replace effect first takes the old symbol down to
/// a dot and only then shows the new one; with a bounce on top, the new one
/// began at its largest.
///
/// Each symbol is a view of its own, so the one leaving keeps its colour and
/// its effects, and the one coming does not inherit them.
struct SwapSymbol: View {
    let name: String
    let size: CGFloat
    var weight: Font.Weight = .medium
    var color: Color = .primary
    /// Breathes while it waits for something.
    var pulses = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(systemName: name)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(color)
                .symbolEffect(.pulse, options: .repeating, isActive: pulses && !reduceMotion)
                .id(name)
                .transition(reduceMotion ? .opacity : Self.swap)
        }
    }

    private static let swap: AnyTransition = .asymmetric(
        insertion: small.animation(.spring(duration: 0.28, bounce: 0).delay(0.05)),
        removal: small.animation(.easeOut(duration: 0.14))
    )
    private static let small: AnyTransition = .scale(scale: 0.6)
        .combined(with: .opacity)
        .combined(with: .blurTransition(radius: 3))
}
