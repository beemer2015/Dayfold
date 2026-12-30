import SwiftUI

/// "Remind me": a moment to pick with one click, or a day, a time and how early the alert should come.
///
/// Changes show in the line being added at once. Until one is made nothing is set, so opening this and
/// clicking away again leaves the line as it was; Done takes what is showing.
struct ReminderPicker: View {
    @Environment(PlannerStore.self) private var store
    @Environment(NotificationCoordinator.self) private var notifications: NotificationCoordinator?
    /// The line as it reads without any picks, and with them.
    var typed: ParsedEntry
    var entry: ParsedEntry
    @Binding var choices: EntryChoices
    var close: () -> Void
    /// When this was opened, so what it offers holds still while it is open.
    @State private var opened = DebugClock.now ?? Date()
    @FocusState private var isTimeFocused: Bool

    /// The reminder as it stands, or as it would be if Done were pressed now.
    private var shown: ParsedEntry {
        guard !entry.isReminder else { return entry }
        var picks = choices
        picks.startReminder(for: entry, now: opened)
        return picks.applied(to: typed, now: opened)
    }

    private func change(_ edit: (inout EntryChoices) -> Void) {
        var picks = choices
        if !entry.isReminder { picks.startReminder(for: entry, now: opened) }
        edit(&picks)
        choices = picks
    }

    var body: some View {
        let shown = shown
        VStack(alignment: .leading, spacing: 10) {
            Text("Remind me").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(ReminderMoment.choices(now: opened)) { moment in
                    momentButton(moment, isPicked: entry.isReminder && entry.start() == moment.date)
                }
            }
            DatePicker("Date", selection: Binding(
                get: { shown.day ?? opened.startOfDay },
                set: { day in change { $0.day = .some(day.startOfDay) } }
            ), in: min(shown.day ?? opened, opened).startOfDay..., displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            Divider()
            HStack {
                Text("Time")
                Spacer()
                DatePicker("Time", selection: Binding(
                    get: { shown.start() ?? opened },
                    set: { date in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        change { $0.minutes = .some((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) }
                    }
                ), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .fixedSize()
                .focused($isTimeFocused)
            }
            HStack {
                Text("Alert")
                Spacer()
                Picker("Alert", selection: Binding(
                    get: { shown.alertBefore ?? 0 },
                    set: { minutes in change { $0.alertBefore = .some(minutes == 0 ? nil : minutes) } }
                )) {
                    Text(PlannerTask.alertLabel(nil)).tag(0)
                    Divider()
                    ForEach(PlannerTask.alertChoices, id: \.self) { Text(PlannerTask.alertLabel($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            note(for: shown)
            HStack {
                if entry.isReminder {
                    Button("No Reminder") {
                        choices.clearReminder(typed: typed)
                        close()
                    }
                } else {
                    Button("Cancel", action: close)
                }
                Spacer()
                Button("Done") {
                    change { _ in }
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .popoverSize(width: 270)
        // The time can be typed straight away, and Return takes it.
        .task { isTimeFocused = true }
    }

    private func momentButton(_ moment: ReminderMoment, isPicked: Bool) -> some View {
        Button {
            choices.setReminder(moment.date)
            close()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(moment.label).font(.callout.weight(.medium))
                Text(DayText.time(moment.date))
                    .font(.caption)
                    .foregroundStyle(isPicked ? Color.white.opacity(0.85) : .secondary)
            }
            .lineLimit(1)
            .foregroundStyle(isPicked ? Color.white : .primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isPicked ? Color.appAccent : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("\(DayText.relative(moment.date)), \(DayText.time(moment.date))")
    }

    /// Says so when no alert would come.
    @ViewBuilder
    private func note(for shown: ParsedEntry) -> some View {
        if shown.alertHasPassed(now: DebugClock.now ?? Date()) {
            Label("That moment has passed, so no alert will come.", systemImage: "bell.slash")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let notifications, !notifications.speaksUpForTasks(in: store.mode) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("Dayfold's alerts are off.", systemImage: "bell.slash").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Turn On") { Task { await notifications.turnOnTaskAlerts() } }
                    .controlSize(.small)
            }
            .font(.caption)
        }
    }
}
