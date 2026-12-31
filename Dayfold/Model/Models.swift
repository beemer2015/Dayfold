import SwiftUI

enum Priority: Int, Codable, CaseIterable, Identifiable, Comparable {
    case none = 0, low, medium, high

    var id: Int { rawValue }

    static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .none: "None"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }

    var color: Color {
        switch self {
        case .none: .secondary
        case .low: .blue
        case .medium: .orange
        case .high: .red
        }
    }
}

struct Subtask: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var isDone = false
}

struct PlannerTask: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var notes = ""
    /// Start of day when `hasTime` is false, otherwise the exact moment.
    var due: Date?
    var hasTime = false
    var isDone = false
    var completedAt: Date?
    var priority: Priority = .none
    var folderID: String
    var tags: [String] = []
    var subtasks: [Subtask] = []
    /// How often the task comes round again once ticked off. nil for a one-off; needs a due date.
    var repeatRule: RepeatRule?
    /// How long the task is expected to take, in minutes. nil when no one has said.
    var estimate: Int?
    /// How many minutes before its due time the task alerts. nil alerts at the time itself. Only used
    /// for a task with a time.
    var alertBefore: Int?
    /// Its place in a project. nil for a task on its own. Optional so older files still load.
    var place: ProjectPlace?

    /// The lengths offered when choosing an estimate.
    static let estimateChoices = [15, 30, 45, 60, 90, 120, 180, 240]
    /// How early an alert can come, in minutes.
    static let alertChoices = [5, 10, 15, 30, 60, 120, 1_440]

    /// When the task's alert goes off: nil for a task without a time.
    var alertDate: Date? {
        guard hasTime, let due else { return nil }
        return due.addingTimeInterval(Double(-(alertBefore ?? 0) * 60))
    }

    /// Moves the task to another day. One at 5 PM stays at 5 PM; without a day it has no time either.
    mutating func move(to day: Date?) {
        if let day { shiftStart(forDueOn: day) }
        if let day, let due, hasTime {
            self.due = due.movedToDay(day)
        } else {
            due = day?.startOfDay
            hasTime = false
        }
    }

    /// For a repeating task that has come round again: nothing of the new round is done yet.
    mutating func startAfresh() {
        for index in subtasks.indices { subtasks[index].isDone = false }
        place?.isStarted = false
    }

    /// "At the time", "15 minutes before", "1 hour before", "1 day before".
    static func alertLabel(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "At the time" }
        if minutes % 1_440 == 0 { return minutes == 1_440 ? "1 day before" : "\(minutes / 1_440) days before" }
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour before" : "\(minutes / 60) hours before" }
        return minutes == 1 ? "1 minute before" : "\(minutes) minutes before"
    }
    /// The room a task is given on the calendar when it has no estimate.
    static let defaultMinutes = 30

    /// Fraction of subtasks ticked off, or nil when there are none.
    var subtaskProgress: Double? {
        guard !subtasks.isEmpty else { return nil }
        return Double(subtasks.filter(\.isDone).count) / Double(subtasks.count)
    }
}

/// A task list. In Apple mode this is a Reminders list.
struct Folder: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var colorHex: String

    var color: Color { Color(hex: colorHex) }
}

struct PlannerCalendar: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var colorHex: String
    var isWritable = true

    var color: Color { Color(hex: colorHex) }
}

struct PlannerEvent: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    var calendarID: String
    var location = ""
    var notes = ""
    /// EventKit identifier and the occurrence it was read from (Apple mode only).
    /// For one occurrence of a repeating event: the series it belongs to and when this occurrence was
    /// due to start. In Apple mode `sourceID` is the EventKit identifier.
    var sourceID: String?
    var occurrenceStart: Date?
    /// How often the event repeats. nil for a one-off.
    var repeatRule: RepeatRule?
    /// The last moment an occurrence may begin, for a series that was cut short (This Mac only).
    var repeatUntil: Date?
    /// Occurrences removed or moved out of the series (This Mac only).
    var skipped: [Date]?

    var isRepeating: Bool { repeatRule != nil }
}

struct Note: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    /// The note's text as Markdown. For a rich note this is a rendering of `rich`, and assigning it
    /// rebuilds `rich` from the new text, so code that only knows Markdown cannot leave the two out of step.
    var body = "" {
        didSet { if rich != nil, body != oldValue { rich = RichDocument(markdown: body) } }
    }
    var icon = "📝"
    var tags: [String] = []
    var isFavorite = false
    var createdAt = Date()
    var updatedAt = Date()
    /// Formatted content. nil for a Markdown note, whose text is `body`; for a rich note `body` holds a
    /// Markdown rendering of this. Change it with `setRich`, never directly. Optional so files saved
    /// before rich text existed still load.
    var rich: RichDocument?
    /// Voice recordings attached to the note. Optional so older files still load.
    var recordings: [NoteRecording]?
    /// For a note copied in from Apple Notes: that note's identifier there, so it isn't imported twice.
    var importedFrom: String?
}

struct Habit: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var symbol = "checkmark.seal"
    var colorHex = "#0E9C8F"
    /// Day keys (yyyy-MM-dd) on which the habit was done.
    var completions: Set<String> = []

    var color: Color { Color(hex: colorHex) }

    func isDone(on day: Date) -> Bool { completions.contains(day.dayKey) }

    /// Consecutive days done, counting back from today (or yesterday if today is still open).
    func streak(asOf now: Date = Date()) -> Int {
        var day = now.startOfDay
        if !completions.contains(day.dayKey) { day = day.addingDays(-1) }
        var count = 0
        while completions.contains(day.dayKey) {
            count += 1
            day = day.addingDays(-1)
        }
        return count
    }
}

/// A stretch of focused work on a task, kept for the weekly review.
struct FocusSession: Identifiable, Codable, Hashable {
    var id = UUID()
    /// The task worked on. Its title is kept too, so the record still reads well if the task goes.
    var taskID: String?
    var title: String
    var start: Date
    /// Minutes actually spent, which is less than planned when the session was stopped early.
    var minutes: Int
}

enum Palette {
    static let hexes = ["#E5484D", "#F76B15", "#E2A610", "#30A46C", "#0E9C8F", "#0091FF", "#6E56CF", "#D6409F", "#8D8D8D"]
    static let habitSymbols = ["checkmark.seal", "book", "figure.walk", "drop", "bed.double", "dumbbell", "leaf", "pencil.and.scribble", "music.note", "fork.knife"]
    static let noteIcons = ["📝", "💡", "📌", "📚", "🏠", "💼", "✈️", "🍳", "🎯", "🧠", "🌱", "🎵"]
}

extension Color {
    init(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: text).scanHexInt64(&value)
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
