import SwiftUI
import UniformTypeIdentifiers

/// The hour-by-hour grid behind the Day, 3 Days and Week views.
struct TimeGrid: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let days: [Date]
    /// Off where the days are already named above the grid, as they are on a phone.
    var showsHeader = true

    private let hourHeight: CGFloat = 54
    private let gutter: CGFloat = 56
    #if os(macOS)
    private let narrowestDay: CGFloat = 80
    #else
    /// A week has to fit an iPad held upright with the sidebar open.
    private let narrowestDay: CGFloat = 44
    #endif

    var body: some View {
        GeometryReader { geometry in
            let columnWidth = max(narrowestDay, (geometry.size.width - gutter) / CGFloat(max(1, days.count)))
            VStack(spacing: 0) {
                if showsHeader { header(columnWidth: columnWidth) }
                allDayRow(columnWidth: columnWidth)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            hourLabels
                            ForEach(days, id: \.self) { day in
                                DayColumn(day: day, hourHeight: hourHeight, width: columnWidth, showsNow: hasToday)
                            }
                        }
                        .frame(height: hourHeight * 24)
                        .padding(.vertical, 8)
                    }
                    .onAppear { proxy.scrollTo(openingHour, anchor: .top) }
                }
            }
        }
        #if os(iOS)
        // An hour is always as tall, so text in it can only grow so far.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        #endif
    }

    private var hasToday: Bool { days.contains(where: \.isToday) }

    /// Where the grid opens: a little above the present moment when today is showing, otherwise the
    /// start of the working day.
    private var openingHour: Int {
        hasToday ? max(0, Calendar.current.component(.hour, from: Date()) - 2) : 7
    }

    private func header(columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { day in
                HStack(spacing: 6) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(.caption.weight(.medium))
                        .foregroundStyle(day.isToday ? Color.appAccent : Color.secondary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.title3.weight(day.isToday ? .bold : .regular))
                        .foregroundStyle(day.isToday ? Color.white : Color.primary)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(day.isToday ? Color.appAccent : Color.clear, in: Circle())
                        #if os(iOS)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        #endif
                }
                .frame(width: columnWidth)
                .modifier(DayDrop(day: day))
            }
        }
        .padding(.vertical, 8)
    }

    /// All-day events and untimed tasks sit above the grid.
    @ViewBuilder
    private func allDayRow(columnWidth: CGFloat) -> some View {
        let hasAny = days.contains { day in
            store.events(on: day).contains(where: \.isAllDay) || store.tasks(on: day).contains { !$0.hasTime }
        }
        if hasAny {
            HStack(alignment: .top, spacing: 0) {
                Text("all-day")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: gutter - 8, alignment: .trailing)
                    .padding(.trailing, 8)
                ForEach(days, id: \.self) { day in
                    AllDayCell(day: day)
                        .frame(width: columnWidth, alignment: .topLeading)
                        .modifier(DayDrop(day: day))
                }
            }
            .padding(.bottom, 6)
        }
    }

    private var hourLabels: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let nowMinutes = hasToday ? NotificationPlanner.minutes(of: timeline.date) : nil
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(label(for: hour))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: gutter - 8, height: hourHeight, alignment: .topTrailing)
                        .offset(y: -6)
                        .padding(.trailing, 8)
                        // The time of day sits over the hour it is closest to, so that hour steps aside.
                        .opacity(nowMinutes.map { abs($0 - hour * 60) < 16 } == true ? 0 : 1)
                        .id(hour)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let nowMinutes {
                    Text(nowLabel(timeline.date))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(.red, in: Capsule())
                        .fixedSize()
                        .offset(x: -3, y: CGFloat(nowMinutes) / 60 * hourHeight - 8)
                        .accessibilityLabel("Now, \(DayText.time(timeline.date))")
                }
            }
        }
    }

    private func nowLabel(_ date: Date) -> String {
        #if os(iOS)
        // The hours beside it say AM or PM. With that, "12:40 PM" would run off the edge of the screen.
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
        #else
        DayText.time(date)
        #endif
    }

    private func label(for hour: Int) -> String {
        guard hour > 0, let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) else { return "" }
        return date.formatted(.dateTime.hour())
    }
}

