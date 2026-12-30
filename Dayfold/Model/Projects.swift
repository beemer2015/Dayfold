import SwiftUI

/// Tasks worked through in phases, towards a day to finish by.
///
/// The tasks are ordinary ones, each in its own folder; with Apple Reminders they are reminders like any
/// other. What makes them a project (its phases, what has been started, what comes after what) has no
/// place there, so Dayfold keeps that itself.
struct Project: Identifiable, Codable, Hashable {
    /// One leg of the way, such as "Plan" or "Order": a column on the board.
    struct Phase: Identifiable, Codable, Hashable {
        var id = UUID()
        var name: String
        var colorHex: String

        var color: Color { Color(hex: colorHex) }
    }

    var id = UUID()
    var name: String
    /// The folder its new tasks go in.
    var folderID: String
    /// The day to finish by, as yyyy-MM-dd so that it is the same day in every time zone.
    var finishDay: String?
    var phases: [Phase] = []
    /// When it was put away as finished. nil while it is being worked on.
    var finishedAt: Date?

    /// What stands for a project wherever one is named.
    static let symbol = "square.stack.3d.up"

    var finish: Date? {
        get { finishDay.flatMap(Date.init(dayKey:)) }
        set { finishDay = newValue?.dayKey }
    }

    func phase(_ id: UUID?) -> Phase? { phases.first { $0.id == id } }
}

/// A task's place in a project, with what a project needs to know about it.
struct ProjectPlace: Codable, Hashable {
    var projectID: UUID
    var phaseID: UUID
    /// Work on it has begun.
    var isStarted = false
    /// A point to reach rather than work to do: it has one day, and shows as a diamond.
    var isMilestone = false
    /// The first day of work, as yyyy-MM-dd. The last is the day the task is due.
    var startDay: String?
    /// The task that has to be finished before this one.
    var after: String?
    /// Counts up as tasks are added, to keep those without a date in the order they came.
    var order = 0

    var start: Date? {
        get { startDay.flatMap(Date.init(dayKey:)) }
        set { startDay = newValue?.dayKey }
    }
}

extension PlannerTask {
    var isMilestone: Bool { place?.isMilestone == true }
    /// Begun but not finished.
    var isInProgress: Bool { !isDone && place?.isStarted == true }
    /// Whether it can take more than one day. A milestone is a single day, and so is each round of a
    /// task that repeats. Without a due date there is no last day to count from.
    var canHaveStartDay: Bool { due != nil && repeatRule == nil && !isMilestone }

    /// Not finished, and its last day has gone by.
    var isLate: Bool { !isDone && (due ?? .distantFuture) < Date().startOfDay }

    /// The days the task takes: from its start day to the day it is due, or that day alone. A start
    /// later than the due date, which can move without it, counts for nothing.
    var workDays: ClosedRange<Date>? {
        guard let end = due?.startOfDay else { return nil }
        return min(canHaveStartDay ? place?.start ?? end : end, end)...end
    }

    /// Call this before the due date moves to another day. Work that has not begun moves along with it,
    /// to take as many days as before. Once begun it keeps its first day, and takes longer or shorter.
    mutating func shiftStart(forDueOn day: Date) {
        guard let start = place?.start, place?.isStarted == false, let due else { return }
        let moved = Calendar.current.dateComponents([.day], from: due.startOfDay, to: day.startOfDay).day ?? 0
        place?.start = start.addingDays(moved)
    }

    /// Gives the task other days. The last of them becomes its due date, which keeps its time of day.
    mutating func setWorkDays(_ days: ClosedRange<Date>) {
        due = hasTime ? due?.movedToDay(days.upperBound) : days.upperBound.startOfDay
        place?.start = days.lowerBound < days.upperBound.startOfDay ? days.lowerBound : nil
    }
}

/// One phase of a project with its tasks, in the order they come.
struct PhaseOutline: Identifiable, Equatable {
    let phase: Project.Phase
    let tasks: [PlannerTask]

    var id: UUID { phase.id }
    var done: Int { tasks.filter(\.isDone).count }
    var share: Double { tasks.isEmpty ? 0 : Double(done) / Double(tasks.count) }

    /// From the first day of its first task to the last day of its last.
    var days: ClosedRange<Date>? { tasks.span }
}

extension Sequence where Element == PlannerTask {
    /// From the earliest first day among the tasks to the latest last day. nil when none has a date.
    var span: ClosedRange<Date>? {
        let days = compactMap(\.workDays)
        guard let first = days.map(\.lowerBound).min(), let last = days.map(\.upperBound).max() else { return nil }
        return first...last
    }
}

extension Project {
    /// The project's phases with their tasks. Tasks come in the order of their days; those without one
    /// follow, in the order they were added. One whose phase is gone shows in the first.
    func outline(of tasks: [PlannerTask]) -> [PhaseOutline] {
        let mine = tasks.filter { $0.place?.projectID == id }
        return phases.map { phase in
            PhaseOutline(phase: phase, tasks: Self.inOrder(mine.filter { self.phase(of: $0)?.id == phase.id }))
        }
    }

    /// The phase a task of this project is in.
    func phase(of task: PlannerTask) -> Phase? { phase(task.place?.phaseID) ?? phases.first }

