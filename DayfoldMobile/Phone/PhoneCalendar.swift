import SwiftUI

/// The calendar on a phone: one day or three by the hour, or a month with the chosen day's plans
/// under it. Swiping sideways moves through time in all of them.
struct PhoneCalendar: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app

    /// A week doesn't fit across a phone. Where Week was chosen (on a wide iPad window), show the day.
    private var mode: CalendarMode { app.calendarMode == .week ? .day : app.calendarMode }

    var body: some View {
        VStack(spacing: 0) {
            switch mode {
            case .month:
                PhoneMonth()
            case .threeDay:
                DayPager(span: 3, start: app.calendarDate).id(3)
            case .day, .week:
                WeekStrip()
                Divider()
                DayPager(span: 1, start: app.calendarDate).id(1)
            }
        }
        .background(Color(uiColor: mode == .month ? .systemGroupedBackground : .systemBackground))
        .navigationTitle(app.calendarDate.formatted(.dateTime.month(.wide).year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Today") { app.calendarDate = Date() }
            }
            ToolbarItem(placement: .primaryAction) { options }
        }
    }

    private var options: some View {
        Menu("Calendar options", systemImage: "line.3.horizontal.decrease") {
            Picker("View", selection: Binding(get: { mode }, set: { app.calendarMode = $0 })) {
                Label("Day", systemImage: "calendar.day.timeline.left").tag(CalendarMode.day)
                Label("3 Days", systemImage: "rectangle.split.3x1").tag(CalendarMode.threeDay)
                Label("Month", systemImage: "square.grid.3x3").tag(CalendarMode.month)
            }
            .pickerStyle(.inline)
            Section("Calendars") {
                ForEach(store.calendars) { calendar in
                    Toggle(calendar.name, isOn: Binding(
                        get: { !store.hiddenCalendarIDs.contains(calendar.id) },
                        set: { _ in store.toggleCalendarVisibility(calendar.id) }
                    ))
                }
            }
            .menuActionDismissBehavior(.disabled)
            Divider()
            Button("Plan My Day…", systemImage: "wand.and.stars") { app.showDayPlan = true }
        }
    }
}

/// Pages to swipe through, one at a time. An iPhone on its side has margins for its camera and round
/// corners: a page runs across them and keeps what it shows inside, so a swipe always ends on one page.
private struct Pager<Page: View>: View {
    let range: ClosedRange<Int>
    @Binding var page: Int?
    /// The sides of the screen the pages run up to.
    var edges: Edge.Set = .horizontal
    @ViewBuilder let content: (Int) -> Page

    var body: some View {
        GeometryReader { geometry in
            let margins = geometry.safeAreaInsets
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(range, id: \.self) { index in
                        content(index)
                            .safeAreaPadding(.leading, margins.leading)
                            .safeAreaPadding(.trailing, margins.trailing)
                            .safeAreaPadding(.bottom, edges.contains(.bottom) ? margins.bottom : 0)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollIndicators(.never)
            .ignoresSafeArea(edges: edges)
        }
    }
}

// MARK: - By the hour

/// Pages of the hour grid, `span` days to a page.
private struct DayPager: View {
    @Environment(AppState.self) private var app
    let span: Int
    /// The first day of page 0. The others are counted from it.
    @State private var origin: Date
    @State private var page: Int? = 0

    init(span: Int, start: Date) {
        self.span = span
        _origin = State(initialValue: start.startOfDay)
    }