/// Dropping a task on a day's heading or its all-day strip gives it that day, with no time.
private struct DayDrop: ViewModifier {
    @Environment(PlannerStore.self) private var store
    let day: Date
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .frame(minHeight: 22, alignment: .top)
            .background(Color.appAccent.opacity(isTargeted ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { payloads, _ in
                let tasks = payloads.filter { $0.hasPrefix("task:") }
                tasks.forEach { store.unschedule(payload: $0, on: day) }
                return !tasks.isEmpty
            } isTargeted: { isTargeted = $0 }
    }
}

/// Follows a task or event dragged over a day column, and gives it the time it is dropped on.
private struct TimeDrop: DropDelegate {
    let day: Date
    let hourHeight: CGFloat
    let store: PlannerStore
    @Binding var hover: Date?

    /// The time under the pointer, to the nearest quarter of an hour.
    static func time(atY y: CGFloat, on day: Date, hourHeight: CGFloat) -> Date {
        let minutes = Int((y / hourHeight * 4).rounded()) * 15
        return day.startOfDay.addingMinutes(min(max(0, minutes), 24 * 60 - 15))
    }

    private func time(_ info: DropInfo) -> Date {
        Self.time(atY: info.location.y, on: day, hourHeight: hourHeight)
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

    func dropEntered(info: DropInfo) { hover = time(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let date = time(info)
        if hover != date { hover = date }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { hover = nil }

    func performDrop(info: DropInfo) -> Bool {
        let date = time(info)
        hover = nil
        let providers = info.itemProviders(for: [.text])
        for provider in providers {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? String else { return }
                Task { @MainActor in store.schedule(payload: payload, at: date) }
            }
        }
        return !providers.isEmpty
    }
}

private struct AllDayCell: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let day: Date

    var body: some View {
        let events = store.events(on: day).filter(\.isAllDay)
        let tasks = store.tasks(on: day).filter { !$0.hasTime }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(events) { event in
                let color = store.calendar(event.calendarID)?.color ?? .appAccent
                Text(event.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 5))
                    .onTapGesture { app.editingEvent = event }
            }
            ForEach(tasks.prefix(3)) { task in
                let color = store.folder(task.folderID)?.color ?? .appAccent
                HStack(spacing: 4) {
                    CheckCircle(isDone: task.isDone, progress: task.subtaskProgress, color: color, size: 12) {
                        store.toggleTask(task.id)
                    }
                    Text(task.title)
                        .font(.caption)
                        .lineLimit(1)
                        .strikethrough(task.isDone)
                        .foregroundStyle(task.isDone ? .secondary : .primary)
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { app.selectedTaskID = task.id }
                .draggable("task:\(task.id)")
            }
            if tasks.count > 3 {
                Text("+\(tasks.count - 3) more").font(.caption2).foregroundStyle(.secondary).padding(.leading, 4)
            }
        }
        .padding(.horizontal, 3)
    }
}

/// One day's column: hour lines, timed events laid out side by side, timed tasks and the current-time line.
private struct DayColumn: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let day: Date
    let hourHeight: CGFloat
    let width: CGFloat
    /// Whether today is among the days on screen, so the present moment is marked across all of them.
    var showsNow = false
    @State private var isDragging = false
    /// The time a dragged task would land on, while it hovers over this column.
    @State private var dropTime: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            column(now: timeline.date)
        }
        .frame(width: width, height: hourHeight * 24, alignment: .topLeading)
        .zIndex(isDragging ? 1 : 0)
        .onDrop(of: [.text], delegate: TimeDrop(day: day, hourHeight: hourHeight, store: store, hover: $dropTime))
    }

    private func column(now: Date) -> some View {
        let dayStart = day.startOfDay
        let dayEnd = dayStart.addingDays(1)
        let events = store.events(on: day).filter { !$0.isAllDay }
        let placed = CalendarLayout.place(
            events.map { CalendarLayout.Span(id: $0.id, start: max($0.start, dayStart), end: min($0.end, dayEnd)) }
        )
        let tasks = store.tasks(on: day).filter(\.hasTime)
        // How much of this day is already behind us: all of a past day, none of a day to come.
        let elapsed = min(max(0, y(now, from: dayStart)), hourHeight * 24)

        return ZStack(alignment: .topLeading) {
            if Calendar.current.isDateInWeekend(day) {
                Color.primary.opacity(0.025)
            }
            if elapsed > 0 {
                Color.primary.opacity(0.04)
                    .frame(height: elapsed)
                    .allowsHitTesting(false)
            }
            Canvas { context, size in
                for hour in 0...24 {
                    var line = Path()
                    let y = CGFloat(hour) * hourHeight
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(.primary.opacity(0.09)), lineWidth: 1)
                }
                var edge = Path()
                edge.move(to: .zero)
                edge.addLine(to: CGPoint(x: 0, y: size.height))
                context.stroke(edge, with: .color(.primary.opacity(0.09)), lineWidth: 1)
            }

            Color.clear
                .contentShape(Rectangle())
                #if os(iOS)
                // A stray tap while scrolling must not start an event, so a finger has to rest first.
                .gesture(HoldGesture { createEvent(atY: $0.y) })
                #else
                .gesture(SpatialTapGesture().onEnded { tap in createEvent(atY: tap.location.y) })
                #endif

            ForEach(placed) { span in
                if let event = events.first(where: { $0.id == span.id }) {
                    let slot = (width - 6) / CGFloat(span.columns)
                    let height = max(20, y(span.end, from: dayStart) - y(span.start, from: dayStart))
                    EventBlock(
                        event: event, width: slot - 2, height: height - 2,
                        hourHeight: hourHeight, dayWidth: width, isDragging: $isDragging
                    )
                    // What has finished fades back, so the eye lands on what is still to come.
                    .opacity(event.end <= now ? 0.6 : 1)
                    .offset(x: 2 + CGFloat(span.column) * slot, y: y(span.start, from: dayStart) + 1)
                }
            }

            ForEach(tasks) { task in
                if let due = task.due {
                    TaskBlock(task: task, width: width - 8, hourHeight: hourHeight, dayWidth: width, isDragging: $isDragging)
                        .offset(x: 4, y: y(due, from: dayStart) + 1)
                }
            }

            if let dropTime {
                HStack(spacing: 4) {
                    Text(DayText.time(dropTime))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.appAccent, in: Capsule())
                    Rectangle().fill(Color.appAccent).frame(height: 2)
                }
                .frame(width: width - 4, height: 16)
                .offset(x: 2, y: y(dropTime, from: dayStart) - 8)
                .allowsHitTesting(false)
            }

            // The present moment: a firm line with a dot on today, and a faint one carried across the
            // other days on screen so the time can be read off any of them.
            if day.isToday {
                HStack(spacing: 0) {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Rectangle().fill(.red).frame(height: 2)
                }
                .offset(x: -4.5, y: y(now, from: dayStart) - 4.5)
                .allowsHitTesting(false)
            } else if showsNow {
                Rectangle()
                    .fill(.red.opacity(0.3))
                    .frame(height: 1)
                    .offset(y: CGFloat(NotificationPlanner.minutes(of: now)) / 60 * hourHeight - 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private func y(_ date: Date, from dayStart: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(dayStart) / 3600) * hourHeight
    }

    private func createEvent(atY y: CGFloat) {
        let minutes = Int(y / hourHeight * 2) * 30
        let start = day.startOfDay.addingMinutes(min(max(0, minutes), 23 * 60))
        app.editingEvent = store.draftEvent(start: start)
    }
}

