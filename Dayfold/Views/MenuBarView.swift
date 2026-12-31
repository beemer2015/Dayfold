import SwiftUI

/// The panel under the menu bar icon: how today is going, a month to browse, the chosen day's
/// agenda, a quick-add field and shortcuts into the main window.
struct MenuBarView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var selectedDay = Date().startOfDay
    @State private var month = Date()
    /// How tall the day's agenda wants to be; the panel gives it that, up to a limit.
    @State private var agendaHeight: CGFloat = 120
    /// The most the agenda may take. Less on a small or zoomed display, so the panel never runs off
    /// the bottom of the screen with the month open.
    private var agendaLimit: CGFloat {
        (NSScreen.main?.visibleFrame.height ?? 900) < 860 ? 150 : 236
    }

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let now = DebugClock.now ?? timeline.date
            VStack(alignment: .leading, spacing: 0) {
                header(now: now)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                FocusCard()
                Divider()
                MiniMonth(month: $month, selectedDay: $selectedDay)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                Divider()
                agenda(now: now)
                PanelHabits(day: selectedDay)
                Divider()
                QuickEntryField(placeholder: "Add to \(DayText.inSentence(dayName))…", defaultDay: selectedDay, startsFocused: true, showsReminder: true)
                    .padding(12)
                MenuBarRecorder()
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                Divider()
                footer
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
        }
        .frame(width: 344)
        .onAppear {
            // Each time the panel opens it starts on today.
            selectedDay = Date().startOfDay
            month = Date()
        }
    }

    private var dayName: String {
        let relative = DayText.relative(selectedDay)
        return ["Today", "Tomorrow", "Yesterday"].contains(relative)
            ? relative
            : selectedDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    // MARK: Header

    private func header(now: Date) -> some View {
        let tasks = store.tasks(on: now)
        let overdue = store.overdueTasks
        let done = tasks.filter(\.isDone).count
        let total = tasks.count + overdue.count
        let left = total - done

        return HStack(spacing: 12) {
            ZStack {
                ProgressRing(fraction: total == 0 ? 0 : Double(done) / Double(total), size: 38, lineWidth: 4.5)
                    .animation(.snappy(duration: 0.4), value: done)
                Text("\(left)")
                    .font(.system(.callout, design: .rounded, weight: .bold))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: left)
            }
            .help("\(left) of \(total) tasks left today")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(left) of \(total) tasks left today")

            VStack(alignment: .leading, spacing: 1) {
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.headline)
                Text(summary(now: now, left: left, total: total))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                openMain {}
            } label: {
                Image(systemName: "macwindow").touchTarget()
            }
            .buttonStyle(.borderless)
            .help("Open Dayfold")
        }
    }

    private func summary(now: Date, left: Int, total: Int) -> String {
        let events = store.events(on: now).filter { !$0.isAllDay }
        var parts: [String] = []
        if total > 0 { parts.append(left == 0 ? "All tasks done" : left == 1 ? "1 task left" : "\(left) tasks left") }
        if let current = events.first(where: { $0.start <= now && now < $0.end }) {
            parts.append("now: \(current.title)")
        } else if let next = events.first(where: { $0.start > now }) {
            parts.append("next: \(next.title) at \(DayText.time(next.start))")
        }
        return parts.isEmpty ? "Nothing planned today" : parts.joined(separator: " · ")
    }

    // MARK: Agenda

    private func agenda(now: Date) -> some View {
        let isToday = selectedDay.isSameDay(as: now)
        let events = store.events(on: selectedDay)
        let overdue = isToday ? store.overdueTasks : []
        let tasks = store.tasks(on: selectedDay)
        let nextID = isToday ? events.first { !$0.isAllDay && $0.start > now }?.id : nil
        // A line marks where the day has got to, when something is behind it and something still ahead.
        let isBetweenEvents = isToday && nextID != nil
            && events.contains { !$0.isAllDay && $0.end <= now }
            && !events.contains { !$0.isAllDay && $0.start <= now && now < $0.end }

        return ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(dayName.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    let count = events.count + tasks.filter { !$0.isDone }.count + overdue.count
                    if count > 0 {
                        Text(count == 1 ? "1 item" : "\(count) items").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

                if events.isEmpty, tasks.isEmpty, overdue.isEmpty {
                    EmptyHint(text: "Nothing planned.", symbol: "sparkles")
                }
                ForEach(events) { event in
                    if isBetweenEvents, event.id == nextID { NowMarker(now: now) }
                    PanelEventRow(event: event, now: now, isToday: isToday, isNext: event.id == nextID) {
                        openMain { app.editingEvent = event }
                    }
                }
                if !events.isEmpty, !(tasks.isEmpty && overdue.isEmpty) {
                    Divider().padding(.vertical, 5).padding(.horizontal, 8)
                }
                ForEach(overdue) { task in
                    PanelTaskRow(task: task, isOverdue: true) { reveal(task) }
                }
                ForEach(tasks) { task in
                    PanelTaskRow(task: task, isOverdue: false) { reveal(task) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { agendaHeight = $0 }
        }
        // As tall as the day needs and no taller, so a quiet day does not leave a gap; a full one scrolls.
        .frame(height: min(agendaLimit, max(72, agendaHeight)))
        .animation(.smooth(duration: 0.2), value: agendaHeight)
    }

    private func reveal(_ task: PlannerTask) {
        openMain {
            app.selection = .tasks
            app.selectedTaskID = task.id
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 2) {
            footerButton("Event", symbol: "calendar.badge.plus") {
                let start = selectedDay.isToday
                    ? nil
                    : Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: selectedDay)
                openMain { app.editingEvent = store.draftEvent(start: start) }
            }
            footerButton("Task", symbol: "plus.circle") {
                openMain { app.openQuickAdd(kind: .task) }
            }
            footerButton("Note", symbol: "square.and.pencil") {
                openMain {
                    app.selectedNoteID = store.addNote().id
                    app.selection = .notes
                }
            }
            Spacer()
            Button {
                DockPresence.shared.show()
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape").touchTarget(7)
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .padding(.trailing, 6)
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power").touchTarget(7)
            }
            .buttonStyle(.borderless)
            .help("Quit Dayfold")
            .padding(.trailing, 4)
        }
    }

    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.callout)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .rowHighlight(cornerRadius: 6)
        }
        .buttonStyle(.plain)
        .help("New \(title.lowercased())")
    }

    /// Brings the planner window forward, then runs `change` in it.
    private func openMain(_ change: () -> Void) {
        DockPresence.shared.show()
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        change()
    }
}

