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

        Section(Self.mainSection) {
            Toggle("Allow notifications", isOn: Binding(
                get: { notifications.settings.isEnabled },
                set: { isOn in Task { await notifications.setEnabled(isOn) } }
            ))
            statusRow(status)

            if isOn {
                Group {
                    row("Task alerts", isOn: taskAlerts, detailTitle: "Tasks without a time, at") {
                        #if os(macOS)
                        Text("untimed at").foregroundStyle(.secondary)
                        #endif
                        timePicker($notifications.settings.untimedTaskMinutes)
                    }
                    row("Event alerts", isOn: eventAlerts, detailTitle: "When") {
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
                    row("Morning brief", isOn: $notifications.settings.morningBrief, detailTitle: "Time") {
                        timePicker($notifications.settings.morningBriefMinutes)
                    }
                    row("Evening habit nudge", isOn: $notifications.settings.habitNudge, detailTitle: "Time") {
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
            // every other device that syncs with this one, whether or not Dayfold's own are allowed.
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
                Text("Dayfold saves these alerts in Apple Reminders and Calendar, so \(Self.otherDevices) alert you too. An event or reminder that already has its own alerts keeps them. They arrive as Reminders and Calendar notifications, so those apps need to be allowed to notify on each device, and a Focus such as Sleep can silence them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        Section(Self.badgeSection) {
            Toggle("Show how many tasks are left today", isOn: $notifications.settings.dockBadge)
        }
    }

    #if os(macOS)
    private static let mainSection = "Notifications"
    private static let otherDevices = "your iPhone and Apple Watch"
    private static let badgeSection = "Dock"
    private static let whereToAnswer = "Answer Dayfold's request at the top right of the screen or in Notification Centre, or allow it in System Settings."
    #else
    /// The page itself is called Notifications.
    private static let mainSection = ""
    private static let otherDevices = "your Mac and Apple Watch"
    private static let badgeSection = "App icon"
    private static let whereToAnswer = "Allow it in Settings."
    #endif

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

    /// A switch with its detail control, shown only while the switch is on: beside it on a Mac, and in a row
    /// of its own, named `detailTitle`, on an iPhone or iPad.
    @ViewBuilder
    private func row<Detail: View>(_ title: String, isOn: Binding<Bool>, detailTitle: String, @ViewBuilder detail: () -> Detail) -> some View {
        #if os(iOS)
        Toggle(title, isOn: isOn)
        if isOn.wrappedValue {
            LabeledContent { detail() } label: { Text(detailTitle).foregroundStyle(.secondary) }
        }
        #else
        LabeledContent(title) {
            HStack(spacing: 8) {
                if isOn.wrappedValue { detail() }
                // Inside a row's trailing content a toggle would otherwise fall back to a checkbox.
                Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
        #endif
    }

    @ViewBuilder
    private func statusRow(_ status: NotificationStatus) -> some View {
        switch status {
        case .off:
            caption("Alerts for tasks and events, a morning brief and an evening habit nudge. \(DeviceText.system) asks for permission the first time you turn this on.")
        case .demo:
            caption("This is a demo, so nothing is sent to \(DeviceText.system).")
        case .waiting:
            // macOS may show its request only briefly, or not at all; the button is the way out either way.
            VStack(alignment: .leading, spacing: 6) {
                Label("\(DeviceText.system) hasn't allowed Dayfold to notify you yet. \(Self.whereToAnswer)", systemImage: "hourglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Notification Settings…") { NotificationSettingsSection.openSystemSettings() }
            }
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Label("Notifications are turned off for Dayfold in \(DeviceText.settingsApp).", systemImage: "bell.slash")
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

    static func openSystemSettings() { SystemSettings.notifications.open() }
}

#if os(macOS)
/// The Notifications tab of the Settings window.
struct NotificationSettingsPane: View {
    var body: some View {
        Form { NotificationSettingsSection() }
            .formStyle(.grouped)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif

/// Shows the planner window and goes to whatever a clicked alert was about. Attach it to a view that
/// exists from launch (the menu bar label), because the planner window may be closed.
struct NotificationRouter: ViewModifier {
    @Environment(NotificationCoordinator.self) private var notifications
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        content.onChange(of: notifications.pendingRoute, initial: true) { _, route in
            guard let route else { return }
            notifications.pendingRoute = nil
            #if os(macOS)
            DockPresence.shared.show()
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            show(route)
            #else
            app.openFromOutside { show(route) }
            #endif
        }
    }

    private func show(_ route: NotificationRoute) {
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