/// Lets a block be dragged to a new time (vertically) or day (horizontally), snapping to 15 minutes.
private struct GridDrag: ViewModifier {
    let hourHeight: CGFloat
    let dayWidth: CGFloat
    @Binding var isDragging: Bool
    let onMove: (_ minutes: Int, _ days: Int) -> Void
    @State private var translation: CGSize = .zero
    /// Picked up: by the pointer once it moves, by a finger once it has rested on the block a moment.
    @State private var isLifted = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isLifted ? 1.02 : 1)
            .offset(translation)
            .shadow(color: .black.opacity(isLifted ? 0.25 : 0), radius: 6, y: 3)
            .animation(.snappy(duration: 0.15), value: isLifted)
            .pointerOrHeldTouchDrag(minimumDistance: 5) { moved in
                translation = moved
                isLifted = true
                isDragging = true
            } onEnded: { moved in
                let minutes = Int((moved.height / hourHeight * 4).rounded()) * 15
                let days = Int((moved.width / dayWidth).rounded())
                translation = .zero
                isLifted = false
                isDragging = false
                if minutes != 0 || days != 0 { onMove(minutes, days) }
            }
            .zIndex(isLifted ? 10 : 0)
    }
}

private struct EventBlock: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let event: PlannerEvent
    let width: CGFloat
    let height: CGFloat
    let hourHeight: CGFloat
    let dayWidth: CGFloat
    @Binding var isDragging: Bool
    @State private var resize: CGFloat = 0

    var body: some View {
        let calendar = store.calendar(event.calendarID)
        let color = calendar?.color ?? .appAccent
        let shownHeight = max(16, height + resize)
        let canEdit = calendar?.isWritable ?? true

        VStack(alignment: .leading, spacing: 1) {
            Text(event.title.isEmpty ? "Untitled" : event.title)
                .font(.caption.weight(.semibold))
                .lineLimit(shownHeight > 44 ? 2 : 1)
            if shownHeight > 32 {
                Text(DayText.timeRange(event.start, resizedEnd))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .frame(width: max(10, width), height: shownHeight, alignment: .topLeading)
        .background(color.opacity(0.24))
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .bottom) {
            if canEdit {
                // The bottom edge changes the length. It takes up to a third of the block, so there is
                // enough of it to find with a fingertip while a short event can still be picked up.
                Color.clear
                    .frame(height: min(12, max(7, shownHeight / 3)))
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onHover { inside in
                        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
                    #endif
                    .pointerOrHeldTouchDrag(minimumDistance: 2) { moved in
                        resize = moved.height
                    } onEnded: { _ in
                        var copy = event
                        copy.end = resizedEnd
                        resize = 0
                        if copy.end != event.end { store.saveEvent(copy) }
                    }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { app.editingEvent = event }
        .modifier(GridDrag(hourHeight: hourHeight, dayWidth: dayWidth, isDragging: $isDragging) { minutes, days in
            guard canEdit else { return }
            var copy = event
            let length = event.end.timeIntervalSince(event.start)
            copy.start = event.start.addingDays(days).addingMinutes(minutes)
            copy.end = copy.start.addingTimeInterval(length)
            store.saveEvent(copy)
        })
        .help("\(event.title) · \(DayText.timeRange(event.start, event.end))")
        .debugFrame(event.id)
    }

    /// The end time while the bottom edge is being dragged, snapped to 15 minutes.
    private var resizedEnd: Date {
        let delta = Int((resize / hourHeight * 4).rounded()) * 15
        return max(event.start.addingMinutes(15), event.end.addingMinutes(delta))
    }
}

private struct TaskBlock: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let task: PlannerTask
    let width: CGFloat
    let hourHeight: CGFloat
    let dayWidth: CGFloat
    @Binding var isDragging: Bool

    var body: some View {
        let color = store.folder(task.folderID)?.color ?? .appAccent
        // A task with an estimate takes up that much of the day; without one it is a single line.
        let height = max(22, CGFloat(task.estimate ?? 0) / 60 * hourHeight - 2)
        let isTall = height >= 38
        HStack(alignment: isTall ? .top : .center, spacing: 5) {
            CheckCircle(isDone: task.isDone, progress: task.subtaskProgress, color: color, size: 13) {
                store.toggleTask(task.id)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(task.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(height >= 54 ? 2 : 1)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? .secondary : .primary)
                if isTall, let due = task.due, let estimate = task.estimate {
                    Text(DayText.timeRange(due, due.addingMinutes(estimate)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, isTall ? 4 : 0)
        .frame(width: max(10, width), height: height, alignment: isTall ? .topLeading : .leading)
        .background {
            RoundedRectangle(cornerRadius: 6).fill(Color.cardSurface)
            RoundedRectangle(cornerRadius: 6).fill(color.opacity(task.estimate == nil ? 0 : 0.1))
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .contentShape(Rectangle())
        .onTapGesture { app.selectedTaskID = task.id }
        .modifier(GridDrag(hourHeight: hourHeight, dayWidth: dayWidth, isDragging: $isDragging) { minutes, days in
            guard let due = task.due else { return }
            var copy = task
            let moved = due.addingDays(days).addingMinutes(minutes)
            copy.shiftStart(forDueOn: moved)
            copy.due = moved
            store.saveTask(copy)
        })
        .help(helpText)
    }

    private var helpText: String {
        guard let due = task.due else { return task.title }
        guard let estimate = task.estimate else { return "\(task.title) · \(DayText.time(due))" }
        return "\(task.title) · \(DayText.timeRange(due, due.addingMinutes(estimate)))"
    }
}
