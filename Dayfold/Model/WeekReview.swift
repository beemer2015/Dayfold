import Foundation

/// One week looked back on: what got done, how the time was spent, and how the habits went.
struct WeekReview: Equatable {
    struct Day: Identifiable, Equatable {
        var date: Date
        /// Tasks ticked off that day.
        var completed = 0
        /// Minutes of timed events, counted once where events overlap in the same calendar.
        var scheduledMinutes = 0
        var isFuture = false

        var id: Date { date }
    }

    /// Time in one calendar on one day, for the stacked chart.
    struct Slice: Identifiable, Equatable {
        var date: Date
        var calendarID: String
        var minutes: Int

        var id: String { "\(calendarID)|\(date.timeIntervalSinceReferenceDate)" }
    }

    struct HabitWeek: Identifiable, Equatable {
        var id: UUID
        var name: String
        /// One flag per day of the week, in order.
        var days: [Bool]

        var count: Int { days.filter { $0 }.count }
    }

    /// Focus recorded against one task over the week.
    struct FocusLine: Identifiable, Equatable {
        var id: String
        var title: String
        var minutes: Int
        var sessions: Int
    }

    var start: Date
    var days: [Day] = []
    var slices: [Slice] = []
    /// Tasks ticked off in the week, most recent first.
    var completed: [PlannerTask] = []
    /// Tasks that were due in the week (before today) and are still open.
    var slipped: [PlannerTask] = []
    /// How many were ticked off the week before, for comparison.
    var completedWeekBefore = 0
    var habits: [HabitWeek] = []
    /// Days of the week that have begun, counting today.
    var daysElapsed = 0
    /// Focus sessions that began in the week, added up per task, the most time first.
    var focus: [FocusLine] = []

    var focusMinutes: Int { focus.reduce(0) { $0 + $1.minutes } }
    var focusSessions: Int { focus.reduce(0) { $0 + $1.sessions } }

    var end: Date { days.last.map { $0.date.addingTimeInterval(86_400) } ?? start }
    var scheduledMinutes: Int { days.reduce(0) { $0 + $1.scheduledMinutes } }
    var busiestDay: Day? { days.filter { $0.scheduledMinutes > 0 }.max { $0.scheduledMinutes < $1.scheduledMinutes } }

    /// Share of habit check-offs made, out of those possible so far this week. nil without habits or days.
    var habitRate: Double? {
        let possible = habits.count * daysElapsed
        guard possible > 0 else { return nil }
        let made = habits.reduce(0) { $0 + $1.days.prefix(daysElapsed).filter { $0 }.count }
        return Double(made) / Double(possible)
    }

    static func make(
        weekOf date: Date, tasks: [PlannerTask], events: [PlannerEvent], habits: [Habit],
        focus: [FocusSession] = [], hiddenCalendarIDs: Set<String> = [], now: Date = Date(), calendar: Calendar = .current
    ) -> WeekReview {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        let before = calendar.date(byAdding: .day, value: -7, to: start) ?? start.addingTimeInterval(-7 * 86_400)
        let today = calendar.startOfDay(for: now)

        var review = WeekReview(start: start)
        review.daysElapsed = dates.filter { $0 <= today }.count

        let done = tasks.filter { $0.isDone && $0.completedAt != nil }
        review.completed = done
            .filter { $0.completedAt! >= start && $0.completedAt! < end }
            .sorted { $0.completedAt! > $1.completedAt! }
        review.completedWeekBefore = done.filter { $0.completedAt! >= before && $0.completedAt! < start }.count
        review.slipped = tasks
            .filter { task in
                guard !task.isDone, let due = task.due else { return false }
                return due >= start && due < min(end, today)
            }
            .sorted { ($0.due ?? .distantPast) < ($1.due ?? .distantPast) }

        let timed = events.filter { !$0.isAllDay && !hiddenCalendarIDs.contains($0.calendarID) }
        for day in dates {
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            var entry = Day(date: day, isFuture: day > today)
            entry.completed = review.completed.filter { $0.completedAt! >= day && $0.completedAt! < dayEnd }.count
            var perCalendar: [String: [DateInterval]] = [:]
            for event in timed where event.start < dayEnd && event.end > day {
                let clipped = DateInterval(start: max(event.start, day), end: min(event.end, dayEnd))
                perCalendar[event.calendarID, default: []].append(clipped)
            }
            for (calendarID, spans) in perCalendar.sorted(by: { $0.key < $1.key }) {
                let minutes = Int((coveredSeconds(spans) / 60).rounded())
                guard minutes > 0 else { continue }
                review.slices.append(Slice(date: day, calendarID: calendarID, minutes: minutes))
                entry.scheduledMinutes += minutes
            }
            review.days.append(entry)
        }

        // Sessions on the same task are one line; a task that has since been renamed keeps its newest name.
        var lines: [String: FocusLine] = [:]
        for session in focus.sorted(by: { $0.start < $1.start }) where session.start >= start && session.start < end {
            let key = session.taskID ?? "title:\(session.title)"
            var line = lines[key] ?? FocusLine(id: key, title: session.title, minutes: 0, sessions: 0)
            line.title = tasks.first { $0.id == session.taskID }?.title ?? session.title
            line.minutes += session.minutes
            line.sessions += 1
            lines[key] = line
        }
        review.focus = lines.values.sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.title < $1.title }

        review.habits = habits.map { habit in
            HabitWeek(id: habit.id, name: habit.name, days: dates.map { habit.completions.contains(dayKey($0, calendar: calendar)) })
        }
        return review
    }

    /// Total time covered by the spans, with overlaps counted once.
    private static func coveredSeconds(_ spans: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var reach: Date?
        for span in spans.sorted(by: { $0.start < $1.start }) {
            let from = max(span.start, reach ?? span.start)
            if span.end > from { total += span.end.timeIntervalSince(from) }
            reach = max(reach ?? span.end, span.end)
        }
        return total
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
