import SwiftUI

// Touch-screen Macs: Apple's guidance is to keep the layout and the size of controls as they are for
// the pointer, and to make what can be tapped bigger than what is drawn. A slide of one finger
// scrolls, so anything dragged by hand starts with a touch-and-hold instead.

extension View {
    /// Lets a small control be hit a little outside what is drawn, so a fingertip finds it as easily
    /// as the pointer does. Nothing moves or grows: only the area that answers a tap. Put it on a
    /// button's label rather than on the button.
    func touchTarget(_ extra: CGFloat = 8) -> some View {
        padding(extra)
            .contentShape(Rectangle())
            .padding(-extra)
    }

    /// Records where a view sits in its window, for the development scenes that drive the app by hand.
    @ViewBuilder
    func debugFrame(_ id: String) -> some View {
        #if DEBUG && os(macOS)
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { DebugScenes.frames[id] = $0 }
        #else
        self
        #endif
    }

    /// A drag that works with both the pointer and a finger. With the pointer (or a trackpad) it
    /// starts after a few points of movement, as it always has. With a finger on the screen it starts
    /// after a short touch-and-hold, which leaves a plain slide free to scroll whatever is behind.
    @ViewBuilder
    func pointerOrHeldTouchDrag(
        minimumDistance: CGFloat, onChanged: @escaping (CGSize) -> Void, onEnded: @escaping (CGSize) -> Void
    ) -> some View {
        #if os(iOS)
        gesture(HoldDragGesture(onChanged: onChanged, onEnded: onEnded))
        #else
        if #available(macOS 27.0, *) {
            gesture(
                DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global, inputKinds: [.pointer, .indirectTouch, .pencil])
                    .onChanged { onChanged($0.translation) }
                    .onEnded { onEnded($0.translation) }
            )
            .gesture(
                LongPressGesture(minimumDuration: 0.3, maximumDistance: 12, inputKinds: .directTouch)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global, inputKinds: .directTouch))
                    .onChanged { value in
                        // The hold alone reports no movement yet: that is the moment the block lifts.
                        if case .second(true, let drag) = value { onChanged(drag?.translation ?? .zero) }
                    }
                    .onEnded { value in
                        if case .second(true, let drag?) = value { onEnded(drag.translation) } else { onEnded(.zero) }
                    }
            )
        } else {
            gesture(
                DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
                    .onChanged { onChanged($0.translation) }
                    .onEnded { onEnded($0.translation) }
            )
        }
        #endif
    }
}

#if os(iOS)
/// A touch-and-hold that is then dragged. UIKit's own recogniser is used because it gives way to the
/// scroll view behind it when the finger moves before the hold is up, and holds the scrolling off after.
private struct HoldDragGesture: UIGestureRecognizerRepresentable {
    var onChanged: (CGSize) -> Void
    var onEnded: (CGSize) -> Void

    final class Coordinator {
        var start = CGPoint.zero
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.3
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = recognizer.location(in: nil)
        let moved = CGSize(width: point.x - context.coordinator.start.x, height: point.y - context.coordinator.start.y)
        switch recognizer.state {
        case .began:
            context.coordinator.start = point
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onChanged(.zero)
        case .changed: onChanged(moved)
        case .ended: onEnded(moved)
        case .cancelled, .failed: onEnded(.zero)
        default: break
        }
    }
}

/// A touch-and-hold on empty space, and where in the view it was.
struct HoldGesture: UIGestureRecognizerRepresentable {
    var action: (CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.4
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        guard recognizer.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        action(context.converter.localLocation)
    }
}
#endif

/// Lets a development run show the menu bar panel as it would look at another time of day
/// (`--panel-time 12:40`), since what it marks as past, next and now depends on the clock.
enum DebugClock {
    static let now: Date? = {
        #if DEBUG
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--panel-time"), arguments.indices.contains(index + 1) else { return nil }
        let parts = arguments[index + 1].split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
        #else
        return nil
        #endif
    }()
}
