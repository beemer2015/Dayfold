import Foundation

/// What the desktop widgets show: today's events and tasks, as the app last saw them. The app
/// writes this small file whenever the day's plans change, and the widget extension reads it.
/// (The two run in separate sandboxes; this file, in a folder both are allowed to use, is how
/// they share. With a paid developer account this would become an App Group.)
struct WidgetSnapshot: Codable, Equatable {
    struct Event: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var colorHex: String
    }

    struct Item: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var due: Date?
        var hasTime: Bool
        var isOverdue: Bool
        var isDone: Bool
        var isImportant: Bool
        var colorHex: String
    }

    struct HabitItem: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var symbol: String
        var colorHex: String
        var isDone: Bool
        /// Days in a row, counting today once it is done.
        var streak: Int
    }

    /// The start of the day this describes. A widget showing another day's snapshot says so.
    var day: Date
    var events: [Event] = []
    var tasks: [Item] = []
    var habitsDone = 0
    var habitsTotal = 0
    /// The accent colour chosen in Settings (an `AccentChoice` name).
    var accent = "teal"
    /// Today's habits, for ticking off. Optional so a file from an older version still reads.
    var habits: [HabitItem]?
    /// The first few timed events of the days after this one, so "next up" has an answer once today's
    /// are over. Optional for the same reason.
    var later: [Event]?

    var openTasks: [Item] { tasks.filter { !$0.isDone } }
    var doneCount: Int { tasks.filter(\.isDone).count + habitsDone }
    var totalCount: Int { tasks.count + habitsTotal }

    static var folder: URL {
        // The real home folder: inside a sandbox NSHomeDirectory() is the app's own container.
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Dayfold Widget", isDirectory: true)
    }

    static var fileURL: URL { folder.appendingPathComponent("today.json") }

    static func load(from url: URL = fileURL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func write(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// Timed events that have not finished yet, today's and the following days', soonest first.
    func comingUp(after now: Date) -> [Event] {
        (events + (later ?? [])).filter { !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }
    }

    /// "now", "in 25 min", "in 2 hr 5 min", then the day once it is more than a day away.
    static func countdown(to date: Date, from now: Date, calendar: Calendar = .current) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        if minutes < 24 * 60 {
            return minutes % 60 == 0 ? "in \(minutes / 60) hr" : "in \(minutes / 60) hr \(minutes % 60) min"
        }
        if calendar.isDate(date, inSameDayAs: calendar.startOfDay(for: now).addingTimeInterval(36 * 3600)) { return "tomorrow" }
        return date.formatted(.dateTime.weekday(.wide))
    }

    /// Marks one habit done or not for the snapshot's day, keeping the count and its streak in step.
    /// Returns false if the habit isn't in this snapshot or already is.
    mutating func setHabitDone(_ isDone: Bool, habitID: String) -> Bool {
        guard var list = habits, let index = list.firstIndex(where: { $0.id == habitID }), list[index].isDone != isDone else {
            return false
        }
        list[index].isDone = isDone
        list[index].streak = max(0, list[index].streak + (isDone ? 1 : -1))
        habits = list
        habitsDone = list.filter(\.isDone).count
        return true
    }

    /// Marks one task done or not. Returns false if the task isn't in this snapshot or already is.
    mutating func setDone(_ isDone: Bool, taskID: String) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }), tasks[index].isDone != isDone else { return false }
        tasks[index].isDone = isDone
        return true
    }
}

/// A task ticked off in a widget. The widget cannot change the planner itself, so it leaves a note
/// of what was asked in the shared folder and the app carries it out.
struct WidgetToggle: Codable, Equatable {
    var taskID: String
    var isDone: Bool

    static var fileURL: URL { WidgetSnapshot.folder.appendingPathComponent("pending.json") }

    static func pending(at url: URL = fileURL) -> [WidgetToggle] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WidgetToggle].self, from: data)) ?? []
    }

    /// Adds a request to the list, replacing an earlier one for the same task.
    static func queue(_ toggle: WidgetToggle, at url: URL = fileURL) throws {
        var list = pending(at: url).filter { $0.taskID != toggle.taskID }
        list.append(toggle)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: url, options: .atomic)
    }

    static func clear(at url: URL = fileURL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// A habit ticked off in a widget, left for the app in the same way as a task.
struct WidgetHabitToggle: Codable, Equatable {
    var habitID: String
    var isDone: Bool
    /// The day it was ticked for, so one pressed just before midnight still counts for that day.
    var day: Date

    static var fileURL: URL { WidgetSnapshot.folder.appendingPathComponent("pending-habits.json") }

    static func pending(at url: URL = fileURL) -> [WidgetHabitToggle] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WidgetHabitToggle].self, from: data)) ?? []
    }

    /// Adds a request to the list, replacing an earlier one for the same habit and day.
    static func queue(_ toggle: WidgetHabitToggle, at url: URL = fileURL) throws {
        var list = pending(at: url).filter { $0.habitID != toggle.habitID || $0.day != toggle.day }
        list.append(toggle)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: url, options: .atomic)
    }

    static func clear(at url: URL = fileURL) {
        try? FileManager.default.removeItem(at: url)
    }
}