    var body: some View {
        // The grid runs on under the tabs, which are glass, and can still be scrolled clear of them.
        Pager(range: -2000...2000, page: $page, edges: [.horizontal, .bottom]) { index in
            let first = firstDay(index)
            TimeGrid(days: (0..<span).map { first.addingDays($0) }, showsHeader: span > 1)
        }
        .onChange(of: page) { _, page in
            // Swiped to other days.
            guard let page, !shows(app.calendarDate, on: page) else { return }
            app.calendarDate = firstDay(page)
        }
        .onChange(of: app.calendarDate) { _, date in
            // Sent to a day: by the strip above, the Today button, or something opened from elsewhere.
            guard let current = page, !(span == 1 ? shows(date, on: current) : firstDay(current).isSameDay(as: date)) else { return }
            let target = index(of: date)
            if firstDay(target).isSameDay(as: date), abs(target - current) == 1 {
                withAnimation(.smooth(duration: 0.3)) { page = target }
            } else {
                origin = date.startOfDay
                page = 0
            }
        }
    }

    private func firstDay(_ index: Int) -> Date { origin.addingDays(index * span) }

    private func index(of date: Date) -> Int {
        let days = Calendar.current.dateComponents([.day], from: origin, to: date.startOfDay).day ?? 0
        return Int((Double(days) / Double(span)).rounded(.down))
    }

    private func shows(_ date: Date, on page: Int) -> Bool { index(of: date) == page }
}

/// The week as a row of days to tap, with a dot under those that have something planned.
private struct WeekStrip: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var origin = Date().startOfWeek
    @State private var week: Int?

