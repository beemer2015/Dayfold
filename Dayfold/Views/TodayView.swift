import SwiftUI

struct TodayView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.isPhoneLayout) private var isPhone
    #if os(macOS)
    /// The day in the order it happens, instead of events and tasks each in a list of their own.
    @AppStorage("todayShowsTimeline") private var showsTimeline = false
    @State private var isNarrow = false
    #endif

    var body: some View {
        // Refresh once a minute so "Now" and "in 20 min" stay true.
        TimelineView(.everyMinute) { timeline in
            content(now: DebugClock.now ?? timeline.date)
        }
    }

    private func content(now: Date) -> some View {
        let events = store.events(on: now)
        let tasks = store.tasks(on: now)
        let overdue = store.overdueTasks
        let nextEvent = events.first { !$0.isAllDay && $0.start > now }

        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ScreenHeader(title: "Today", subtitle: now.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                    #if os(macOS)
                    Picker("View", selection: $showsTimeline) {
                        Text("List").tag(false)
                        Text("Timeline").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("See today as a list, or in the order it happens")
                    #endif
                    Button {
                        app.showDayPlan = true
                    } label: {
                        #if os(macOS)
                        // With a task open beside it in a small window, the page has no room for the words.
                        if isNarrow { Image(systemName: "wand.and.stars") } else { Label("Plan My Day", systemImage: "wand.and.stars") }
                        #else
                        Label("Plan My Day", systemImage: "wand.and.stars")
                        #endif
                    }
                    .accessibilityLabel("Plan My Day")
                    .help("Find room on the calendar for today's tasks. You see the plan before anything changes.")
                    #if os(iOS)
                    if isPhone { PhoneMoreMenu() }
                    #endif
                }
                DaySummary(now: now, events: events, tasks: tasks, overdue: overdue, nextEvent: nextEvent)
                #if os(macOS)
                DayLoadCard(now: now).padding(.top, -10)
                #endif
                if !isPhone {
                    QuickEntryField(
                        placeholder: "Add a task or event — try “Lunch with Maya 12:30 for 1h”",
                        defaultDay: now
                    )
                }

                #if os(macOS)
                if showsTimeline {
                    TodayTimeline(now: now, events: events, tasks: tasks, overdue: overdue)
                } else {
                    lists(now: now, events: events, tasks: tasks, overdue: overdue, nextEvent: nextEvent)
                }
                #else
                lists(now: now, events: events, tasks: tasks, overdue: overdue, nextEvent: nextEvent)
                #endif

                if !store.habits.isEmpty {
                    PlannerSection(title: "Habits", usesCard: false) {
                        FlowLayout(spacing: 8) {
                            ForEach(store.habits) { HabitChip(habit: $0) }
                        }
                        .padding(.top, 2)
                    }
                }
            }
            #if os(macOS)
            .onGeometryChange(for: Bool.self) { $0.size.width < 500 } action: { isNarrow = $0 }
            #endif
            .screenPadding()
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
            // Rows slide into place when something is added, ticked off or rescheduled.
            .animation(.smooth(duration: 0.3), value: tasks)
            .animation(.smooth(duration: 0.3), value: overdue)
            .animation(.smooth(duration: 0.3), value: events)
        }
        .swipeableRows()
        .followsSelectedTask()
    }

    /// What is overdue, then the day's events and tasks, each in a list of their own.
    @ViewBuilder
    private func lists(
        now: Date, events: [PlannerEvent], tasks: [PlannerTask], overdue: [PlannerTask], nextEvent: PlannerEvent?
    ) -> some View {
        if !overdue.isEmpty {
            PlannerSection(title: "Overdue", count: overdue.count, tint: .red) {
                ForEach(overdue) { TaskRow(task: $0) }
            }
        }

        PlannerSection(title: "Schedule", count: events.isEmpty ? nil : events.count) {
            if events.isEmpty {
                EmptyHint(text: "Nothing on the calendar today.", symbol: "calendar")
            } else {
                ForEach(events) { event in
                    TimelineEventRow(event: event, now: now, isNext: event.id == nextEvent?.id)
                }
            }
        }

        PlannerSection(title: "Tasks", count: tasks.isEmpty ? nil : tasks.filter { !$0.isDone }.count) {
            if tasks.isEmpty {
                if store.showsLoading {
                    EmptyHint(text: "Loading…")
                } else {
                    EmptyHint(text: "No tasks due today.", symbol: "checkmark.circle")
                }
            } else {
                ForEach(tasks) { TaskRow(task: $0, showDue: $0.hasTime) }
            }
        }
    }
}