// MARK: - Mini month

/// A compact month grid. Days with something planned carry a dot; click a day to see its agenda.
private struct MiniMonth: View {
    @Environment(PlannerStore.self) private var store
    @Binding var month: Date
    @Binding var selectedDay: Date
    /// The panel shows one week until the month is asked for; the choice is remembered. It is plain
    /// view state, saved by hand: a value read straight from the defaults stops animating after its
    /// first change, so the month would open and close with a jump.
    @State private var showsMonth = UserDefaults.standard.bool(forKey: MiniMonth.showsMonthKey)
    private static let showsMonthKey = "menuBarShowsMonth"

    var body: some View {
        let calendar = Calendar.current
        let monthStart = calendar.dateInterval(of: .month, for: month)?.start ?? month.startOfDay
        let gridStart = showsMonth ? monthStart.startOfWeek : selectedDay.startOfWeek
        let rows = showsMonth ? 6 : 1
        let days = (0..<(rows * 7)).map { gridStart.addingDays($0) }
        let title = showsMonth ? month : selectedDay

        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Button {
                    toggleMonth()
                } label: {
                    HStack(spacing: 4) {
                        Text(title.formatted(.dateTime.month(.wide).year()))
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsMonth ? 180 : 0))
                    }
                    .padding(.leading, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsMonth ? "Show one week" : "Show the whole month")
                Spacer()
                Button { step(-1) } label: { Image(systemName: "chevron.left").touchTarget(7) }
                    .help(showsMonth ? "Previous month" : "Previous week")
                Button("Today") {
                    month = Date()
                    selectedDay = Date().startOfDay
                }
                .font(.caption)
                Button { step(1) } label: { Image(systemName: "chevron.right").touchTarget(7) }
                    .help(showsMonth ? "Next month" : "Next week")
            }
            .buttonStyle(.borderless)
            .padding(.bottom, 2)

            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { index in
                    Text(days[index].formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 3) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            let day = days[row * 7 + column]
                            // In the week strip every day is in view, so none is dimmed.
                            dayCell(day, inMonth: !showsMonth || calendar.isDate(day, equalTo: monthStart, toGranularity: .month))
                        }
                    }
                }
            }
            .periodNudge(gridStart, mode: showsMonth)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .debugToggleMenuBarMonth)) { _ in toggleMonth() }
        #endif
    }

    private func toggleMonth() {
        withAnimation(.smooth(duration: 0.25)) {
            showsMonth.toggle()
            month = selectedDay
        }
        UserDefaults.standard.set(showsMonth, forKey: Self.showsMonthKey)
    }

    private func dayCell(_ day: Date, inMonth: Bool) -> some View {
        let isSelected = day.isSameDay(as: selectedDay)
        let isBusy = !store.events(on: day).isEmpty || store.tasks(on: day).contains { !$0.isDone }
        return Button {
            selectedDay = day
            if !inMonth { month = day }
        } label: {
            VStack(spacing: 1) {
                Text(day.formatted(.dateTime.day()))
                    .font(.callout.weight(day.isToday ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(textColor(day, inMonth: inMonth, isSelected: isSelected))
                Circle()
                    .fill(isBusy ? (isSelected ? Color.white : Color.appAccent) : Color.clear)
                    .frame(width: 4, height: 4)
                    .opacity(inMonth ? 1 : 0.4)
            }
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(
                isSelected ? Color.appAccent : (day.isToday ? Color.appAccent.opacity(0.16) : Color.clear),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (isBusy ? ", has plans" : ""))
    }

    private func textColor(_ day: Date, inMonth: Bool, isSelected: Bool) -> Color {
        if isSelected { return .white }
        if !inMonth { return Color.secondary.opacity(0.5) }
        if day.isToday { return .appAccent }
        return Calendar.current.isDateInWeekend(day) ? .secondary : .primary
    }

    private func step(_ direction: Int) {
        if showsMonth {
            month = Calendar.current.date(byAdding: .month, value: direction, to: month) ?? month
        } else {
            selectedDay = selectedDay.addingDays(7 * direction)
            month = selectedDay
        }
    }
}

// MARK: - Rows

/// The line across today's agenda at the present moment.
private struct NowMarker: View {
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            Text(DayText.time(now))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.appAccent)
                .frame(width: 58, alignment: .trailing)
            Circle().fill(Color.appAccent).frame(width: 5, height: 5)
            Rectangle().fill(Color.appAccent).frame(height: 1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now, \(DayText.time(now))")
    }
}

/// The day's habits as a row of small buttons, to tick off without opening the window.
private struct PanelHabits: View {
    @Environment(PlannerStore.self) private var store
    let day: Date

    var body: some View {
        // Habits are for today and the days already lived; a day still to come has nothing to tick.
        if !store.habits.isEmpty, day <= Date().startOfDay {
            let done = store.habits.filter { $0.isDone(on: day) }.count
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                HStack {
                    Text("HABITS")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(done) of \(store.habits.count)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                FlowLayout(spacing: 6) {
                    ForEach(store.habits) { habit in
                        let isDone = habit.isDone(on: day)
                        Button {
                            withAnimation(.snappy(duration: 0.25)) { store.toggleHabit(habit.id, on: day) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isDone ? "checkmark.circle.fill" : habit.symbol)
                                    .contentTransition(.symbolEffect(.replace))
                                Text(habit.name).lineLimit(1)
                            }
                            .font(.caption)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(isDone ? Color.white : habit.color)
                            .background(isDone ? habit.color : habit.color.opacity(0.13), in: Capsule())
                            .touchTarget(3)
                        }
                        .buttonStyle(.plain)
                        .help(isDone ? "Done — click to undo" : "Mark as done")
                        .accessibilityLabel("\(habit.name), \(isDone ? "done" : "not done")")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
    }
}

private struct PanelEventRow: View {
    @Environment(PlannerStore.self) private var store
    let event: PlannerEvent
    let now: Date
    let isToday: Bool
    let isNext: Bool
    let action: () -> Void

    var body: some View {
        let isNow = isToday && !event.isAllDay && event.start <= now && now < event.end
        let isPast = isToday && !event.isAllDay && event.end <= now
        Button(action: action) {
            HStack(spacing: 8) {
                Text(event.isAllDay ? "All day" : DayText.time(event.start))
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(store.calendar(event.calendarID)?.color ?? .appAccent)
                    .frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(event.title.isEmpty ? "Untitled" : event.title)
                        .fontWeight(isNow ? .semibold : .regular)
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if isNow {
                    Text("Now")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.appAccent, in: Capsule())
                } else if isNext, let label = startsIn {
                    Text(label).font(.caption2.weight(.medium)).foregroundStyle(.tint)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .opacity(isPast ? 0.5 : 1)
            .rowHighlight(cornerRadius: 7)
        }
        .buttonStyle(.plain)
    }

    private var detail: String {
        var parts: [String] = []
        if !event.isAllDay { parts.append("until \(DayText.time(event.end))") }
        if !event.location.isEmpty { parts.append(event.location) }
        return parts.isEmpty ? (store.calendar(event.calendarID)?.name ?? "") : parts.joined(separator: " · ")
    }

    private var startsIn: String? {
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0, minutes <= 240 else { return nil }
        return "in \(DayText.duration(minutes: minutes))"
    }
}

private struct PanelTaskRow: View {
    @Environment(PlannerStore.self) private var store
    let task: PlannerTask
    let isOverdue: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            CheckCircle(
                isDone: task.isDone, progress: task.subtaskProgress,
                color: store.folder(task.folderID)?.color ?? .appAccent, size: 16
            ) {
                withAnimation(.snappy(duration: 0.3)) { store.toggleTask(task.id) }
            }
            Button(action: action) {
                HStack(spacing: 6) {
                    StrikeText(text: task.title, isStruck: task.isDone)
                        .lineLimit(1)
                    if task.priority == .high, !task.isDone {
                        Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.red)
                    }
                    Spacer(minLength: 4)
                    if isOverdue, let due = task.due {
                        Text(DayText.relative(due)).font(.caption).foregroundStyle(.red)
                    } else if task.hasTime, let due = task.due {
                        Text(DayText.time(due)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .rowHighlight(cornerRadius: 7)
        .contextMenu { FocusMenu(task: task) }
    }
}
