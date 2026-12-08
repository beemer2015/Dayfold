import AppKit
import CoreSpotlight

/// The few things that need the app to have finished launching: the system-wide shortcut, and
/// starting quietly when macOS opened Dayfold at login.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// True when macOS started Dayfold as a login item. It then stays in the menu bar, with no window.
    @MainActor static var launchedAtLogin = false
    /// Whether this run should own the system-wide shortcut (not in `--demo`, not under test).
    @MainActor static var usesGlobalShortcut = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == AEEventID(kAEOpenApplication),
           event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            AppDelegate.launchedAtLogin = true
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("main") == true { window.close() }
            }
        }
        if AppDelegate.usesGlobalShortcut {
            GlobalHotKey.shared.onPress = { QuickCapturePanel.shared.toggle() }
            GlobalHotKey.shared.apply(.current)
        }
    }

    /// A Dayfold result was chosen in Spotlight. The menu bar item, which is always there, opens the
    /// planner on it.
    func application(
        _ application: NSApplication, continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
        NotificationCenter.default.post(name: .openSpotlightResult, object: identifier)
        return true
    }
}