/// The card at the top of Today: a ring for how much of the day is done, and one line each for
/// events, tasks and habits. Each line jumps to its screen.
private struct DaySummary: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let now: Date
    let events: [PlannerEvent]
    let tasks: [PlannerTask]
    let overdue: [PlannerTask]
    let nextEvent: PlannerEvent?
    @Environment(\.isPhoneLayout) private var isPhone
    @Environment(\.dynamicTypeSize) private var textSize
    /// Counts up each time the day's ring fills, to set off the celebration.
    @State private var celebrations = 0

    var body: some View {
        let openTasks = tasks.filter { !$0.isDone }
        let doneTasks = tasks.count - openTasks.count
        let habitsDone = store.habits.filter { $0.isDone(on: now) }.count
        let total = tasks.count + overdue.count + store.habits.count
        let done = doneTasks + habitsDone
        let isLoading = store.showsLoading
        let allDone = total > 0 && done == total && !isLoading

        // Very large text needs the whole width, so the ring goes above it.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: isPhone ? 12 : 22))
        layout {
            ZStack {
                ProgressRing(fraction: total == 0 ? 0 : Double(done) / Double(total), size: isPhone ? 76 : 84, lineWidth: isPhone ? 8 : 9)
                    .animation(.snappy(duration: 0.4), value: done)
                if allDone {
                    VStack(spacing: 1) {
                        Image(systemName: "checkmark")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .foregroundStyle(.tint)
                            .symbolEffect(.bounce, value: celebrations)
                        Text("All done").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else {
                    VStack(spacing: -2) {
                        Text("\(done)")
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .contentTransition(.numericText())
                            .animation(.snappy, value: done)
                        Text("of \(total)").font(.caption).foregroundStyle(.secondary)
                    }
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .animation(.spring(duration: 0.4, bounce: 0.4), value: allDone)
            .overlay { CelebrationBurst(trigger: celebrations).frame(width: 190, height: 190) }
            // The ring filling up is worth celebrating; opening Dayfold on a day already done is not.
            .onChange(of: [allDone, isLoading]) { old, new in
                if new[0], !old[0], !old[1] { celebrations += 1 }
            }
            .help(allDone ? "Everything for today is done" : "\(done) of \(total) tasks and habits done today")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(allDone ? "Everything for today is done" : "\(done) of \(total) tasks and habits done today")

            VStack(alignment: .leading, spacing: 4) {
                SummaryLine(symbol: "calendar", color: .blue, title: eventsTitle, detail: eventsDetail) {
                    app.calendarDate = now
                    app.calendarMode = .day
                    app.selection = .calendar
                }
                SummaryLine(symbol: "checkmark.circle", color: .appAccent, title: tasksTitle(open: openTasks.count), detail: tasksDetail(open: openTasks)) {
                    app.selection = .tasks
                }
                if !store.habits.isEmpty {
                    SummaryLine(symbol: "flame", color: .orange, title: "\(habitsDone) of \(store.habits.count) habits", detail: habitsDetail) {
                        app.selection = .habits
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(isPhone ? 14 : 18)
        .cardBackground(cornerRadius: 16)
    }

    private var eventsTitle: String {
        events.isEmpty ? "No events" : events.count == 1 ? "1 event" : "\(events.count) events"
    }

    private var eventsDetail: String {
        if let current = events.first(where: { !$0.isAllDay && $0.start <= now && now < $0.end }) {
            return "Now: \(current.title), until \(DayText.time(current.end))"
        }
        if let nextEvent { return "Next: \(nextEvent.title) at \(DayText.time(nextEvent.start))" }
        return events.isEmpty ? "A clear calendar" : "Nothing more today"
    }

    /// No tasks are known yet, which is not the same as none being left.
    private var isWaiting: Bool { store.showsLoading && tasks.isEmpty && overdue.isEmpty }

    private func tasksTitle(open: Int) -> String {
        if isWaiting { return "Tasks" }
        return open == 0 ? "No tasks left" : open == 1 ? "1 task left" : "\(open) tasks left"
    }

    private func tasksDetail(open: [PlannerTask]) -> String {
        if isWaiting { return "Loading…" }
        var parts: [String] = []
        let important = (open + overdue).filter { $0.priority == .high }
        if let first = important.first {
            parts.append(important.count == 1 ? "Important: \(first.title)" : "\(important.count) important")
        }
        if !overdue.isEmpty { parts.append("\(overdue.count) overdue") }
        if parts.isEmpty { return open.isEmpty ? "All caught up" : "Nothing urgent" }
        return parts.joined(separator: " · ")
    }

    private var habitsDetail: String {
        let best = store.habits.map { ($0, $0.streak(asOf: now)) }.max { $0.1 < $1.1 }
        guard let best, best.1 > 1 else { return "Start a streak today" }
        return "\(best.0.name) · \(best.1) days in a row"
    }
}

private struct SummaryLine: View {
    var symbol: String
    var color: Color
    var title: String
    var detail: String
    var action: () -> Void
    @Environment(\.isPhoneLayout) private var isPhone
    @Environment(\.dynamicTypeSize) private var textSize
    #if os(macOS)
    private let symbolWidth: CGFloat = 22
    #else
    @ScaledMetric private var symbolWidth: CGFloat = 22
    #endif

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(color)
                    .frame(width: symbolWidth)
                if isPhone || textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.callout.weight(.semibold))
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(textSize.isAccessibilitySize ? 3 : textSize > .large ? 2 : 1)
                    }
                } else {
                    Text(title)
                        .fontWeight(.semibold)
                        #if os(iOS)
                        // An iPad's page can be much narrower than a Mac's window.
                        .lineLimit(1)
                        .layoutPriority(1)
                        #endif
                    Text(detail).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .rowHighlight()
        }
        .buttonStyle(.plain)
    }
}

/// A short burst of coloured dots around the ring when the last thing for the day is ticked off.
/// Skipped when Reduce Motion is on.
private struct CelebrationBurst: View {
    var trigger: Int
    @State private var startedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let duration = 1.1
    private static let colors: [Color] = Palette.hexes.prefix(8).map { Color(hex: $0) }

    var body: some View {
        TimelineView(.animation(paused: startedAt == nil)) { timeline in
            Canvas { context, size in
                guard let startedAt else { return }
                let progress = timeline.date.timeIntervalSince(startedAt) / Self.duration
                guard progress >= 0, progress < 1 else { return }
                // Fast at first, then drifting to a stop.
                let eased = 1 - pow(1 - progress, 3)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let count = 18
                for index in 0..<count {
                    // Alternate dots travel a little further, so the burst reads as two rings.
                    let reach: CGFloat = index.isMultiple(of: 2) ? 44 : 30
                    let angle = Double(index) / Double(count) * 2 * .pi + (index.isMultiple(of: 2) ? 0 : 0.12)
                    let distance = 46 + reach * eased
                    let dot = (index.isMultiple(of: 3) ? 7.0 : 5.0) * (1 - progress * 0.6)
                    let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
                    let rect = CGRect(x: point.x - dot / 2, y: point.y - dot / 2, width: dot, height: dot)
                    context.opacity = min(1, (1 - progress) * 1.6)
                    context.fill(Path(ellipseIn: rect), with: .color(Self.colors[index % Self.colors.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) {
            guard !reduceMotion else { return }
            let now = Date()
            startedAt = now
            Task {
                try? await Task.sleep(for: .seconds(Self.duration + 0.1))
                if startedAt == now { startedAt = nil }
            }
        }
    }
}