    static func inOrder(_ tasks: [PlannerTask]) -> [PlannerTask] {
        tasks.sorted { a, b in
            switch (a.workDays, b.workDays) {
            case let (x?, y?) where x != y:
                return x.lowerBound != y.lowerBound ? x.lowerBound < y.lowerBound : x.upperBound < y.upperBound
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            let first = a.place?.order ?? 0, second = b.place?.order ?? 0
            return first != second ? first < second : a.id < b.id
        }
    }

    /// The tasks that may come before the given one: not itself, nor any that already waits for it, however
    /// far down the line, or the two would wait for each other.
    static func possiblePredecessors(of task: PlannerTask, among tasks: [PlannerTask]) -> [PlannerTask] {
        var waiting: Set<String> = [task.id]
        var found = true
        while found {
            let more = tasks.filter { !waiting.contains($0.id) && $0.place?.after.map(waiting.contains) == true }
            waiting.formUnion(more.map(\.id))
            found = !more.isEmpty
        }
        return tasks.filter { !waiting.contains($0.id) }
    }

    /// "17 days left", "today", "3 days over". nil without a day to finish by.
    func countdown(now: Date = Date()) -> String? {
        guard let finish else { return nil }
        let days = Calendar.current.dateComponents([.day], from: now.startOfDay, to: finish).day ?? 0
        switch days {
        case 0: return "today"
        case 1: return "1 day left"
        case 2...: return "\(days) days left"
        case -1: return "1 day over"
        default: return "\(-days) days over"
        }
    }

    /// Ready to be kept: names without stray spaces, and at least one phase. A phase left without a name
    /// goes back to the one it had, or, if it is new, is dropped.
    func tidied(from old: Project? = nil) -> Project {
        var project = self
        project.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        project.phases = phases.compactMap { phase in
            var phase = phase
            phase.name = phase.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if phase.name.isEmpty {
                guard let before = old?.phase(phase.id) else { return nil }
                phase.name = before.name
            }
            return phase
        }
        if project.phases.isEmpty { project.phases = [Phase(name: "Tasks", colorHex: Self.phaseHexes[0])] }
        return project
    }

    /// Where the tasks of a phase go once it has been taken out: to the nearest one before it that is
    /// still there, or else the first.
    func phase(replacing id: UUID, of old: Project) -> Phase? {
        let earlier = old.phases.prefix { $0.id != id }
        return earlier.reversed().lazy.compactMap { phase($0.id) }.first ?? phases.first
    }

    /// The colours phases are given in turn, far enough apart to tell neighbouring columns by.
    static let phaseHexes = ["#0091FF", "#6E56CF", "#F76B15", "#30A46C", "#D6409F", "#E2A610", "#0E9C8F", "#E5484D"]

    /// A colour none of the phases has yet, if there is one left.
    var nextPhaseHex: String {
        Self.phaseHexes.first { hex in !phases.contains { $0.colorHex == hex } } ?? Self.phaseHexes[phases.count % Self.phaseHexes.count]
    }
}

/// Which days a roadmap covers, and how wide each is drawn.
struct RoadmapScale: Equatable {
    let first: Date
    let count: Int
    let dayWidth: CGFloat

    /// From a little before the project's first day, or today, to a little after its last, and at least
    /// as many days as fill the room.
    init(days: ClosedRange<Date>?, finish: Date?, today: Date, room: CGFloat) {
        let today = today.startOfDay
        let last = max(days?.upperBound ?? today, finish ?? today, today)
        first = min(days?.lowerBound ?? today, today).addingDays(-1)
        let needed = Self.days(from: first, to: last) + 2
        dayWidth = min(34, max(22, room / CGFloat(needed)))
        count = max(needed, Int((room / dayWidth).rounded(.up)))
    }

    private static func days(from: Date, to: Date) -> Int {
        Calendar.current.dateComponents([.day], from: from.startOfDay, to: to.startOfDay).day ?? 0
    }

    var width: CGFloat { CGFloat(count) * dayWidth }
    func date(_ index: Int) -> Date { first.addingDays(index) }
    /// Where a day begins.
    func x(_ day: Date) -> CGFloat { CGFloat(Self.days(from: first, to: day)) * dayWidth }
    func width(_ span: ClosedRange<Date>) -> CGFloat { x(span.upperBound) - x(span.lowerBound) + dayWidth }
    /// How many days a bar has been dragged.
    func days(_ distance: CGFloat) -> Int { Int((distance / dayWidth).rounded()) }
}

/// What is dragged of a bar on the roadmap: all of it, or one of its ends.
enum BarPart {
    case whole, first, last

    /// The days a bar covers once it is dragged by so many days. An end can meet the other one but not pass it.
    func dragged(_ days: ClosedRange<Date>, by count: Int) -> ClosedRange<Date> {
        switch self {
        case .whole: days.lowerBound.addingDays(count)...days.upperBound.addingDays(count)
        case .first: min(days.lowerBound.addingDays(count), days.upperBound)...days.upperBound
        case .last: days.lowerBound...max(days.upperBound.addingDays(count), days.lowerBound)
        }
    }
}

extension Date {
    /// The start of the day a key such as 2027-01-15 stands for (see `dayKey`).
    init?(dayKey: String) {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        self = date.startOfDay
    }
}

extension DayText {
    /// "Jan 3".
    static func short(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }

    /// "Jan 1 – Jan 3", or "Jan 1" for a single day.
    static func days(_ span: ClosedRange<Date>) -> String {
        span.lowerBound.isSameDay(as: span.upperBound)
            ? short(span.upperBound) : "\(short(span.lowerBound)) – \(short(span.upperBound))"
    }
}
