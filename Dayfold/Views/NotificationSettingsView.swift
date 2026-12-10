import SwiftUI

/// The Notifications part of Settings. Drop it into the settings `Form` as one line.
struct NotificationSettingsSection: View {
    @Environment(NotificationCoordinator.self) private var notifications
    @Environment(PlannerStore.self) private var store
    @AppStorage(EventKitSource.newEventAlertsKey) private var newEventAlerts = true

    var body: some View {
        @Bindable var notifications = notifications
        let status = notifications.status
        let isOn = notifications.settings.isEnabled

        Section("Notifications") {
            Toggle("Allow notifications", isOn: Binding(
                get: { notifications.settings.isEnabled },
                set: { isOn in Task { await notifications.setEnabled(isOn) } }
            ))
            statusRow(status)

            if isOn {
                Group {
                    row("Task alerts", isOn: taskAlerts) {
                        Text("untimed at").foregroundStyle(.secondary)
                        timePicker($notifications.settings.untimedTaskMinutes)
                    }
                    row("Event alerts", isOn: eventAlerts) {
                        Picker("Event alert lead time", selection: $notifications.settings.eventLeadMinutes) {
                            Text("At start").tag(0)
                            ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                                Text("\(DayText.duration(minutes: minutes)) before").tag(minutes)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if store.mode == .apple {
                        Text("Reminders and Calendar alert you for these on all your devices (see below), so they start switched off here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    row("Morning brief", isOn: $notifications.settings.morningBrief) {
                        timePicker($notifications.settings.morningBriefMinutes)
                    }
                    row("Evening habit nudge", isOn: $notifications.settings.habitNudge) {
                        timePicker($notifications.settings.habitNudgeMinutes)
                    }
                    Picker("Snooze for", selection: $notifications.settings.snoozeMinutes) {
                        ForEach([15, 30, 60, 180], id: \.self) { minutes in
                            Text(DayText.duration(minutes: minutes)).tag(minutes)
                        }
                    }
                }
                .disabled(status == .denied)
            }
        }
        if store.mode == .apple {
            // These alerts are written into Reminders and Calendar themselves, so they also arrive on
            // an iPhone or Watch that syncs with this Mac, whether or not Dayfold's own are allowed.
            Section("Alerts on your other devices") {
                LabeledContent("Tasks with a time") { Text("Alert at that time").foregroundStyle(.secondary) }
                Toggle("Add an alert to new events", isOn: $newEventAlerts)
                if newEventAlerts {
                    Picker("New event alert", selection: $notifications.settings.eventLeadMinutes) {
                        Text("At start").tag(0)
                        ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                            Text("\(DayText.duration(minutes: minutes)) before").tag(minutes)
                        }
                    }
                }
                Text("Dayfold saves these alerts in Apple Reminders and Calendar, so your iPhone and Apple Watch alert you too. An event or reminder that already has its own alerts keeps them. They arrive as Reminders and Calendar notifications, so those apps need to be allowed to notify on each device, and a Focus such as Sleep can silence them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        Section("Dock") {
            Toggle("Show how many tasks are left today", isOn: $notifications.settings.dockBadge)
        }
    }

    private var taskAlerts: Binding<Bool> {
        Binding(
            get: { notifications.settings.alertsForTasks(in: store.mode) },
            set: { notifications.settings.taskAlerts = $0 }
        )
    }

    private var eventAlerts: Binding<Bool> {
        Binding(
            get: { notifications.settings.alertsForEvents(in: store.mode) },
            set: { notifications.settings.eventAlerts = $0 }
        )
    }

    /// A switch with its detail control beside it, shown only while the switch is on.
    private func row<Detail: View>(_ title: String, isOn: Binding<Bool>, @ViewBuilder detail: () -> Detail) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                if isOn.wrappedValue { detail() }
                // Inside a row's trailing content a toggle would otherwise fall back to a checkbox.
                Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ status: NotificationStatus) -> some View {
        switch status {
        case .off:
            caption("Alerts for tasks and events, a morning brief and an evening habit nudge. macOS asks for permission the first time you turn this on.")
        case .demo:
            caption("This is a demo, so nothing is sent to macOS.")
        case .waiting:
            // macOS may show its request only briefly, or not at all; the button is the way out either way.
            VStack(alignment: .leading, spacing: 6) {
                Label("macOS hasn't allowed Dayfold to notify you yet. Answer Dayfold's request at the top right of the screen or in Notification Centre, or allow it in System Settings.", systemImage: "hourglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Notification Settings…") { NotificationSettingsSection.openSystemSettings() }
            }
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Label("Notifications are turned off for Dayfold in System Settings.", systemImage: "bell.slash")
                    .font(.callout)
                    .foregroundStyle(.orange)
                Button("Open Notification Settings…") { NotificationSettingsSection.openSystemSettings() }
            }
        case .active:
            let count = notifications.isLive ? notifications.scheduled.count : notifications.plan().count
            caption(count == 0 ? "Nothing to alert you about in the next 7 days." : count == 1 ? "1 alert scheduled for the next 7 days." : "\(count) alerts scheduled for the next 7 days.")
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func timePicker(_ minutes: Binding<Int>) -> some View {
        DatePicker(
            "Time",
            selection: Binding(
                get: { NotificationPlanner.time(minutes.wrappedValue, on: Date(), calendar: .current) ?? Date() },
                set: { minutes.wrappedValue = NotificationPlanner.minutes(of: $0) }
            ),
            displayedComponents: .hourAndMinute
        )
        .labelsHidden()
        .fixedSize()
    }

    static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The Notifications tab of the Settings window.
struct NotificationSettingsPane: View {
    var body: some View {
        Form { NotificationSettingsSection() }
            .formStyle(.grouped)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shows the planner window and goes to whatever a clicked alert was about. Attach it to a view that
/// exists from launch (the menu bar label), because the planner window may be closed.
struct NotificationRouter: ViewModifier {
    @Environment(NotificationCoordinator.self) private var notifications
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: notifications.pendingRoute, initial: true) { _, route in
            guard let route else { return }
            notifications.pendingRoute = nil
            DockPresence.shared.show()
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            switch route {
            case .task(let id):
                app.selection = .today
                if store.task(id) != nil { app.reveal(.task(id), in: store) }
            case .event(let id):
                app.selection = .calendar
                if store.event(id) != nil { app.reveal(.event(id), in: store) }
            case .today:
                app.selection = .today
            case .habits:
                app.selection = .habits
            }
        }
    }
}
