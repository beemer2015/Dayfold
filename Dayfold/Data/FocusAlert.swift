import AppKit
import UserNotifications

/// Tells the person a focus session or break has ended: a sound always, and a banner when Dayfold
/// is allowed to show alerts. Used only for a normal launch, never in demo runs or tests.
enum FocusAlert {
    @MainActor
    static func post(title: String, detail: String) {
        NSSound(named: "Glass")?.play()
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = detail
            // The sound has already played; a second one from the banner would double it.
            center.add(UNNotificationRequest(identifier: "dayfold.focus.finished", content: content, trigger: nil))
        }
    }
}