    var body: some View {
        Pager(range: -1040...1040, page: $week) { index in
            row(origin.addingDays(index * 7)).frame(height: 66)
        }
        .frame(height: 66)
        // Seven days have to fit across, however large the text is elsewhere.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: app.calendarDate, initial: true) { old, date in
            let target = index(of: date)
            guard target != week else { return }
            withAnimation(week == nil || abs(target - (week ?? target)) > 1 ? nil : .smooth(duration: 0.3)) { week = target }
        }
        .onChange(of: week) { old, week in
            // Swiped to another week: the same weekday there.
            guard old != nil, let week, week != index(of: app.calendarDate) else { return }
            app.calendarDate = app.calendarDate.addingDays((week - index(of: app.calendarDate)) * 7)
        }
    }

    private func index(of date: Date) -> Int {
        let days = Calendar.current.dateComponents([.day], from: origin, to: date.startOfWeek).day ?? 0
        return Int((Double(days) / 7).rounded())
    }

    private func row(_ start: Date) -> some View {
        let planned = store.plannedDays(in: DateInterval(start: start, end: start.addingDays(7)))
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { offset in
                let day = start.addingDays(offset)
                Button { app.calendarDate = day } label: {
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        DayNumber(day: day, isSelected: day.isSameDay(as: app.calendarDate))
                        Circle()
                            .fill(planned.contains(day) ? Color.secondary : .clear)
                            .frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityAddTraits(day.isSameDay(as: app.calendarDate) ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
    }
}

/// A day of the month: in a filled circle when chosen, in the accent colour when it is today.
private struct DayNumber: View {
    let day: Date
    let isSelected: Bool
    var isDimmed = false

    var body: some View {
        Text(day.formatted(.dateTime.day()))
            .font(.title3.weight(isSelected || day.isToday ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(ink)
            .frame(width: 36, height: 36)
            .background(isSelected ? (day.isToday ? Color.appAccent : Color.primary) : .clear, in: Circle())
    }

    private var ink: Color {
        if isSelected { return day.isToday ? .white : Color(uiColor: .systemBackground) }
        if day.isToday { return .appAccent }
        return isDimmed ? Color.secondary.opacity(0.5) : .primary
    }
}

// MARK: - Month

private struct PhoneMonth: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.verticalSizeClass) private var height
    @State private var origin = Date().startOfMonth
    @State private var month: Int?

    private static let rowHeight: CGFloat = 48

    var body: some View {
        Group {
            if height == .compact {
                // On its side a phone is too low for both, so they are next to each other.
                HStack(spacing: 0) {
                    ScrollView { grid }
                    Divider().ignoresSafeArea(edges: .bottom)
                    plans(for: app.calendarDate)
                }
            } else {
                VStack(spacing: 0) {
                    grid
                    Divider().padding(.top, 6)
                    plans(for: app.calendarDate)
                }
            }
        }
        .onChange(of: app.calendarDate, initial: true) { _, date in
            let target = index(of: date)
            guard target != month else { return }
            withAnimation(month == nil || abs(target - (month ?? target)) > 1 ? nil : .smooth(duration: 0.3)) { month = target }
        }
        .onChange(of: month) { old, month in
            // Swiped to another month: today if it is in there, otherwise its first day.
            guard old != nil, let month, month != index(of: app.calendarDate) else { return }
            app.calendarDate = index(of: Date()) == month ? Date() : firstDay(month)
        }
    }

    private var grid: some View {
        let shown = firstDay(month ?? index(of: app.calendarDate))
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { offset in
                    Text(shown.startOfWeek.addingDays(offset).formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

            Pager(range: -600...600, page: $month) { index in page(firstDay(index)) }
                .frame(height: CGFloat(weeks(in: shown)) * Self.rowHeight)
                .clipped()
                .animation(.smooth(duration: 0.25), value: weeks(in: shown))
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func firstDay(_ index: Int) -> Date { Calendar.current.date(byAdding: .month, value: index, to: origin) ?? origin }

    private func index(of date: Date) -> Int {
        Calendar.current.dateComponents([.month], from: origin, to: date.startOfMonth).month ?? 0
    }

    /// How many rows a month needs.
    private func weeks(in month: Date) -> Int {
        Calendar.current.range(of: .weekOfMonth, in: .month, for: month)?.count ?? 6
    }

    private func page(_ month: Date) -> some View {
        let start = month.startOfWeek
        return VStack(spacing: 0) {
            ForEach(0..<weeks(in: month), id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        cell(start.addingDays(row * 7 + column), in: month)
                    }
                }
                .frame(height: Self.rowHeight)
            }
        }
        .padding(.horizontal, 8)
    }

    private func cell(_ day: Date, in month: Date) -> some View {
        let colors = dots(on: day)
        return Button { app.calendarDate = day } label: {
            VStack(spacing: 1) {
                DayNumber(
                    day: day, isSelected: day.isSameDay(as: app.calendarDate),
                    isDimmed: !Calendar.current.isDate(day, equalTo: month, toGranularity: .month)
                )
                HStack(spacing: 3) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                        Circle().fill(color).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 6)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(colors.isEmpty ? "Nothing planned" : "Has plans")
        .accessibilityAddTraits(day.isSameDay(as: app.calendarDate) ? .isSelected : [])
    }

    /// Up to three dots, in the colours of the calendars and folders that have something on that day.
    private func dots(on day: Date) -> [Color] {
        var seen: Set<String> = [], colors: [Color] = []
        for event in store.events(on: day) where seen.insert(event.calendarID).inserted {
            colors.append(store.calendar(event.calendarID)?.color ?? .appAccent)
        }
        for task in store.tasks(on: day) where !task.isDone && seen.insert(task.folderID).inserted {
            colors.append(store.folder(task.folderID)?.color ?? .appAccent)
        }
        return Array(colors.prefix(3))
    }

    private func plans(for day: Date) -> some View {
        let events = store.events(on: day), tasks = store.tasks(on: day)
        let count = events.count + tasks.count
        return ScrollView {
            PlannerSection(title: day.formatted(.dateTime.weekday(.wide).day().month(.wide)), count: count == 0 ? nil : count) {
                if events.isEmpty, tasks.isEmpty { EmptyHint(text: store.showsLoading ? "Loading…" : "Nothing planned.") }
                ForEach(events) { EventRow(event: $0) }
                ForEach(tasks) { TaskRow(task: $0, showDue: $0.hasTime) }
            }
            .padding(16)
        }
        .swipeableRows()
    }
}

extension Date {
    fileprivate var startOfMonth: Date { Calendar.current.dateInterval(of: .month, for: self)?.start ?? startOfDay }
}
