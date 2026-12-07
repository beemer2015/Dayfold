import Foundation

/// Finds room on one day for tasks that have no time yet, working around what is already there.
enum DayPlanner {
    struct Placement: Identifiable, Equatable {
        var taskID: String
        var start: Date
        var minutes: Int

        var id: String { taskID }
        var end: Date { start.addingTimeInterval(Double(minutes) * 60) }
    }

    struct Plan: Equatable {
        /// Tasks that were given a time, earliest first.
        var placements: [Placement] = []
        /// Tasks there was no room for, in the order they were tried.
        var unplaced: [String] = []
    }

    /// Open tasks without a time that could be planned into `day`: those due on or before it come
    /// first (the most pressing at the top), then those with no date at all.
    static func candidates(_ tasks: [PlannerTask], for day: Date, calendar: Calendar = .current) -> [PlannerTask] {
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? day
        let open = tasks.filter { !$0.isDone && !($0.hasTime && $0.due != nil) }
        let dated = open.filter { ($0.due ?? .distantFuture) < dayEnd }
        let undated = open.filter { $0.due == nil }
        return ordered(dated) + ordered(undated)
    }

    /// Most important first, then longest waiting, then by name so the order never shuffles.
    static func ordered(_ tasks: [PlannerTask]) -> [PlannerTask] {
        tasks.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            let dueA = a.due ?? .distantFuture, dueB = b.due ?? .distantFuture
            if dueA != dueB { return dueA < dueB }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    /// The stretch of `day` to plan into: between the two times of day (minutes after midnight), and
    /// not before `now` when the day is today. nil when none of it is left.
    static func window(
        on day: Date, from startMinutes: Int, to endMinutes: Int, now: Date, step: Int = 15, calendar: Calendar = .current
    ) -> DateInterval? {
        let dayStart = calendar.startOfDay(for: day)
        var start = dayStart.addingTimeInterval(Double(startMinutes) * 60)
        let end = dayStart.addingTimeInterval(Double(endMinutes) * 60)
        if now > start { start = roundedUp(now, step: step) }
        return start < end ? DateInterval(start: start, end: end) : nil
    }

    /// Gives each task, in the order given, the earliest free stretch long enough for it. A task
    /// without an estimate is given `defaultMinutes`. Starts fall on a multiple of `step` minutes.
    static func plan(
        tasks: [PlannerTask], busy: [DateInterval], window: DateInterval,
        defaultMinutes: Int = PlannerTask.defaultMinutes, step: Int = 15
    ) -> Plan {
        var taken = busy.filter { $0.end > window.start && $0.start < window.end }.sorted { $0.start < $1.start }
        var plan = Plan()
        for task in tasks {
            let minutes = max(5, task.estimate ?? defaultMinutes)
            let length = Double(minutes) * 60
            var cursor = roundedUp(window.start, step: step)
            var start: Date?
            for span in taken {
                if cursor.addingTimeInterval(length) <= span.start { break }
                if span.end > cursor { cursor = roundedUp(span.end, step: step) }
            }
            if cursor.addingTimeInterval(length) <= window.end { start = cursor }
            guard let start else {
                plan.unplaced.append(task.id)
                continue
            }
            plan.placements.append(Placement(taskID: task.id, start: start, minutes: minutes))
            taken.append(DateInterval(start: start, duration: length))
            taken.sort { $0.start < $1.start }
        }
        plan.placements.sort { $0.start < $1.start }
        return plan
    }

    /// The next moment at or after `date` that falls on a multiple of `step` minutes.
    static func roundedUp(_ date: Date, step: Int) -> Date {
        let size = Double(max(1, step)) * 60
        let seconds = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / size).rounded(.up) * size)
    }
}
