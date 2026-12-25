import UserNotifications
#if os(macOS)
import AppKit

/// Tells the person a focus session or break has ended: a sound always, and a banner when Dayfold
/// is allowed to show alerts. Used only for a normal launch, never in demo runs or tests.
enum FocusAlert {
    @MainActor
    static func post(title: String, detail: String) {
        NSSound(named: "Glass")?.play()
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = detail
            // The sound has already played; a second one from the banner would double it.
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "dayfold.focus.finished", content: content, trigger: nil))
        }
    }
}
#else
import UIKit

/// Tells the person a focus session or break has ended. iOS stops an app soon after it leaves the
/// screen, so the alert is booked with the system when the countdown starts, and taken back if it is
/// paused or stopped. Used only for a normal launch, never in demo runs or tests.
@MainActor
final class FocusAlert {
    /// Not one of the "dayfold." alerts: `NotificationCoordinator` withdraws any of those it didn't plan.
    private static let identifier = "focus.finished"

    private var endsAt: Date?

    func follow(_ focus: FocusTimer) {
        focus.onChange = { [weak self] run in self?.book(run) }
        focus.onFinish = { [weak self] title, detail in self?.finished(title: title, detail: detail) }
        // A countdown that was running when the app was last closed.
        if focus.run != nil { book(focus.run) }
    }

    private func book(_ run: FocusTimer.Run?) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        guard let run else { return }
        endsAt = run.endsAt
        guard let endsAt = run.endsAt else { return }
        let isRest = run.kind == .rest
        let title = isRest ? "Break over" : "Focus session done"
        let detail = isRest ? "Ready for the next one?" : "“\(run.title)”. Time for a short break."
        Task {
            // Starting a countdown is when an alert starts to matter, so this is when iOS is asked.
            guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true, self.endsAt == endsAt else { return }
            // A second late, so that with Dayfold on the screen its own clock gets there first.
            let wait = endsAt.timeIntervalSinceNow + 1
            guard wait > 1 else { return }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: Self.content(title, detail), trigger: trigger))
        }
    }

    private func finished(title: String, detail: String) {
        defer { endsAt = nil }
        let center = UNUserNotificationCenter.current()
        // Back on the screen after the time ran out: the system has already said so.
        if let endsAt, Date().timeIntervalSince(endsAt) > 1 {
            center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        center.add(UNNotificationRequest(identifier: Self.identifier, content: Self.content(title, detail), trigger: nil))
    }

    private static func content(_ title: String, _ detail: String) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = detail
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        return content
    }
}
#endif
