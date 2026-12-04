import SwiftUI

/// A task title whose strike-through is drawn across from the left when the task is ticked off,
/// and wiped away again when it is un-ticked.
struct StrikeText: View {
    var text: String
    var isStruck: Bool

    var body: some View {
        Text(text)
            .foregroundStyle(isStruck ? .secondary : .primary)
            .overlay(alignment: .topLeading) {
                // The same text again, invisible but for its line, revealed by a growing mask.
                Text(text)
                    .foregroundStyle(.clear)
                    .strikethrough(true, color: .secondary)
                    .mask(alignment: .leading) {
                        Rectangle().scaleEffect(x: isStruck ? 1 : 0, anchor: .leading)
                    }
                    .accessibilityHidden(true)
            }
            .animation(.easeOut(duration: 0.32), value: isStruck)
    }
}

/// Gives content a short slide in from the side it is travelling from when the period on show moves
/// earlier or later: forward in time comes in from the right. The content keeps its identity, so
/// scroll position and anything in progress are left alone. Off under Reduce Motion.
private struct PeriodNudge<Mode: Equatable>: ViewModifier {
    let period: Date
    /// When this changes along with the period (say, week view to day view), it isn't travel.
    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var opacity = 1.0
    @State private var lastMode: Mode?

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .opacity(opacity)
            .onChange(of: period) { old, new in
                defer { lastMode = mode }
                guard !reduceMotion, old != new, lastMode == nil || lastMode == mode else { return }
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    offset = new > old ? 26 : -26
                    opacity = 0.3
                }
                Task { @MainActor in
                    withAnimation(.smooth(duration: 0.3)) {
                        offset = 0
                        opacity = 1
                    }
                }
            }
            .onAppear { lastMode = mode }
    }
}

extension View {
    func periodNudge<Mode: Equatable>(_ period: Date, mode: Mode) -> some View {
        modifier(PeriodNudge(period: period, mode: mode))
    }
}
