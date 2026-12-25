import SwiftUI

/// "Plan my day": shows where each task would go around the day's events, and changes nothing until
/// Apply is pressed.
struct DayPlanSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("planStartHour") private var startHour = 9
    @AppStorage("planEndHour") private var endHour = 18
    @Environment(\.isPhoneLayout) private var isPhone
    @Environment(\.dynamicTypeSize) private var textSize
    /// Text too large for a line to hold a time, a title and an estimate side by side.
    private var isLargeText: Bool { textSize.isAccessibilitySize || (isPhone && textSize > .large) }
    @State private var planTomorrow: Bool
    /// The tasks being planned. Set when the sheet opens, and again when the day changes.
    @State private var chosen: Set<String> = []
    @State private var hasChosen = false

    init(now: Date = Date()) {
        // Late in the day there is nothing left of today to plan, so the sheet opens on tomorrow.
        let endHour = UserDefaults.standard.object(forKey: "planEndHour") as? Int ?? 18
        let left = DayPlanner.window(on: now, from: 0, to: endHour * 60, now: now)
        _planTomorrow = State(initialValue: (left?.duration ?? 0) < 30 * 60)
    }

    private var day: Date { Date().startOfDay.addingDays(planTomorrow ? 1 : 0) }

    /// One line of the preview: something already on the calendar, or a task being given a time.
    private struct Line: Identifiable {
        var id: String
        var start: Date
        var end: Date
        var title: String
        var color: Color
        var task: PlannerTask?
    }

    var body: some View {
        let candidates = DayPlanner.candidates(store.tasks, for: day)
        let plan = store.proposePlan(for: day, taskIDs: chosen, from: startHour * 60, to: endHour * 60)
        let unplaced = plan.unplaced.compactMap { store.task($0) }
        let leftOut = candidates.filter { !chosen.contains($0.id) }

        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    preview(plan)
                    if !unplaced.isEmpty {
                        section("No room", detail: "Shorten the estimate, widen the hours, or leave these for another day.") {
                            ForEach(unplaced) { task in
                                taskLine(task, symbol: "exclamationmark.circle", tint: .orange) { chosen.remove(task.id) }
                                    .help("Click to leave this task out of the plan")
                            }
                        }
                    }
                    if !leftOut.isEmpty {
                        section("Not in this plan", detail: "Tasks with no date wait here until you add them.") {
                            ForEach(leftOut.prefix(20)) { task in
                                taskLine(task, symbol: "plus.circle", tint: .appAccent) { chosen.insert(task.id) }
                                    .help("Click to add this task to the plan")
                            }
                            if leftOut.count > 20 {
                                Text("and \(leftOut.count - 20) more in Tasks")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.smooth(duration: 0.25), value: plan)
            }
            Divider()
            footer(plan)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .sheetSize(width: 520, height: 600)
        .onAppear { if !hasChosen { chooseDefaults() } }
        .onChange(of: planTomorrow) { chooseDefaults() }
    }

    /// Everything due by the day goes in; tasks with no date are left for the person to add.
    private func chooseDefaults() {
        hasChosen = true
        chosen = Set(DayPlanner.candidates(store.tasks, for: day).filter { $0.due != nil }.map(\.id))
    }

    // MARK: Header and footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Large text goes on lines of its own, here and below.
            let layout = isLargeText
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Plan My Day").font(.title2.weight(.bold))
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .foregroundStyle(.secondary)
                }
                if !isLargeText { Spacer() }
                Picker("Day", selection: $planTomorrow) {
                    Text("Today").tag(false)
                    Text("Tomorrow").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            HStack(spacing: 6) {
                Text(isPhone ? "Between" : "Fit tasks between").lineLimit(1)
                hourPicker($startHour, range: 5...max(5, endHour - 1))
                Text("and")
                hourPicker($endHour, range: min(23, startHour + 1)...23)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            #if os(iOS)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            #endif
        }
    }

    private func hourPicker(_ selection: Binding<Int>, range: ClosedRange<Int>) -> some View {
        Picker("Hour", selection: selection) {
            ForEach(Array(range), id: \.self) { hour in
                Text(Self.hourLabel(hour)).tag(hour)
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private static func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return DayText.time(date)
    }

    @ViewBuilder
    private func footer(_ plan: DayPlanner.Plan) -> some View {
        if isLargeText {
            VStack(alignment: .leading) {
                total(plan)
                HStack { buttons(plan) }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            HStack {
                total(plan)
                buttons(plan)
            }
        }
    }

    private func total(_ plan: DayPlanner.Plan) -> some View {
        let minutes = plan.placements.reduce(0) { $0 + $1.minutes }
        return Text(plan.placements.isEmpty ? "Nothing to schedule" : "\(DayText.duration(minutes: minutes)) of tasks")
            .font(.callout)
            .foregroundStyle(.secondary)
            .contentTransition(.numericText())
    }

    @ViewBuilder
    private func buttons(_ plan: DayPlanner.Plan) -> some View {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }
            .keyboardShortcut(.cancelAction)
            .fixedSize()
        Button(plan.placements.count == 1 ? "Schedule 1 Task" : "Schedule \(plan.placements.count) Tasks") {
            store.apply(plan)
            dismiss()
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .fixedSize()
        .disabled(plan.placements.isEmpty)
    }

    // MARK: Preview

    @ViewBuilder
    private func preview(_ plan: DayPlanner.Plan) -> some View {
        let lines = self.lines(plan)
        if DayPlanner.window(on: day, from: startHour * 60, to: endHour * 60, now: Date()) == nil {
            EmptyHint(text: "Those hours have already passed today. Widen them, or plan tomorrow.", symbol: "clock")
        } else if lines.isEmpty {
            EmptyHint(text: "Nothing to plan. Add a task from the list below.", symbol: "sparkles")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines) { line in
                    Group {
                        if isLargeText { largeRow(line) } else { row(line) }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(
                        line.task == nil ? Color.clear : Color.appAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 8)
                    )
                    .opacity(line.task == nil ? 0.75 : 1)
                }
            }
        }
    }

    private func row(_ line: Line) -> some View {
        HStack(spacing: 10) {
            Text(DayText.time(line.start))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(line.task == nil ? .secondary : .primary)
                .timeColumn(width: 72, touchWidth: 80)
            RoundedRectangle(cornerRadius: 2).fill(line.color).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(line.title.isEmpty ? "Untitled" : line.title).lineLimit(1)
                HStack(spacing: 8) {
                    Text("until \(DayText.time(line.end))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if isPhone, let task = line.task { estimateMenu(task) }
                }
            }
            Spacer(minLength: 6)
            if let task = line.task {
                if !isPhone { estimateMenu(task) }
                leaveOutButton(task)
            } else if !isPhone {
                Text("On your calendar").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    /// The same for large text: the time above the title, so both have the width of the sheet.
    private func largeRow(_ line: Line) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(line.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(DayText.time(line.start)) – \(DayText.time(line.end))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(line.title.isEmpty ? "Untitled" : line.title)
                if let task = line.task { estimateMenu(task) }
            }
            Spacer(minLength: 6)
            if let task = line.task { leaveOutButton(task) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func leaveOutButton(_ task: PlannerTask) -> some View {
        Button {
            chosen.remove(task.id)
        } label: {
            Image(systemName: "minus.circle").foregroundStyle(.secondary).touchTarget(7)
        }
        .buttonStyle(.plain)
        .help("Leave this task out of the plan")
    }

    /// The day in order: what is already on the calendar, with the planned tasks slotted between.
    private func lines(_ plan: DayPlanner.Plan) -> [Line] {
        guard !plan.placements.isEmpty else { return [] }
        let dayStart = day.startOfDay
        let existing = store.events(on: day).filter { !$0.isAllDay }.map { event in
            Line(
                id: "event:\(event.id)", start: max(event.start, dayStart), end: event.end, title: event.title,
                color: store.calendar(event.calendarID)?.color ?? .secondary
            )
        }
        let timed = store.tasks(on: day).filter { $0.hasTime && !$0.isDone && !chosen.contains($0.id) }.compactMap { task in
            task.due.map { due in
                Line(
                    id: "timed:\(task.id)", start: due, end: due.addingMinutes(task.estimate ?? PlannerTask.defaultMinutes),
                    title: task.title, color: store.folder(task.folderID)?.color ?? .secondary
                )
            }
        }
        let planned = plan.placements.compactMap { placement in
            store.task(placement.taskID).map { task in
                Line(id: "task:\(task.id)", start: placement.start, end: placement.end, title: task.title, color: .appAccent, task: task)
            }
        }
        return (existing + timed + planned).sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
    }

    /// The task's estimate as a small menu, so a length can be put right without leaving the sheet.
    private func estimateMenu(_ task: PlannerTask) -> some View {
        Menu {
            ForEach(PlannerTask.estimateChoices, id: \.self) { minutes in
                Button(DayText.duration(minutes: minutes)) {
                    var copy = task
                    copy.estimate = minutes
                    store.saveTask(copy)
                }
            }
        } label: {
            Chip(
                text: DayText.duration(minutes: task.estimate ?? PlannerTask.defaultMinutes),
                systemImage: "hourglass", color: task.estimate == nil ? .secondary : .appAccent
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(task.estimate == nil ? "No estimate yet, so 30 minutes is assumed. Click to set one." : "Change the estimate")
    }

    // MARK: Other tasks

    private func section<Content: View>(_ title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) { content() }
                .padding(.top, 2)
        }
    }

    private func taskLine(_ task: PlannerTask, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        let duration = DayText.duration(minutes: task.estimate ?? PlannerTask.defaultMinutes)
        return Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint)
                if isLargeText {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(task.title)
                        Text([DayText.due(task), duration].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                } else {
                    Text(task.title).lineLimit(1)
                    Spacer(minLength: 6)
                    if let label = DayText.due(task) {
                        Text(label).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(duration)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 70, alignment: .trailing)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .rowHighlight(cornerRadius: 7)
        }
        .buttonStyle(.plain)
    }
}
