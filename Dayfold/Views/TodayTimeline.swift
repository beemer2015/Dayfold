import SwiftUI

/// Today in the order it happens: events and tasks with a time, and the free stretches between them.
/// Below that what has no time yet, each with the next times there is room for it, to give it one
/// with a click.
struct TodayTimeline: View {
    @Environment(PlannerStore.self) private var store
    @AppStorage("planStartHour") private var startHour = 9
    @AppStorage("planEndHour") private var endHour = 18
    let now: Date
    let events: [PlannerEvent]
    let tasks: [PlannerTask]
    let overdue: [PlannerTask]
    /// How wide the page is, which decides how many times a row has room to offer.
    @State private var width: CGFloat = 800

    private enum Item: Identifiable {
        case event(PlannerEvent), task(PlannerTask), free(DateInterval)

        var id: String {
            switch self {
            case .event(let event): "event-" + event.id
            case .task(let task): "task-" + task.id
            case .free(let span): "free-\(span.start.timeIntervalSinceReferenceDate)"
            }
        }
        var start: Date {
            switch self {
            case .event(let event): event.isAllDay ? .distantPast : event.start
            case .task(let task): task.due ?? .distantPast
            case .free(let span): span.start
            }
        }
    }

    var body: some View {
        let hours = PlanningHours(start: startHour, end: endHour)
        let free = store.freeStretches(on: now, hours: hours, now: now)
        let freeTomorrow = store.freeStretches(on: now.startOfDay.addingDays(1), hours: hours, now: now)
        let timed = tasks.filter(\.hasTime)
        let untimed = tasks.filter { !$0.hasTime }
        let open = untimed.filter { !$0.isDone }, done = untimed.filter(\.isDone)
        // A gap shorter than half an hour is not worth a line.
        let gaps = free.filter { $0.duration >= 1_800 }
        let items = (events.map(Item.event) + timed.map(Item.task) + gaps.map(Item.free)).sorted { $0.start < $1.start }
        let nextID = events.first { !$0.isAllDay && $0.start > now }?.id

        VStack(alignment: .leading, spacing: 24) {
            PlannerSection(title: "Your day", count: events.isEmpty && timed.isEmpty ? nil : events.count + timed.count) {
                ForEach(items) { item in
                    switch item {
                    case .event(let event): TimelineEventRow(event: event, now: now, isNext: event.id == nextID)
                    case .task(let task):
                        TimelineTaskRow(task: task, now: now, next: starts(for: task, today: free, tomorrow: freeTomorrow).first, isNarrow: isNarrow)
                    case .free(let span): gap(span)
                    }
                }
                if store.showsLoading {
                    EmptyHint(text: "Loading…")
                } else if items.isEmpty {
                    EmptyHint(text: "Nothing with a time today.", symbol: "calendar")
                }
            }
            if !overdue.isEmpty {
                PlannerSection(title: "Overdue", count: overdue.count, tint: .red) {
                    ForEach(overdue) { UntimedTaskRow(task: $0, starts: starts(for: $0, today: free, tomorrow: freeTomorrow), now: now) }
                }
            }
            if !open.isEmpty {
                PlannerSection(title: "No time yet", count: open.count) {
                    ForEach(open) { UntimedTaskRow(task: $0, starts: starts(for: $0, today: free, tomorrow: freeTomorrow), now: now) }
                }
            }
            if !done.isEmpty {
                PlannerSection(title: "Done", count: done.count) {
                    ForEach(done) { UntimedTaskRow(task: $0, starts: [], now: now) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var isNarrow: Bool { width < 520 }

    /// Up to three times there is room for the task: the start of each gap today that is long enough
    /// or, when there is none, tomorrow's.
    private func starts(for task: PlannerTask, today: [DateInterval], tomorrow: [DateInterval]) -> [Date] {
        let length = Double(max(5, task.estimate ?? PlannerTask.defaultMinutes)) * 60
        let fitting = today.filter { $0.duration >= length }
        let found = fitting.isEmpty ? tomorrow.filter { $0.duration >= length } : fitting
        return found.prefix(isNarrow ? 1 : width < 680 ? 2 : 3).map(\.start)
    }

    private func gap(_ span: DateInterval) -> some View {
        HStack(spacing: 12) {
            Text(DayText.time(span.start))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .timeColumn(width: 70, touchWidth: 80)
            HStack(spacing: 8) {
                Text("\(DayText.duration(minutes: Int(span.duration / 60))) free")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                DashedLine()
                    .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .frame(height: 1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(DayText.duration(minutes: Int(span.duration / 60))) free from \(DayText.time(span.start))")
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: 0, y: rect.midY))
            $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

// MARK: Rows

/// What a task's row does in the timeline, as in the list: a click opens it beside, it can be dragged
/// and right-clicked, and the arrow keys find it.
private struct TaskRowActions: ViewModifier {
    @Environment(AppState.self) private var app
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    let task: PlannerTask

    func body(content: Content) -> some View {
        content
            .padding(.vertical, density.rowPadding)
            .padding(.horizontal, 10)
            .rowHighlight(isSelected: app.selectedTaskID == task.id)
            .onTapGesture { app.selectedTaskID = app.selectedTaskID == task.id ? nil : task.id }
            .draggable("task:\(task.id)")
            .contextMenu { TaskRowMenu(task: task) }
            .id(task.id)
            .preference(key: TaskOrderKey.self, value: [task.id])
    }
}

/// A task with a time, among the day's events: push it back a quarter of an hour, or start on it.
private struct TimelineTaskRow: View {
    @Environment(PlannerStore.self) private var store
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    let task: PlannerTask
    let now: Date
    /// The next time there is room for it.
    let next: Date?
    let isNarrow: Bool

    private var minutes: Int { task.estimate ?? PlannerTask.defaultMinutes }

    var body: some View {
        let folder = store.folder(task.folderID)
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(task.due.map(DayText.time) ?? "").font(.callout.weight(.medium)).monospacedDigit()
                if density.showsDetails {
                    Text(DayText.duration(minutes: minutes)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .timeColumn(width: 70, touchWidth: 80)
            // It takes the place of an event's coloured bar, so titles line up.
            CheckCircle(isDone: task.isDone, progress: task.subtaskProgress, color: folder?.color ?? .appAccent, size: 16) {
                withAnimation(.snappy(duration: 0.3)) { store.toggleTask(task.id) }
            }
            .frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    StrikeText(text: task.title, isStruck: task.isDone).lineLimit(1)
                    PriorityFlag(task: task)
                }
                let names = [folder?.name, store.project(task.place?.projectID)?.name].compactMap(\.self)
                if density.showsDetails, !names.isEmpty {
                    Text(names.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.leading, 2)
            Spacer(minLength: 8)
            if !task.isDone { buttons }
        }
        .opacity(task.isDone ? 0.6 : 1)
        .modifier(TaskRowActions(task: task))
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 8) {
            if let later = task.due?.addingMinutes(15), later > now {
                Button("+15 min") { store.setTime(later, for: task.id) }
                    .help("Push it back to \(DayText.time(later))")
            } else if let next {
                // Its time has gone by, so a quarter of an hour more would not help.
                Button(next.isSameDay(as: now) ? DayText.time(next) : "Tomorrow \(DayText.time(next))") { store.setTime(next, for: task.id) }
                    .help("Its time has passed. There is room for it at \(DayText.time(next))\(next.isSameDay(as: now) ? "" : " tomorrow")")
            }
            if let focus {
                if focus.isFocusing(on: task.id) {
                    Button(focus.clockText, systemImage: "stop.fill") { focus.stop() }
                        .monospacedDigit()
                        .help("Stop focusing on this")
                } else if isNarrow {
                    start(focus).labelStyle(.iconOnly)
                } else {
                    start(focus)
                }
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private func start(_ focus: FocusTimer) -> some View {
        Button("Start", systemImage: "play.fill") { focus.start(task: task, minutes: minutes) }
            .help("Focus on this for \(DayText.duration(minutes: minutes))")
    }
}

/// A task for today without a time, and the next times there is room for it.
private struct UntimedTaskRow: View {
    @Environment(PlannerStore.self) private var store
    let task: PlannerTask
    let starts: [Date]
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            CheckCircle(isDone: task.isDone, progress: task.subtaskProgress, color: store.folder(task.folderID)?.color ?? .appAccent) {
                withAnimation(.snappy(duration: 0.3)) { store.toggleTask(task.id) }
            }
            StrikeText(text: task.title, isStruck: task.isDone).lineLimit(1)
            PriorityFlag(task: task)
            if !task.isDone {
                Text(DayText.duration(minutes: task.estimate ?? PlannerTask.defaultMinutes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(task.estimate == nil ? "The usual length, as it has no estimate" : "Its estimate")
                if let due = task.due, due < now.startOfDay {
                    Text(DayText.relative(due)).font(.caption).foregroundStyle(.red).lineLimit(1).fixedSize()
                }
                Spacer(minLength: 8)
                offers
            } else {
                Spacer(minLength: 8)
            }
        }
        .opacity(task.isDone ? 0.6 : 1)
        .modifier(TaskRowActions(task: task))
    }

    @ViewBuilder
    private var offers: some View {
        if let first = starts.first {
            let isTomorrow = !first.isSameDay(as: now)
            HStack(spacing: 8) {
                if isTomorrow { Text("Tomorrow").font(.caption).foregroundStyle(.secondary) }
                ForEach(starts, id: \.self) { start in
                    Button { store.setTime(start, for: task.id) } label: { Text(DayText.time(start)).monospacedDigit() }
                        .help("There is room for it at \(DayText.time(start))\(isTomorrow ? " tomorrow" : ""). Click to set it.")
                        .accessibilityLabel("Set for \(isTomorrow ? "tomorrow at " : "")\(DayText.time(start))")
                }
            }
            .controlSize(.small)
            .fixedSize()
        } else {
            Text("No gap long enough").font(.caption).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
        }
    }
}

private struct PriorityFlag: View {
    let task: PlannerTask

    var body: some View {
        if task.priority != .none {
            Image(systemName: "flag.fill")
                .font(.caption2)
                .foregroundStyle(task.priority.color)
                .help("\(task.priority.label) priority")
        }
    }
}
