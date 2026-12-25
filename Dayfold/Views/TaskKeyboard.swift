import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Which task the arrow keys move to.
enum TaskKeys {
    /// - Parameters:
    ///   - selected: The task selected now, if any.
    ///   - direction: 1 for down, -1 for up.
    ///   - order: The tasks on screen, top to bottom.
    static func move(from selected: String?, by direction: Int, in order: [String]) -> String? {
        guard !order.isEmpty else { return nil }
        guard let selected, let index = order.firstIndex(of: selected) else {
            return direction > 0 ? order.first : order.last
        }
        return order[min(max(0, index + direction), order.count - 1)]
    }
}

/// Gathers the ids of the task rows on screen, in the order they are laid out.
struct TaskOrderKey: PreferenceKey {
    static let defaultValue: [String] = []

    static func reduce(value: inout [String], nextValue: () -> [String]) {
        value.append(contentsOf: nextValue())
    }
}

#if os(macOS)
/// Lets the task lists be worked from the keyboard: ↑ and ↓ move between tasks, Space ticks the
/// selected one off, Esc lets go of it, and → steps from the sidebar into the list.
///
/// It watches key presses in the planner window and leaves alone anything typed into a field, a
/// sheet or the quick-add palette, and the arrow keys while the sidebar is being navigated.
@MainActor
final class TaskKeyboard {
    static let shared = TaskKeyboard()

    private var monitor: Any?
    private weak var app: AppState?
    private weak var store: PlannerStore?

    func start(app: AppState, store: PlannerStore) {
        self.app = app
        self.store = store
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { TaskKeyboard.shared.handle(event) } ? nil : event
        }
    }

    /// Returns true if the key press was used.
    private func handle(_ event: NSEvent) -> Bool {
        guard let app, let store, let window = event.window,
              window.identifier?.rawValue.hasPrefix("main") == true,
              window.attachedSheet == nil, !app.showQuickAdd,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        else { return false }

        let responder = window.firstResponder
        // Typing in a field, or a focused button or picker, keeps its keys.
        if responder is NSText { return false }
        let inSidebar = responder is NSTableView
        if responder is NSControl, !inSidebar { return false }

        switch event.keyCode {
        case 125, 126: // down, up
            if app.selectedTaskID == nil, inSidebar { return false }
            let direction = event.keyCode == 125 ? 1 : -1
            guard let id = TaskKeys.move(from: app.selectedTaskID, by: direction, in: app.taskOrder) else { return false }
            app.selectTaskFromKeyboard(id)
            return true
        case 124: // right: from the sidebar into the list
            guard inSidebar, app.selectedTaskID == nil, let first = app.taskOrder.first else { return false }
            app.selectTaskFromKeyboard(first)
            return true
        case 49: // space
            guard let id = app.selectedTaskID, store.task(id) != nil else { return false }
            withAnimation(.snappy(duration: 0.3)) { store.toggleTask(id) }
            return true
        case 53: // escape
            guard app.selectedTaskID != nil else { return false }
            app.selectedTaskID = nil
            return true
        default:
            return false
        }
    }
}
#endif

/// Keeps the task chosen with the arrow keys in view.
private struct FollowsSelectedTask: ViewModifier {
    @Environment(AppState.self) private var app

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: app.keyboardMoves) {
                guard let id = app.selectedTaskID else { return }
                withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
    }
}

extension View {
    /// Put this on a scroll view of task rows.
    func followsSelectedTask() -> some View { modifier(FollowsSelectedTask()) }
}
