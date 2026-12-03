import AppKit

/// Dayfold lives in the menu bar. Its Dock icon (and its place in the ⌘Tab switcher) is there only
/// while one of its windows is open: close the last window and the app carries on as a menu bar
/// item alone; open the planner again and the Dock icon comes back.
@MainActor
final class DockPresence {
    static let shared = DockPresence()

    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // A window is going away: if it was the last one, leave the Dock.
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { DockPresence.shared.windowWillClose(closing) }
        })
        // A window came forward: make sure the Dock icon is showing.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSApplication.didBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DockPresence.shared.showIfWindowOpen() }
            })
        }
    }

    /// Call just before opening a window from the menu bar, so the Dock icon and the app's menus
    /// are in place by the time the window appears.
    func show() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
    }

    private func windowWillClose(_ closing: NSWindow?) {
        guard let closing, Self.isAppWindow(closing) else { return }
        // The closing window still counts as visible at this point, so leave it out.
        let othersOpen = NSApp.windows.contains { $0 !== closing && Self.isAppWindow($0) }
        guard !othersOpen, NSApp.activationPolicy() == .regular else { return }
        NSApp.setActivationPolicy(.accessory)
        // With no windows and no Dock icon there is nothing left to be "in front" with:
        // hand the keyboard back to whichever app is behind.
        NSApp.deactivate()
    }

    private func showIfWindowOpen() {
        guard NSApp.activationPolicy() != .regular, NSApp.windows.contains(where: Self.isAppWindow) else { return }
        NSApp.setActivationPolicy(.regular)
    }

    /// The planner and Settings windows count; the menu bar panel, the status item and sheets do not.
    private static func isAppWindow(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel), window.level == .normal, window.styleMask.contains(.titled), window.sheetParent == nil else { return false }
        return window.isVisible || window.isMiniaturized
    }
}
