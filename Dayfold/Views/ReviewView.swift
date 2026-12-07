import Charts
import SwiftUI

/// A look back over one week: tasks ticked off, time spent in events, habits kept, and what slipped.
struct ReviewView: View {
    @Environment(PlannerStore.self) private var store
    /// 0 is this week, -1 last week, and so on.
    @State private var weekOffset = 0

    private var anchor: Date { Date().startOfDay.addingDays(weekOffset * 7) }

    var body: some View {
        let review = WeekReview.make(
            weekOf: anchor, tasks: store.tasks, events: store.events, habits: store.habits,
            focus: store.focusSessions, hiddenCalendarIDs: store.hiddenCalendarIDs
        )
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(title: "Review", subtitle: subtitle(review)) { stepper }

                tiles(review)

                HStack(alignment: .top, spacing: 14) {
                    ChartCard(title: "Tasks ticked off", isEmpty: review.completed.isEmpty, emptyText: "Nothing ticked off") {
                        CompletedChart(review: review)
                    }
                    ChartCard(title: "Time in events", isEmpty: review.slices.isEmpty, emptyText: "No timed events") {
                        TimeChart(review: review, calendars: store.calendars)
                    }
                }
                if store.mode == .apple, review.start < Date().addingTimeInterval(-30 * 86_400) {
                    Text("Completed reminders older than 30 days aren't loaded from Apple Reminders, so earlier weeks may look empty.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !review.focus.isEmpty { focus(review) }

                if !review.habits.isEmpty { habits(review) }

                if !review.slipped.isEmpty {
                    PlannerSection(title: "Still open from this week", count: review.slipped.count, tint: .red) {
                        ForEach(review.slipped) { TaskRow(task: $0) }
                    }
                }

                PlannerSection(title: "Done", count: review.completed.count) {
                    if review.completed.isEmpty {
                        EmptyHint(text: weekOffset == 0 ? "Nothing ticked off yet this week." : "Nothing was ticked off that week.")
                    }
                    ForEach(review.completed.prefix(15)) { task in
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(store.folder(task.folderID)?.color ?? .appAccent)
                            Text(task.title).lineLimit(1)
                            Spacer(minLength: 8)
                            if let done = task.completedAt {
                                Text(done.formatted(.dateTime.weekday(.abbreviated)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 10)
                    }
                    if review.completed.count > 15 {
                        Text("and \(review.completed.count - 15) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
            .animation(.smooth(duration: 0.3), value: review)
        }
        .followsSelectedTask()
        .onChange(of: weekOffset) { store.ensureEventsLoaded(around: anchor) }
    }

    private var stepper: some View {
        ControlGroup {
            Button { weekOffset -= 1 } label: { Label("Earlier week", systemImage: "chevron.left") }
                .help("The week before")
            Button("This Week") { weekOffset = 0 }
                .disabled(weekOffset == 0)
            Button { weekOffset += 1 } label: { Label("Later week", systemImage: "chevron.right") }
                .disabled(weekOffset >= 0)
                .help("The week after")
        }
        .fixedSize()
    }

    private func subtitle(_ review: WeekReview) -> String {
        let last = review.start.addingDays(6)
        let sameMonth = Calendar.current.isDate(review.start, equalTo: last, toGranularity: .month)
        let range = review.start.formatted(.dateTime.day().month(.abbreviated)) + " – "
            + (sameMonth ? last.formatted(.dateTime.day()) : last.formatted(.dateTime.day().month(.abbreviated)))
        switch weekOffset {
        case 0: return "This week · \(range)"
        case -1: return "Last week · \(range)"
        default: return range
        }
    }

    // MARK: Headline numbers

    private func tiles(_ review: WeekReview) -> some View {
        let done = review.completed.count
        let change = done - review.completedWeekBefore
        let habitChecks = review.habits.reduce(0) { $0 + $1.days.prefix(review.daysElapsed).filter { $0 }.count }
        return HStack(alignment: .top, spacing: 12) {
            StatTile(
                label: "Tasks done", value: "\(done)",
                detail: change == 0 ? "Same as the week before"
                    : change > 0 ? "\(change) more than the week before" : "\(-change) fewer than the week before"
            )
            StatTile(
                label: "Time in events", value: review.scheduledMinutes == 0 ? "0 hr" : DayText.duration(minutes: review.scheduledMinutes),
                detail: review.busiestDay.map { "Busiest: \($0.date.formatted(.dateTime.weekday(.wide)))" } ?? "Nothing scheduled"
            )
            StatTile(
                label: "Focused", value: review.focusMinutes == 0 ? "0 min" : DayText.duration(minutes: review.focusMinutes),
                detail: review.focusSessions == 0 ? "No focus sessions"
                    : review.focusSessions == 1 ? "1 session" : "\(review.focusSessions) sessions"
            )
            StatTile(
                label: "Habits kept", value: review.habitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                detail: review.habits.isEmpty ? "No habits yet" : "\(habitChecks) of \(review.habits.count * review.daysElapsed) check-offs"
            )
            StatTile(
                label: "Slipped", value: "\(review.slipped.count)",
                detail: review.slipped.isEmpty ? "Nothing left behind" : "Due this week, still open",
                warning: !review.slipped.isEmpty
            )
        }
        // Every tile is as tall as the tallest, however its line of detail wraps.
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Focus

    /// Where the focused time went: one bar per task, longest first. One series, so one colour.
    private func focus(_ review: WeekReview) -> some View {
        let longest = max(1, review.focus.first?.minutes ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Focus by task").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(review.focus.prefix(6)) { line in
                    GridRow {
                        Text(line.title)
                            .lineLimit(1)
                            .frame(maxWidth: 240, alignment: .leading)
                        GeometryReader { geometry in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.appAccent)
                                .frame(width: max(4, geometry.size.width * CGFloat(line.minutes) / CGFloat(longest)), height: 10)
                                .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 18)
                        Text(DayText.duration(minutes: line.minutes))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(line.title): \(DayText.duration(minutes: line.minutes)) in \(line.sessions) sessions")
                }
            }
            if review.focus.count > 6 {
                Text("and \(review.focus.count - 6) more tasks").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    // MARK: Habits

    private func habits(_ review: WeekReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Habits").font(.headline)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Spacer()
                    ForEach(review.days) { day in
                        Text(day.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption.weight(day.date.isToday ? .bold : .regular))
                            .foregroundStyle(day.date.isToday ? Color.primary : Color.secondary)
                            .frame(width: 30)
                    }
                    Color.clear.frame(width: 44, height: 1)
                }
                .padding(.bottom, 4)
                ForEach(review.habits) { week in
                    let habit = store.habits.first { $0.id == week.id }
                    let color = habit?.color ?? .appAccent
                    HStack(spacing: 0) {
                        Image(systemName: habit?.symbol ?? "checkmark.seal")
                            .foregroundStyle(color)
                            .frame(width: 28, alignment: .leading)
                        Text(week.name).lineLimit(1)
                        Spacer(minLength: 12)
                        ForEach(Array(review.days.enumerated()), id: \.offset) { index, day in
                            ZStack {
                                if week.days[index] {
                                    Circle().fill(color)
                                } else if day.isFuture {
                                    Circle().strokeBorder(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                } else {
                                    Circle().fill(color.opacity(0.13))
                                }
                            }
                            .frame(width: 16, height: 16)
                            .frame(width: 30, height: 28)
                        }
                        Text("\(week.count)/\(max(1, review.daysElapsed))")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(week.name): \(week.count) of \(review.daysElapsed) days")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

/// One headline number with a label above and a line of context below.
private struct StatTile: View {
    var label: String
    var value: String
    var detail: String
    var warning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: .infinity, alignment: .topLeading)
        .cardBackground()
        .accessibilityElement(children: .combine)
    }
}

private struct ChartCard<Content: View>: View {
    var title: String
    var isEmpty: Bool
    var emptyText: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content
                .frame(height: 190)
                .overlay {
                    if isEmpty {
                        Text(emptyText).font(.callout).foregroundStyle(.secondary)
                    }
                }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

/// Tasks ticked off on each day of the week: one series, so one colour and no legend.
private struct CompletedChart: View {
    let review: WeekReview

    var body: some View {
        Chart(review.days) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Tasks done", day.completed), width: .ratio(0.45))
                .foregroundStyle(Color.appAccent)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .annotation(position: .top, spacing: 3) {
                    if day.completed > 0 {
                        Text("\(day.completed)").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)))
                .accessibilityValue("\(day.completed) done")
        }
        .weekAxes(review)
        .chartYScale(domain: 0...max(4, (review.days.map(\.completed).max() ?? 0) + 1))
    }
}

/// Hours of timed events on each day, stacked by calendar in each calendar's own colour.
private struct TimeChart: View {
    let review: WeekReview
    let calendars: [PlannerCalendar]

    /// Calendars with time this week, in the app's usual order, each with a label that is unique.
    private var series: [(id: String, label: String, color: Color)] {
        let used = Set(review.slices.map(\.calendarID))
        var seen: [String: Int] = [:]
        var result: [(id: String, label: String, color: Color)] = []
        for calendar in calendars where used.contains(calendar.id) {
            seen[calendar.name, default: 0] += 1
            let label = seen[calendar.name] == 1 ? calendar.name : "\(calendar.name) (\(seen[calendar.name]!))"
            result.append((calendar.id, label, calendar.color))
        }
        for id in used.subtracting(result.map(\.id)).sorted() { result.append((id, "Other", .gray)) }
        return result
    }

    var body: some View {
        let series = self.series
        let labels = Dictionary(uniqueKeysWithValues: series.map { ($0.id, $0.label) })
        let peak = review.days.map { Double($0.scheduledMinutes) / 60 }.max() ?? 0
        Chart(review.slices) { slice in
            BarMark(
                x: .value("Day", slice.date, unit: .day), y: .value("Hours", Double(slice.minutes) / 60), width: .ratio(0.45)
            )
            .foregroundStyle(by: .value("Calendar", labels[slice.calendarID] ?? "Other"))
            // A sliver of the card shows between stacked segments, so neighbours never merge.
            .clipShape(RoundedRectangle(cornerRadius: 3).inset(by: 0.75))
            .accessibilityLabel("\(labels[slice.calendarID] ?? "Other"), \(slice.date.formatted(.dateTime.weekday(.wide)))")
            .accessibilityValue(DayText.duration(minutes: slice.minutes))
        }
        .chartForegroundStyleScale(domain: series.map(\.label), range: series.map(\.color))
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
        .weekAxes(review, yUnit: "h")
        .chartYScale(domain: 0...max(2, peak.rounded(.up)))
    }
}

private extension View {
    /// The shared look of the two week charts: a day per column, quiet grid lines, few y labels.
    func weekAxes(_ review: WeekReview, yUnit: String = "") -> some View {
        chartXScale(domain: review.start...review.end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text("\(number.formatted(.number.precision(.fractionLength(0...1))))\(yUnit)")
                        }
                    }
                }
            }
    }
}
