import SwiftUI

struct CalendarScreen: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.title.weight(.bold))
                Spacer()
                Picker("View", selection: $app.calendarMode) {
                    ForEach(CalendarMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                ControlGroup {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .help("Earlier")
                    Button("Today") { app.calendarDate = Date() }
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .help("Later")
                }
                .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 8)

            legend

            Divider()

            Group {
                if app.calendarMode == .month {
                    MonthGrid()
                } else {
                    TimeGrid(days: days)
                }
            }
            .animation(.smooth(duration: 0.25), value: app.calendarMode)
        }
    }

    /// One chip per calendar; click to show or hide its events.
    private var legend: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(store.calendars) { calendar in
                    let hidden = store.hiddenCalendarIDs.contains(calendar.id)
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { store.toggleCalendarVisibility(calendar.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(hidden ? Color.clear : calendar.color)
                                .overlay(Circle().strokeBorder(calendar.color, lineWidth: 1.5))
                                .frame(width: 9, height: 9)
                            Text(calendar.name)
                                .font(.caption)
                                .foregroundStyle(hidden ? .secondary : .primary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .rowHighlight(cornerRadius: 12)
                    }
                    .buttonStyle(.plain)
                    .help(hidden ? "Show \(calendar.name)" : "Hide \(calendar.name)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }

    private var days: [Date] {
        let base = app.calendarDate.startOfDay
        switch app.calendarMode {
        case .day: return [base]
        case .threeDay: return (0..<3).map { base.addingDays($0) }
        case .week, .month:
            let start = app.calendarDate.startOfWeek
            return (0..<7).map { start.addingDays($0) }
        }
    }

    private var title: String {
        switch app.calendarMode {
        case .day:
            return app.calendarDate.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .month:
            return app.calendarDate.formatted(.dateTime.month(.wide).year())
        case .threeDay, .week:
            guard let first = days.first, let last = days.last else { return "" }
            let sameMonth = Calendar.current.isDate(first, equalTo: last, toGranularity: .month)
            let start = first.formatted(.dateTime.day().month(.abbreviated))
            let end = sameMonth ? last.formatted(.dateTime.day()) : last.formatted(.dateTime.day().month(.abbreviated))
            return "\(start) – \(end) \(last.formatted(.dateTime.year()))"
        }
    }

    private func step(_ direction: Int) {
        let calendar = Calendar.current
        switch app.calendarMode {
        case .day: app.calendarDate = app.calendarDate.addingDays(direction)
        case .threeDay: app.calendarDate = app.calendarDate.addingDays(3 * direction)
        case .week: app.calendarDate = app.calendarDate.addingDays(7 * direction)
        case .month: app.calendarDate = calendar.date(byAdding: .month, value: direction, to: app.calendarDate) ?? app.calendarDate
        }
    }
}

// MARK: - Month

struct MonthGrid: View {
    @Environment(AppState.self) private var app

    var body: some View {
        let calendar = Calendar.current
        let monthStart = calendar.dateInterval(of: .month, for: app.calendarDate)?.start ?? app.calendarDate.startOfDay
        let gridStart = monthStart.startOfWeek
        let days = (0..<42).map { gridStart.addingDays($0) }

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { index in
                    Text(days[index].formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            Divider()
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let day = days[row * 7 + column]
                        MonthCell(day: day, isInMonth: calendar.isDate(day, equalTo: monthStart, toGranularity: .month))
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

private struct MonthCell: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let day: Date
    let isInMonth: Bool
    @State private var isTargeted = false

    private struct Item: Identifiable {
        let id: String
        let title: String
        let color: Color
        let isTask: Bool
        let isDone: Bool
        let payload: String
    }

    var body: some View {
        let items = self.items
        VStack(alignment: .leading, spacing: 2) {
            Button {
                app.calendarDate = day
                app.calendarMode = .day
            } label: {
                Text(day.formatted(.dateTime.day()))
                    .font(.callout.weight(day.isToday ? .bold : .regular))
                    .foregroundStyle(day.isToday ? Color.white : (isInMonth ? Color.primary : Color.secondary.opacity(0.6)))
                    .frame(minWidth: 24, minHeight: 24)
                    .background(day.isToday ? Color.accentColor : Color.clear, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Open this day")

            ForEach(items.prefix(3)) { item in
                HStack(spacing: 4) {
                    if item.isTask {
                        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 9))
                            .foregroundStyle(item.color)
                    } else {
                        RoundedRectangle(cornerRadius: 1.5).fill(item.color).frame(width: 3, height: 11)
                    }
                    Text(item.title)
                        .font(.caption)
                        .lineLimit(1)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(item.color.opacity(item.isTask ? 0 : 0.14), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
                .onTapGesture { open(item) }
                .draggable(item.payload)
            }
            if items.count > 3 {
                Text("+\(items.count - 3) more")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cellFill)
        .overlay(alignment: .trailing) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(width: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(height: 1) }
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
            app.editingEvent = store.draftEvent(start: start)
        }
        .dropDestination(for: String.self) { payloads, _ in
            payloads.forEach { store.move(payload: $0, to: day) }
            return !payloads.isEmpty
        } isTargeted: { isTargeted = $0 }
    }

    private var cellFill: Color {
        if isTargeted { return Color.accentColor.opacity(0.14) }
        if day.isToday { return Color.accentColor.opacity(0.06) }
        return Calendar.current.isDateInWeekend(day) ? Color.primary.opacity(0.025) : .clear
    }

    private var items: [Item] {
        let events = store.events(on: day).map { event in
            Item(
                id: "event:\(event.id)", title: event.title, color: store.calendar(event.calendarID)?.color ?? .accentColor,
                isTask: false, isDone: false, payload: "event:\(event.id)"
            )
        }
        let tasks = store.tasks(on: day).map { task in
            Item(
                id: "task:\(task.id)", title: task.title, color: store.folder(task.folderID)?.color ?? .accentColor,
                isTask: true, isDone: task.isDone, payload: "task:\(task.id)"
            )
        }
        return events + tasks
    }

    private func open(_ item: Item) {
        if item.isTask {
            app.selectedTaskID = String(item.payload.dropFirst(5))
        } else {
            app.editingEvent = store.event(String(item.payload.dropFirst(6)))
        }
    }
}
