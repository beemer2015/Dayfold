import Foundation

/// How full a day is: the time its events and tasks take, against the hours there are to plan into.
struct DayLoad: Identifiable, Equatable {
    var day: Date
    /// Minutes taken by events, counted once where they overlap.
    var events = 0
    /// Minutes the open tasks need, by their estimate or the usual half hour.
    var tasks = 0
    /// Minutes between the day's start and end; today, what is left of them.
    var hours = 0

    var id: Date { day }
    var planned: Int { events + tasks }
    var free: Int { max(0, hours - planned) }
    var over: Int { max(0, planned - hours) }
}

/// The hours tasks are planned into: the two times chosen in Plan My Day.
struct PlanningHours: Equatable {
    var start: Int
    var end: Int

    /// What is left of them on a day: all of them, or today what is still to come. nil when none is.
    func window(on day: Date, now: Date, step: Int = 15) -> DateInterval? {
        DayPlanner.window(on: day, from: start * 60, to: end * 60, now: now, step: step)
    }

    /// The day there is still room to plan into: today, or tomorrow once less than half an hour of
    /// today is left.
    func nextDay(now: Date) -> Date {
        let left = window(on: now, now: now)?.duration ?? 0
        return left < 1_800 ? now.startOfDay.addingDays(1) : now.startOfDay
    }
}

extension PlannerStore {
    /// The open tasks a day has to make room for. Today that includes what is overdue.
    func openTasks(for day: Date, now: Date) -> [PlannerTask] {
        tasks(on: day).filter { !$0.isDone } + (day.isSameDay(as: now) ? overdueTasks : [])
    }

    func load(on day: Date, hours: PlanningHours, now: Date) -> DayLoad {
        let open = openTasks(for: day, now: now)
        func minutes(_ tasks: [PlannerTask]) -> Int { tasks.reduce(0) { $0 + ($1.estimate ?? PlannerTask.defaultMinutes) } }
        guard let window = hours.window(on: day, now: now, step: 1) else {
            return DayLoad(day: day.startOfDay, tasks: minutes(open))
        }
        var taken = 0.0, reached = window.start
        for event in events(on: day) where !event.isAllDay {
            let start = max(event.start, reached), end = min(event.end, window.end)
            if start < end { taken += end.timeIntervalSince(start); reached = end }
        }
        // A task set for the evening takes nothing from the hours before it. One whose time has gone by
        // today still has to be done.
        let inside = open.filter { task in
            guard task.hasTime, let due = task.due, due.isSameDay(as: day) else { return true }
            return due < window.end && (due >= window.start || day.isSameDay(as: now))
        }
        return DayLoad(day: day.startOfDay, events: Int(taken / 60), tasks: minutes(inside), hours: Int(window.duration / 60))
    }

    /// The tasks among these that still need a time on a day: all but those that have one on it.
    private func waiting(_ tasks: [PlannerTask], on day: Date) -> [PlannerTask] {
        tasks.filter { !($0.hasTime && $0.due?.isSameDay(as: day) == true) }
    }

    /// Whether anything open for a day has no time on it yet.
    func hasWaitingTasks(on day: Date, now: Date) -> Bool { !waiting(openTasks(for: day, now: now), on: day).isEmpty }

    /// The first of a day's tasks that no gap is long enough for once the others have theirs. The
    /// total can leave room to spare and still have none of it in one piece.
    func taskWithoutGap(on day: Date, hours: PlanningHours, now: Date) -> PlannerTask? {
        guard let window = hours.window(on: day, now: now) else { return nil }
        let tasks = DayPlanner.ordered(waiting(openTasks(for: day, now: now), on: day))
        let plan = DayPlanner.plan(tasks: tasks, busy: busyTimes(on: day), window: window)
        return plan.unplaced.first.flatMap { task($0) }
    }

    /// The free stretches of a day, within the planning hours and not before now.
    func freeStretches(on day: Date, hours: PlanningHours, now: Date, atLeast minutes: Int = 15) -> [DateInterval] {
        guard let window = hours.window(on: day, now: now) else { return [] }
        var free: [DateInterval] = [], cursor = window.start
        for span in busyTimes(on: day).sorted(by: { $0.start < $1.start }) where span.end > cursor && span.start < window.end {
            if span.start > cursor { free.append(DateInterval(start: cursor, end: span.start)) }
            cursor = DayPlanner.roundedUp(span.end, step: 15)
        }
        if cursor < window.end { free.append(DateInterval(start: cursor, end: window.end)) }
        return free.filter { $0.duration >= Double(minutes) * 60 }
    }
}
