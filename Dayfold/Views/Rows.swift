import SwiftUI

struct TaskRow: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let task: PlannerTask
    var showDue = true
    var showFolder = true
    var compact = false
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    @Environment(\.isPhoneLayout) private var isPhone
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let folder = store.folder(task.folderID)
        HStack(alignment: .top, spacing: 10) {
            CheckCircle(isDone: task.isDone, progress: task.subtaskProgress, color: folder?.color ?? .appAccent) {
                withAnimation(.snappy(duration: 0.3)) { store.toggleTask(task.id) }
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                // On a phone the date sits beside the title only, so the chips get the full width. Very large
                // text leaves no room for it there, so it goes under the title.
                if isPhone, textSize.isAccessibilitySize {
                    title
                    marks
                } else if isPhone {
                    HStack(alignment: .top, spacing: 8) {
                        title
                        Spacer(minLength: 0)
                        marks
                    }
                } else {
                    title
                }
                // Compact rows keep to one line: the chips move out, and only the priority flag stays.
                if density.showsDetails || compact { chips(folder: folder) }
            }
            Spacer(minLength: isPhone ? 0 : 4)
            if !isPhone { marks }
        }
        .padding(.vertical, compact ? 6 : density.rowPadding)
        .padding(.horizontal, 10)
        .opacity(task.isDone ? 0.7 : 1)
        .rowHighlight(isSelected: app.selectedTaskID == task.id)
        .onTapGesture { app.selectedTaskID = app.selectedTaskID == task.id ? nil : task.id }
        .draggable("task:\(task.id)")
        #if os(iOS)
        .swipeActions(edge: .leading) {
            Button(task.isDone ? "Not Done" : "Done", systemImage: task.isDone ? "arrow.uturn.backward" : "checkmark") { store.toggleTask(task.id) }
                .tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { app.delete(task, from: store) }
            Button("Tomorrow", systemImage: "arrow.turn.up.right") { store.moveTask(task.id, to: Date().startOfDay.addingDays(1)) }
                .tint(.orange)
        }
        #endif
        .contextMenu { TaskRowMenu(task: task) }
        .id(task.id)
        .preference(key: TaskOrderKey.self, value: [task.id])
    }

    private var title: some View {
        StrikeText(text: task.title, isStruck: task.isDone)
            .lineLimit(compact ? 2 : 3)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// At the end of the row: the date, and in compact rows what the chips would have said.
    @ViewBuilder
    private var marks: some View {
        if !density.showsDetails, !compact, task.repeatRule != nil {
            Image(systemName: "repeat")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .help(task.repeatRule?.label ?? "")
        }
        if !density.showsDetails, !compact, task.priority != .none {
            Image(systemName: "flag.fill")
                .font(.caption2)
                .foregroundStyle(task.priority.color)
                .help("\(task.priority.label) priority")
        }
        if showDue, !compact, let label = DayText.due(task) {
            Text(label)
                .font(.caption)
                .foregroundStyle(isOverdue ? Color.red : Color.secondary)
        }
    }

    private var isOverdue: Bool {
        guard let due = task.due, !task.isDone else { return false }
        return due < Date().startOfDay
    }

    /// The project it belongs to. Projects are only in the Mac app.
    private var projectName: String? {
        #if os(macOS)
        store.project(task.place?.projectID)?.name
        #else
        nil
        #endif
    }

    @ViewBuilder
    private func chips(folder: Folder?) -> some View {
        let hasSubtasks = !task.subtasks.isEmpty
        let timeOnly = compact && task.hasTime && task.due != nil
        let project = projectName
        if task.priority != .none || hasSubtasks || !task.tags.isEmpty || (showFolder && folder != nil) || timeOnly
            || task.repeatRule != nil || task.estimate != nil || project != nil {
            FlowLayout(spacing: 5) {
                if timeOnly, let due = task.due {
                    Chip(text: DayText.time(due), systemImage: "clock")
                }
                if task.priority != .none {
                    Chip(text: task.priority.label, systemImage: "flag.fill", color: task.priority.color)
                }
                if let rule = task.repeatRule {
                    Chip(text: rule.shortLabel, systemImage: "repeat")
                }
                if let estimate = task.estimate {
                    Chip(text: DayText.duration(minutes: estimate), systemImage: "hourglass")
                }
                if hasSubtasks {
                    Chip(text: "\(task.subtasks.filter(\.isDone).count)/\(task.subtasks.count)", systemImage: "checklist")
                }
                if showFolder, let folder {
                    Chip(text: folder.name, systemImage: "folder", color: folder.color)
                }
                if let project { Chip(text: project, systemImage: Project.symbol) }
                ForEach(task.tags, id: \.self) { tag in
                    Chip(text: tag, systemImage: "number")
                }
            }
        }
    }
}

/// What a right-click on a task offers, the same wherever it is listed.
struct TaskRowMenu: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let task: PlannerTask

    var body: some View {
        Button(task.isDone ? "Mark as Not Done" : "Mark as Done") { store.toggleTask(task.id) }
        FocusMenu(task: task)
        Menu("Due") {
            Button("Today") { store.moveTask(task.id, to: Date().startOfDay) }
            Button("Tomorrow") { store.moveTask(task.id, to: Date().startOfDay.addingDays(1)) }
            Button("Next Week") { store.moveTask(task.id, to: Date().startOfDay.addingDays(7)) }
            Button("No Date") { store.moveTask(task.id, to: nil) }
        }
        Menu("Priority") {
            ForEach(Priority.allCases) { priority in
                Button(priority.label) { change { $0.priority = priority } }
            }
        }
        Menu("Estimate") {
            ForEach(PlannerTask.estimateChoices, id: \.self) { minutes in
                Button(DayText.duration(minutes: minutes)) { change { $0.estimate = minutes } }
            }
            Divider()
            Button("None") { change { $0.estimate = nil } }
        }
        Menu("Move to") {
            ForEach(store.folders) { folder in
                Button(folder.name) { change { $0.folderID = folder.id } }
            }
        }
        #if os(macOS)
        TaskProjectMenu(task: task)
        #endif
        Button("Save as Template") {
            if let template = store.saveAsTemplate([task], name: task.title) { app.openTemplates(template.id) }
        }
        Divider()
        Button("Delete", role: .destructive) { app.delete(task, from: store) }
    }

    private func change(_ edit: (inout PlannerTask) -> Void) {
        var copy = task
        edit(&copy)
        store.saveTask(copy)
    }
}

