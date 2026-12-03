#if DEBUG
import AppKit
import SwiftUI

/// Debug scenes for notifications, e.g. `Dayfold --demo --scene notifications`. macOS can't be made to
/// show an alert without a person, so these show what would be scheduled and run the alert actions
/// through the real coordinator and store.
///
/// Attached to RootView in `DayfoldApp`, beside the existing debug task, so DebugSnapshots.swift needs
/// no edit. Every scene refuses to run on a live coordinator: without `--demo` it could tick off a real
/// task or change real settings.
struct NotificationDebugScenes: ViewModifier {
    let store: PlannerStore
    let app: AppState
    let notifications: NotificationCoordinator
    @Environment(\.openSettings) private var openSettings

    private static var previewWindow: NSWindow?

    /// The name after `--scene`, if any.
    static var requested: String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--scene"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    func body(content: Content) -> some View {
        content.task { await run() }
    }

    private func run() async {
        guard let scene = Self.requested, scene.hasPrefix("notification") || scene.hasPrefix("settings-") else { return }
        guard !notifications.isLive else {
            print("Notification debug scenes only run with --demo; ignoring --scene \(scene).")
            return
        }
        // Run after DebugScenes.applyIfRequested (600 ms), whose default case selects Today.
        try? await Task.sleep(for: .milliseconds(900))

        switch scene {
        case "notifications", "notifications-denied", "notifications-waiting", "notifications-off":
            // The settings beside the alerts the planner would schedule. Uses its own coordinator so a
            // status can be forced; it has no client, so nothing is sent anywhere.
            let preview = NotificationCoordinator(store: store, client: nil, defaults: nil)
            if scene != "notifications-off" {
                preview.settings.isEnabled = true
                preview.settings.dockBadge = true
                preview.debugStatus = ["notifications-denied": .denied, "notifications-waiting": .waiting][scene] ?? .active
            }
            let host = NSHostingView(rootView: NotificationPreview().environment(preview).environment(store))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Notifications"
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
            Self.previewWindow = window
        case "notification-complete":
            // What the Complete button on an alert does, end to end.
            if let task = store.tasks(on: Date()).first(where: { !$0.isDone && $0.hasTime }) ?? store.tasks.first(where: { !$0.isDone }) {
                await notifications.handle(action: NotificationPlanner.completeAction, userInfo: ["kind": "taskDue", "taskID": task.id])
            }
        case "notification-open":
            // What clicking an alert does: the router shows the planner window on that task.
            app.selection = .notes
            if let task = store.tasks(on: Date()).first(where: { !$0.isDone }) ?? store.tasks.first(where: { !$0.isDone }) {
                await notifications.handle(action: NotificationPlanner.openAction, userInfo: ["kind": "taskDue", "taskID": task.id])
            }
        case "settings-notifications":
            // The real Settings window on its Notifications tab (see `SettingsTab.initial`).
            notifications.settings.isEnabled = true
            notifications.settings.dockBadge = true
            openSettings()
        case "settings-general", "settings-appearance", "settings-data":
            openSettings()
        default:
            break
        }
    }
}

/// The alerts the planner would schedule, as a list. Used by the `--scene notifications` debug window.
struct NotificationPlanList: View {
    var planned: [PlannedNotification]
    var badge: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Scheduled alerts").font(.headline)
                Text("\(planned.count)").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let badge { Chip(text: "Dock badge \(badge)", systemImage: "app.badge", color: .red) }
            }
            if planned.isEmpty {
                EmptyHint(text: "Nothing to alert you about in the next 7 days.", symbol: "bell.slash")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(planned) { item in
                        row(item)
                        if item.id != planned.last?.id { Divider().padding(.leading, 38) }
                    }
                }
                .cardBackground(cornerRadius: 12)
            }
        }
    }

    private func row(_ item: PlannedNotification) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item.symbol).foregroundStyle(.tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text(item.body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if item.hasTaskActions { Chip(text: "Complete · Snooze") }
            Text("\(DayText.relative(item.fireDate)) \(DayText.time(item.fireDate))")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
    }
}

/// Settings beside the resulting plan, for checking the feature by eye without macOS showing anything.
struct NotificationPreview: View {
    @Environment(NotificationCoordinator.self) private var notifications

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Form { NotificationSettingsSection() }
                .formStyle(.grouped)
                .frame(width: 460)
            ScrollView {
                NotificationPlanList(
                    planned: notifications.plan(),
                    badge: notifications.settings.dockBadge ? notifications.badgeCount : nil
                )
                .padding(20)
            }
            .frame(width: 460)
        }
        .frame(height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
#endif
