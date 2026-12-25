import UserNotifications
#if os(macOS)
import AppKit
#endif

/// The real thing: UNUserNotificationCenter for alerts, NSDockTile for the badge. Create it exactly
/// once, in `DayfoldApp.init`, and only for a normal launch (never `--demo`, never under XCTest).
@MainActor
final class LiveNotificationClient: NSObject, NotificationClient, UNUserNotificationCenterDelegate {
    var onResponse: ((String, [String: String]) async -> Void)?
    private var center: UNUserNotificationCenter { .current() }

    override init() {
        super.init()
        // Must be in place before the app finishes launching, or a click that launched the app is lost.
        UNUserNotificationCenter.current().delegate = self
    }

    func permission() async -> NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return .authorized
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        #if os(iOS)
        case .ephemeral: return .authorized
        #endif
        @unknown default: return .denied
        }
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func registerActions(snoozeTitle: String) {
        let complete = UNNotificationAction(
            identifier: NotificationPlanner.completeAction, title: "Complete", options: [],
            icon: UNNotificationActionIcon(systemImageName: "checkmark.circle")
        )
        let snooze = UNNotificationAction(
            identifier: NotificationPlanner.snoozeAction, title: snoozeTitle, options: [],
            icon: UNNotificationActionIcon(systemImageName: "clock")
        )
        center.setNotificationCategories([
            UNNotificationCategory(identifier: NotificationPlanner.taskCategory, actions: [complete, snooze], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: NotificationPlanner.infoCategory, actions: [], intentIdentifiers: [], options: []),
        ])
    }

    func pendingIDs() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func deliveredIDs() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    func add(_ notification: PlannedNotification) async throws {
        try await center.add(Self.request(for: notification))
    }

    func removePending(_ ids: [String]) {
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    func removeDelivered(_ ids: [String]) {
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    func setDockBadge(_ count: Int?) {
        #if os(macOS)
        // NSDockTile needs no notification permission; UNUserNotificationCenter.setBadgeCount does.
        NSApplication.shared.dockTile.badgeLabel = count.flatMap { $0 > 0 ? "\($0)" : nil }
        #else
        center.setBadgeCount(count ?? 0) { _ in }
        #endif
    }

    nonisolated static func request(for notification: PlannedNotification, calendar: Calendar = .current) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.categoryIdentifier = notification.hasTaskActions ? NotificationPlanner.taskCategory : NotificationPlanner.infoCategory
        content.threadIdentifier = notification.kind.rawValue
        content.userInfo = notification.userInfo
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: notification.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: notification.id, content: content, trigger: trigger)
    }

    // MARK: UNUserNotificationCenterDelegate
    //
    // The completion-handler forms are used on purpose. macOS does not say which thread it calls these
    // on, and with the `async` forms Swift would call the system's completion handler from one of its
    // own background threads. Here the handler is called either at once, on the thread macOS used, or
    // on the main actor after the work is done; only two plain values cross to the main actor.

    /// Without this, nothing is shown while Dayfold is the frontmost app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// Also how a click reaches an app that macOS has just launched for it.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action: String
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier: action = NotificationPlanner.openAction
        case UNNotificationDismissActionIdentifier: return completionHandler()
        default: action = response.actionIdentifier
        }
        var info: [String: String] = [:]
        for (key, value) in response.notification.request.content.userInfo {
            if let key = key as? String, let value = value as? String { info[key] = value }
        }
        Task { @MainActor in
            await self.onResponse?(action, info)
            completionHandler()
        }
    }
}
