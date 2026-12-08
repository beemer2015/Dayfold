import Foundation

/// What goes on a printed page for one day: the timed things in order, and the tasks to tick off.
/// Kept apart from the drawing so that what a page holds can be checked on its own.
struct PrintPlan: Equatable, Identifiable {
    struct Line: Equatable, Identifiable {
        var id: String
        /// "9:30 AM", "All day", or empty for a task with no time.
        var time = ""
        var title: String
        /// A second, quieter line: when it ends and where, or the task's folder.
        var detail = ""
        var colorHex: String
        var isTask = false
        var isDone = false
    }

    var date: Date
    /// All-day events first, then events and timed tasks by time.
    var schedule: [Line] = []
    /// Tasks for the day with no time: those still open, then those already done.
    var tasks: [Line] = []
    /// How many were left off each list to keep the page to one sheet.
    var hiddenSchedule = 0
    var hiddenTasks = 0

    var id: Date { date }
    var isEmpty: Bool { schedule.isEmpty && tasks.isEmpty }

    static func make(
        day: Date, events: [PlannerEvent], tasks: [PlannerTask],
        scheduleLimit: Int = .max, taskLimit: Int = .max,
        calendarColor: (String) -> String = { _ in "#0E9C8F" },
        folder: (String) -> (name: String, colorHex: String)? = { _ in nil },
        calendar: Calendar = .current
    ) -> PrintPlan {
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        let dayStart = calendar.startOfDay(for: day)

        var timed: [(start: Date, line: Line)] = []
        var allDay: [Line] = []
        for event in events {
            let title = event.title.isEmpty ? "Untitled" : event.title
            let color = calendarColor(event.calendarID)
            if event.isAllDay {
                allDay.append(Line(id: "event:\(event.id)", time: "All day", title: title, detail: event.location, colorHex: color))
            } else {
                // An event that began on an earlier day is shown from the start of this one.
                let detail = ["until \(time(event.end))", event.location].filter { !$0.isEmpty }.joined(separator: " · ")
                let start = max(event.start, dayStart)
                timed.append((start, Line(id: "event:\(event.id)", time: time(start), title: title, detail: detail, colorHex: color)))
            }
        }
        var untimed: [PlannerTask] = []
        for task in tasks {
            guard task.hasTime, let due = task.due else {
                untimed.append(task)
                continue
            }
            let place = folder(task.folderID)
            let detail = task.estimate.map { "about \(DayText.duration(minutes: $0))" } ?? ""
            timed.append((due, Line(
                id: "task:\(task.id)", time: time(due), title: task.title, detail: detail,
                colorHex: place?.colorHex ?? "#0E9C8F", isTask: true, isDone: task.isDone
            )))
        }
        let schedule = allDay + timed.sorted { ($0.start, $0.line.title) < ($1.start, $1.line.title) }.map(\.line)
        let list = (untimed.filter { !$0.isDone } + untimed.filter(\.isDone)).map { task in
            let place = folder(task.folderID)
            let extras = [task.priority == .high ? "High priority" : "", place?.name ?? ""].filter { !$0.isEmpty }
            return Line(
                id: "task:\(task.id)", title: task.title, detail: extras.joined(separator: " · "),
                colorHex: place?.colorHex ?? "#0E9C8F", isTask: true, isDone: task.isDone
            )
        }
        return PrintPlan(
            date: dayStart, schedule: Array(schedule.prefix(scheduleLimit)), tasks: Array(list.prefix(taskLimit)),
            hiddenSchedule: max(0, schedule.count - scheduleLimit), hiddenTasks: max(0, list.count - taskLimit)
        )
    }
}