struct EventRow: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let event: PlannerEvent
    var compact = false
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let calendar = store.calendar(event.calendarID)
        let oneLine = !density.showsDetails && !compact
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(calendar?.color ?? .appAccent)
                .frame(width: 4)
            if oneLine {
                Text(event.title.isEmpty ? "Untitled" : event.title).lineLimit(1)
                Spacer(minLength: 8)
                Text(detail(calendar: calendar))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title.isEmpty ? "Untitled" : event.title)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail(calendar: calendar))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(textSize.isAccessibilitySize ? 3 : compact ? 2 : 1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, compact ? 6 : density.rowPadding)
        .padding(.horizontal, 10)
        .fixedSize(horizontal: false, vertical: true)
        .rowHighlight()
        .onTapGesture { app.editingEvent = event }
        .draggable("event:\(event.id)")
        #if os(iOS)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { store.deleteEvent(event.id) }
        }
        #endif
        .contextMenu {
            Button("Edit…") { app.editingEvent = event }
            Button("Show in Calendar") {
                app.calendarDate = event.start
                app.selection = .calendar
            }
            Divider()
            Button("Delete", role: .destructive) { store.deleteEvent(event.id) }
        }
    }

    private func detail(calendar: PlannerCalendar?) -> String {
        var parts = [event.isAllDay ? "All day" : DayText.timeRange(event.start, event.end)]
        if !compact, let calendar { parts.append(calendar.name) }
        if !event.location.isEmpty { parts.append(event.location) }
        if !compact, let rule = event.repeatRule { parts.append(rule.label) }
        return parts.joined(separator: " · ")
    }
}

struct HabitChip: View {
    @Environment(PlannerStore.self) private var store
    let habit: Habit
    var day = Date()

    var body: some View {
        let done = habit.isDone(on: day)
        Button {
            withAnimation(.snappy(duration: 0.25)) { store.toggleHabit(habit.id, on: day) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: done ? "checkmark.circle.fill" : habit.symbol)
                    .contentTransition(.symbolEffect(.replace))
                Text(habit.name)
                let streak = habit.streak()
                if streak > 1 {
                    Text("\(streak)")
                        .font(.caption.weight(.semibold))
                        .opacity(0.8)
                        .contentTransition(.numericText(value: Double(streak)))
                }
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(done ? Color.white : habit.color)
            .background(done ? habit.color : habit.color.opacity(0.13), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(done ? "Done today — click to undo" : "Mark as done today")
    }
}

/// An event on the Today timeline: time on the left, and a "Now" or "in 20 min" marker when it matters.
struct TimelineEventRow: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let event: PlannerEvent
    let now: Date
    /// True for the first event that hasn't started yet.
    let isNext: Bool
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let calendar = store.calendar(event.calendarID)
        let isNow = !event.isAllDay && event.start <= now && now < event.end
        let isPast = !event.isAllDay && event.end <= now

        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(event.isAllDay ? "All day" : DayText.time(event.start))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                if !event.isAllDay, density.showsDetails {
                    Text(DayText.duration(minutes: max(1, Int(event.end.timeIntervalSince(event.start) / 60))))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .timeColumn(width: 70, touchWidth: 80)

            RoundedRectangle(cornerRadius: 2)
                .fill(calendar?.color ?? .appAccent)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(event.title.isEmpty ? "Untitled" : event.title)
                        .fontWeight(isNow ? .semibold : .regular)
                        .lineLimit(2)
                    if isNow {
                        Text("Now")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.appAccent, in: Capsule())
                    } else if isNext, let label = startsIn {
                        Chip(text: label, systemImage: "clock", color: .appAccent)
                    }
                }
                if density.showsDetails {
                    Text(detail(calendar: calendar))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(textSize.isAccessibilitySize ? 3 : 1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, density.rowPadding)
        .padding(.horizontal, 10)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(isPast ? 0.5 : 1)
        .rowHighlight()
        .onTapGesture { app.editingEvent = event }
        .draggable("event:\(event.id)")
        #if os(iOS)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { store.deleteEvent(event.id) }
        }
        #endif
        .contextMenu {
            Button("Edit…") { app.editingEvent = event }
            Button("Show in Calendar") {
                app.calendarDate = event.start
                app.selection = .calendar
            }
            Divider()
            Button("Delete", role: .destructive) { store.deleteEvent(event.id) }
        }
    }

    /// "in 20 min" / "in 2 hr" for something starting within the next few hours.
    private var startsIn: String? {
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0, minutes <= 240 else { return nil }
        return "in \(DayText.duration(minutes: minutes))"
    }

    private func detail(calendar: PlannerCalendar?) -> String {
        var parts: [String] = []
        if !event.isAllDay { parts.append("until \(DayText.time(event.end))") }
        if let calendar { parts.append(calendar.name) }
        if !event.location.isEmpty { parts.append(event.location) }
        if let rule = event.repeatRule { parts.append(rule.label) }
        return parts.joined(separator: " · ")
    }
}
