import Charts
import SwiftUI

/// A look back over one week: tasks ticked off, time spent in events, habits kept, and what slipped.
struct ReviewView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.isPhoneLayout) private var isPhone
    @Environment(\.dynamicTypeSize) private var textSize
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

                // Side by side where there is room, one above the other on a phone.
                let charts = isPhone || textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                charts {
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
            .screenPadding()
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
            .animation(.smooth(duration: 0.3), value: review)
        }
        .swipeableRows()
        .followsSelectedTask()
        .onChange(of: weekOffset) { store.ensureEventsLoaded(around: anchor) }
    }

    @ViewBuilder
    private var stepper: some View {
        if isPhone {
            // Loose buttons, which the navigation bar joins into one control.
            Button("Earlier week", systemImage: "chevron.left") { weekOffset -= 1 }
            if weekOffset != 0 { Button("This Week") { weekOffset = 0 } }
            Button("Later week", systemImage: "chevron.right") { weekOffset += 1 }
                .disabled(weekOffset >= 0)
        } else {
            weekStepper
        }
    }

    private var weekStepper: some View {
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
        #if os(macOS)
        let layout = HStackLayout(alignment: .top, spacing: 12)
        #else
        let layout = TileRows(spacing: 12, isLargeText: textSize.isAccessibilitySize)
        #endif
        return layout {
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
            if textSize.isAccessibilitySize {
                // Very large text: the name and the time each get a line, with the bar under them.
                ForEach(review.focus.prefix(6)) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).lineLimit(3)
                        Text(DayText.duration(minutes: line.minutes)).font(.callout).foregroundStyle(.secondary)
                        focusBar(line.minutes, longest: longest)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(focusLabel(line))
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    ForEach(review.focus.prefix(6)) { line in
                        GridRow {
                            Text(line.title)
                                .lineLimit(1)
                                .frame(maxWidth: isPhone ? 130 : 240, alignment: .leading)
                            focusBar(line.minutes, longest: longest)
                            Text(DayText.duration(minutes: line.minutes))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(focusLabel(line))
                    }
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

    private func focusBar(_ minutes: Int, longest: Int) -> some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.appAccent)
                .frame(width: max(4, geometry.size.width * CGFloat(minutes) / CGFloat(longest)), height: 10)
                .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 18)
    }

    private func focusLabel(_ line: WeekReview.FocusLine) -> String {
        "\(line.title): \(DayText.duration(minutes: line.minutes)) in \(line.sessions) sessions"
    }

    // MARK: Habits

    private func habits(_ review: WeekReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Habits").font(.headline)
            if textSize.isAccessibilitySize {
                ForEach(review.habits) { habitBlock($0, in: review) }
            } else {
                habitTable(review)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func habitTable(_ review: WeekReview) -> some View {
        let dayWidth: CGFloat = isPhone ? 24 : 30
        let totalWidth: CGFloat = isPhone ? 34 : 44
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer()
                ForEach(review.days) { day in
                    dayLetter(day.date).frame(width: dayWidth)
                }
                Color.clear.frame(width: totalWidth, height: 1)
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
                        habitDot(isDone: week.days[index], isFuture: day.isFuture, color: color)
                            .frame(width: 16, height: 16)
                            .frame(width: dayWidth, height: 28)
                    }
                    Text("\(week.count)/\(max(1, review.daysElapsed))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: totalWidth, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(week.name): \(week.count) of \(review.daysElapsed) days")
            }
        }
    }

    /// A habit's week for very large text: its name and count on their own lines, the days across the card.
    private func habitBlock(_ week: WeekReview.HabitWeek, in review: WeekReview) -> some View {
        let habit = store.habits.first { $0.id == week.id }
        let color = habit?.color ?? .appAccent
        return VStack(alignment: .leading, spacing: 4) {
            Image(systemName: habit?.symbol ?? "checkmark.seal").foregroundStyle(color)
            Text(week.name).lineLimit(3)
            Text("\(week.count) of \(max(1, review.daysElapsed)) days").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                ForEach(Array(review.days.enumerated()), id: \.offset) { index, day in
                    VStack(spacing: 4) {
                        dayLetter(day.date).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        habitDot(isDone: week.days[index], isFuture: day.isFuture, color: color).frame(width: 28, height: 28)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(week.name): \(week.count) of \(review.daysElapsed) days")
    }

    private func dayLetter(_ date: Date) -> some View {
        Text(date.formatted(.dateTime.weekday(.narrow)))
            .font(.caption.weight(date.isToday ? .bold : .regular))
            .foregroundStyle(date.isToday ? Color.primary : Color.secondary)
    }

    @ViewBuilder
    private func habitDot(isDone: Bool, isFuture: Bool, color: Color) -> some View {
        if isDone {
            Circle().fill(color)
        } else if isFuture {
            Circle().strokeBorder(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        } else {
            Circle().fill(color.opacity(0.13))
        }
    }
}

#if os(iOS)
/// The headline numbers in as many rows as they need: all side by side on a wide iPad, three or two to a row
/// where it is narrower. The last row's tiles share its whole width, and all tiles of a row are equally tall.
private struct TileRows: Layout {
    var spacing: CGFloat
    /// Very large text gets a row for each tile on a phone, and two to a row on an iPad.
    var isLargeText: Bool

    private func perRow(_ width: CGFloat) -> Int {
        if isLargeText { return width < 420 ? 1 : 2 }
        return width < 420 ? 2 : width < 700 ? 3 : 5
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(items: Range<Int>, itemWidth: CGFloat, height: CGFloat)] {
        let perRow = perRow(width)
        return stride(from: 0, to: subviews.count, by: perRow).map { start in
            let items = start..<min(start + perRow, subviews.count)
            let itemWidth = (width - spacing * CGFloat(items.count - 1)) / CGFloat(items.count)
            let height = items.map { subviews[$0].sizeThatFits(ProposedViewSize(width: itemWidth, height: nil)).height }.max() ?? 0
            return (items, itemWidth, height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        let rows = rows(subviews, width: width)
        return CGSize(width: width, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            for (column, index) in row.items.enumerated() {
                let x = bounds.minX + CGFloat(column) * (row.itemWidth + spacing)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: row.itemWidth, height: row.height))
            }
            y += row.height + spacing
        }
    }
}
#endif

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
                #if os(iOS)
                // Seven days have to fit side by side under the bars.
                .dynamicTypeSize(...DynamicTypeSize.large)
                #endif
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
