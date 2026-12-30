import Foundation

/// "Plan my day": proposing times for tasks around what is already on the calendar, and applying them.
extension PlannerStore {
    /// What already takes up time on a day: timed events on calendars that are showing, and tasks
    /// that have a time, leaving out the tasks about to be planned.
    func busyTimes(on day: Date, excluding planned: Set<String> = []) -> [DateInterval] {
        let eventTimes = events(on: day)
            .filter { !$0.isAllDay && $0.end > $0.start }
            .map { DateInterval(start: $0.start, end: $0.end) }
        let taskTimes = tasks(on: day)
            .filter { $0.hasTime && !$0.isDone && !planned.contains($0.id) }
            .compactMap { task in
                task.due.map { DateInterval(start: $0, duration: Double(task.estimate ?? PlannerTask.defaultMinutes) * 60) }
            }
        return eventTimes + taskTimes
    }

    /// The days in a stretch that have something planned: an event on a calendar that is showing, or
    /// an open task that is due. Each is the start of its day.
    func plannedDays(in interval: DateInterval) -> Set<Date> {
        var days: Set<Date> = []
        for event in events
        where event.start < interval.end && event.end > interval.start && !hiddenCalendarIDs.contains(event.calendarID) {
            var day = max(event.start, interval.start).startOfDay
            let last = min(event.end, interval.end)
            while day < last {
                days.insert(day)
                day = day.addingDays(1)
            }
        }
        for task in tasks where !task.isDone {
            if let due = task.due, due >= interval.start, due < interval.end { days.insert(due.startOfDay) }
        }
        return days
    }

    /// Proposes a time on `day` for each of the chosen tasks, between two times of day (minutes
    /// after midnight). Nothing is changed until the plan is applied.
    func proposePlan(
        for day: Date, taskIDs: Set<String>, from startMinutes: Int, to endMinutes: Int, now: Date = Date()
    ) -> DayPlanner.Plan {
        let chosen = DayPlanner.candidates(tasks, for: day).filter { taskIDs.contains($0.id) }
        guard let window = DayPlanner.window(on: day, from: startMinutes, to: endMinutes, now: now) else {
            return DayPlanner.Plan(unplaced: chosen.map(\.id))
        }
        return DayPlanner.plan(tasks: chosen, busy: busyTimes(on: day, excluding: taskIDs), window: window)
    }

    /// Gives one task a time, or another one than it had. Undo puts it back as it was.
    func setTime(_ start: Date, for id: String) {
        guard let original = task(id) else { return }
        var moved = original
        moved.shiftStart(forDueOn: start)
        moved.due = start
        moved.hasTime = true
        guard saveTask(moved) != nil else { return }
        let day = DayText.relative(start)
        let when = switch day {
        case "Today": DayText.time(start)
        case "Tomorrow": "tomorrow at \(DayText.time(start))"
        default: "\(day) at \(DayText.time(start))"
        }
        // The later times of one that repeats go by this one, so that is worth a word.
        let repeats = original.repeatRule == nil ? "" : " from now on"
        announce("Set for \(when)\(repeats): “\(original.title)”", symbol: "clock") { [weak self] in
            self?.saveTask(original)
        }
    }

    /// Moves a task to another day; one with a time keeps it.
    func moveTask(_ id: String, to day: Date?) {
        guard var task = task(id) else { return }
        task.move(to: day)
        saveTask(task)
    }

    /// Gives each planned task its time. One Undo puts them all back as they were.
    func apply(_ plan: DayPlanner.Plan) {
        var originals: [PlannerTask] = []
        for placement in plan.placements {
            guard let original = task(placement.taskID) else { continue }
            var planned = original
            planned.shiftStart(forDueOn: placement.start)
            planned.due = placement.start
            planned.hasTime = true
            if saveTask(planned) != nil { originals.append(original) }
        }
        guard !originals.isEmpty, let first = plan.placements.first else { return }
        let count = originals.count
        let message = "Planned \(count == 1 ? "1 task" : "\(count) tasks") for \(DayText.relative(first.start).lowercased())"
        announce(message, symbol: "wand.and.stars") { [weak self] in
            originals.forEach { self?.saveTask($0) }
        }
    }
}
