import Foundation

// Everything in this file is plain logic: no FoundationModels, no SwiftUI, no disk.
// It is what the unit tests exercise.

/// A value copy of what the assistant may read, taken on the main actor and handed to pure functions.
struct PlannerSnapshot: Sendable {
    var events: [PlannerEvent] = []
    var tasks: [PlannerTask] = []
    var folders: [Folder] = []
    var calendars: [PlannerCalendar] = []
    var notes: [Note] = []
    var habits: [Habit] = []
    var hiddenCalendarIDs: Set<String> = []
    var defaultFolderID = ""
    var defaultCalendarID = ""
}

extension PlannerStore {
    var assistantSnapshot: PlannerSnapshot {
        PlannerSnapshot(
            events: events, tasks: tasks, folders: folders, calendars: calendars, notes: notes, habits: habits,
            hiddenCalendarIDs: hiddenCalendarIDs, defaultFolderID: defaultFolderID, defaultCalendarID: defaultCalendarID
        )
    }
}

// MARK: - Dates

enum AssistantDates {
    /// A day named for a person rather than the model: "tomorrow", "Friday", "Fri, Dec 12".
    static func friendlyDay(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
        switch distance {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        default:
            var style = distance > 1 && distance < 7
                ? Date.FormatStyle.dateTime.weekday(.wide)
                : Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            return day.formatted(style)
        }
    }

    /// "2026-12-04", "2026-12-04T13:00", "today", "tomorrow", "friday", "next fri", "12 dec" → start of that day.
    static func day(_ text: String, now: Date, calendar: Calendar = .current) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let head = String(trimmed.prefix(10))
        let parts = head.split(separator: "-").map { Int($0) }
        if head.count == 10, parts.count == 3, let year = parts[0], let month = parts[1], let dayNumber = parts[2] {
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = dayNumber
            guard let date = calendar.date(from: components) else { return nil }
            // Reject impossible dates such as 2026-02-31, which Calendar would roll forward.
            let back = calendar.dateComponents([.year, .month, .day], from: date)
            guard back.year == year, back.month == month, back.day == dayNumber else { return nil }
            return calendar.startOfDay(for: date)
        }
        let today = calendar.startOfDay(for: now)
        switch trimmed {
        case "today", "tonight", "now": return today
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
        case "yesterday": return calendar.date(byAdding: .day, value: -1, to: today)
        default: break
        }
        var parser = QuickParser()
        parser.calendar = calendar
        return parser.parse(trimmed, now: now).day
    }

    static func isISODay(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        return text.count == 10 && parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// "13:00", "9:30", "1pm", "1:30 PM", "13" → minutes after midnight.
    static func minutes(_ text: String) -> Int? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        if value == "noon" { return 12 * 60 }
        if value == "midnight" { return 0 }
        var meridiem: String?
        for suffix in ["am", "pm", "a.m.", "p.m."] where value.hasSuffix(suffix) {
            meridiem = String(suffix.prefix(1))
            value = String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        // Tolerate "13:00:00" and "2026-12-04T13:00".
        if let t = value.firstIndex(of: "t") { value = String(value[value.index(after: t)...]) }
        let pieces = value.split(separator: ":").map(String.init)
        guard let first = pieces.first, var hour = Int(first), pieces.count <= 3 else { return nil }
        let minute = pieces.count > 1 ? Int(pieces[1]) : 0
        guard let minute, (0...59).contains(minute) else { return nil }
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "p", hour < 12 { hour += 12 }
            if meridiem == "a", hour == 12 { hour = 0 }
        }
        guard (0...23).contains(hour) else { return nil }
        return hour * 60 + minute
    }

    /// yyyy-MM-dd in the given calendar.
    static func iso(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// HH:mm, 24-hour.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// "Fri 2026-12-04": the weekday is spelled out so a small model never has to work it out.
    static func label(_ date: Date, calendar: Calendar = .current) -> String {
        let weekday = calendar.component(.weekday, from: date)
        return "\(weekdays[(weekday - 1) % 7]) \(iso(date, calendar: calendar))"
    }

    static func daysBetween(_ from: Date, _ to: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }
}

// MARK: - Finding the task a model means

/// The model names tasks by words from their titles ("landlord", "dry cleaning"). Real IDs never go
/// to the model: they are long UUIDs or EventKit identifiers, costly in tokens and easy to garble.
enum TaskMatcher {
    enum Match: Equatable {
        case one(PlannerTask)
        case none
        case ambiguous([PlannerTask])
    }

    private static let fillerWords: Set<String> = ["the", "task", "tasks", "todo", "and", "for", "with", "that", "one", "about"]
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Looks among open tasks: an exact title, then a title containing the text, then a title
    /// containing every significant word of the text.
    static func find(_ text: String, in tasks: [PlannerTask]) -> Match {
        let wanted = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’.")))
        guard !wanted.isEmpty else { return .none }
        let open = tasks.filter { !$0.isDone }
        if let exact = open.first(where: { $0.title.compare(wanted, options: options) == .orderedSame }) { return .one(exact) }
        let containing = open.filter { $0.title.range(of: wanted, options: options) != nil }
        if containing.count == 1 { return .one(containing[0]) }
        if containing.count > 1 { return .ambiguous(containing) }
        let words = wanted.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() }
            .filter { $0.count >= 3 && !fillerWords.contains($0) }
        guard !words.isEmpty else { return .none }
        let byWords = open.filter { task in words.allSatisfy { task.title.range(of: $0, options: options) != nil } }
        if byWords.count == 1 { return .one(byWords[0]) }
        return byWords.isEmpty ? .none : .ambiguous(byWords)
    }
}

// MARK: - Read tools: compact text

enum AssistantSummaries {
    /// Hard ceiling on any tool result, in characters. Measured on macOS 27.2: an oversized tool result
    /// fails the whole request with a non-public error type, so every result goes through `clip`.
    static let maxCharacters = 2_400
    static let maxLinesPerSection = 12

    static func clip(_ text: String, limit: Int = maxCharacters) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n… (cut short; ask for a narrower range)"
    }

    /// "- Book train tickets, 17:00 (medium priority)" or, with `showDue`, "(due Mon 2026-11-30, high priority, Home)".
    private static func taskLine(_ task: PlannerTask, calendar: Calendar, showDue: Bool, folders: [Folder]) -> String {
        var line = "- \(task.title)"
        var details: [String] = []
        if let due = task.due {
            if showDue {
                details.append("due \(AssistantDates.label(due, calendar: calendar))" + (task.hasTime ? " \(AssistantDates.clock(due, calendar: calendar))" : ""))
            } else if task.hasTime {
                line += ", \(AssistantDates.clock(due, calendar: calendar))"
            }
        }
        if task.priority != .none { details.append("\(task.priority.label.lowercased()) priority") }
        if showDue, let folder = folders.first(where: { $0.id == task.folderID }) { details.append(folder.name) }
        return details.isEmpty ? line : line + " (\(details.joined(separator: ", ")))"
    }

    private static func eventLine(_ event: PlannerEvent, calendar: Calendar) -> String {
        var line = event.isAllDay
            ? "- all day \(event.title)"
            : "- \(AssistantDates.clock(event.start, calendar: calendar))-\(AssistantDates.clock(event.end, calendar: calendar)) \(event.title)"
        if !event.location.isEmpty { line += " (\(event.location))" }
        return line
    }

    private static func capped(_ lines: [String]) -> [String] {
        guard lines.count > maxLinesPerSection else { return lines }
        return Array(lines.prefix(maxLinesPerSection)) + ["- … and \(lines.count - maxLinesPerSection) more"]
    }

    /// Events and open tasks for `days` days starting at `start`. Overdue tasks are listed once, under today.
    static func agenda(from start: Date, days: Int, snapshot: PlannerSnapshot, now: Date, calendar: Calendar = .current) -> String {
        let count = min(max(days, 1), 14)
        let today = calendar.startOfDay(for: now)
        var blocks: [String] = []
        for offset in 0..<count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: start)),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let events = snapshot.events
                .filter { $0.start < next && $0.end > day && !snapshot.hiddenCalendarIDs.contains($0.calendarID) }
                .sorted { a, b in
                    if a.isAllDay != b.isAllDay { return a.isAllDay }
                    return a.start != b.start ? a.start < b.start : a.title < b.title
                }
            let due = TaskGrouping.sorted(snapshot.tasks.filter { task in
                guard !task.isDone, let date = task.due else { return false }
                return date >= day && date < next
            })
            let doneCount = snapshot.tasks.filter { task in
                guard task.isDone, let date = task.due else { return false }
                return date >= day && date < next
            }.count
            let overdue = day == today
                ? TaskGrouping.sorted(snapshot.tasks.filter { !$0.isDone && ($0.due ?? .distantFuture) < today })
                : []

            var header = AssistantDates.label(day, calendar: calendar)
            if day == today { header += " (today)" }
            if AssistantDates.daysBetween(today, day, calendar: calendar) == 1 { header += " (tomorrow)" }
            var lines = [header]
            if events.isEmpty, due.isEmpty, overdue.isEmpty {
                lines.append(doneCount > 0 ? "Nothing left (\(doneCount) task\(doneCount == 1 ? "" : "s") already done)." : "Nothing scheduled.")
            } else {
                if !events.isEmpty {
                    lines.append("Events:")
                    lines += capped(events.map { eventLine($0, calendar: calendar) })
                }
                if !due.isEmpty {
                    lines.append("Tasks due:")
                    lines += capped(due.map { taskLine($0, calendar: calendar, showDue: false, folders: snapshot.folders) })
                }
                if !overdue.isEmpty {
                    lines.append("Overdue tasks:")
                    lines += capped(overdue.map { taskLine($0, calendar: calendar, showDue: true, folders: snapshot.folders) })
                }
            }
            blocks.append(lines.joined(separator: "\n"))
        }
        return clip(blocks.joined(separator: "\n\n"))
    }

    enum TaskFilter: String, CaseIterable, Sendable {
        case overdue, today, upcoming, undated, all
    }

    /// Open tasks matching a filter. `upcoming` is tomorrow through the next 7 days.
    static func tasks(_ filter: TaskFilter, snapshot: PlannerSnapshot, now: Date, calendar: Calendar = .current) -> String {
        let matching = selectTasks(filter, in: snapshot.tasks, now: now, calendar: calendar)
        guard !matching.isEmpty else {
            switch filter {
            case .overdue: return "No overdue tasks."
            case .today: return "No open tasks due today."
            case .upcoming: return "No open tasks due in the next 7 days."
            case .undated: return "No open tasks without a date."
            case .all: return "No open tasks."
            }
        }
        let limit = 20
        var lines = ["\(matching.count) \(filter == .all ? "open" : filter.rawValue) task\(matching.count == 1 ? "" : "s"):"]
        lines += matching.prefix(limit).map { taskLine($0, calendar: calendar, showDue: true, folders: snapshot.folders) }
        if matching.count > limit { lines.append("- … and \(matching.count - limit) more") }
        return clip(lines.joined(separator: "\n"))
    }

    static func selectTasks(_ filter: TaskFilter, in tasks: [PlannerTask], now: Date, calendar: Calendar = .current) -> [PlannerTask] {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let weekEnd = calendar.date(byAdding: .day, value: 8, to: today) ?? today
        let open = tasks.filter { !$0.isDone }
        let chosen: [PlannerTask]
        switch filter {
        case .overdue: chosen = open.filter { ($0.due ?? .distantFuture) < today }
        case .today: chosen = open.filter { $0.due.map { $0 >= today && $0 < tomorrow } ?? false }
        case .upcoming: chosen = open.filter { $0.due.map { $0 >= tomorrow && $0 < weekEnd } ?? false }
        case .undated: chosen = open.filter { $0.due == nil }
        case .all: chosen = open
        }
        return TaskGrouping.sorted(chosen)
    }

    static func habits(snapshot: PlannerSnapshot, now: Date) -> String {
        guard !snapshot.habits.isEmpty else { return "No habits are being tracked." }
        let lines = snapshot.habits.prefix(15).map { habit -> String in
            let streak = habit.streak(asOf: now)
            return "- \(habit.name): \(habit.isDone(on: now) ? "done today" : "not done today"), streak \(streak) day\(streak == 1 ? "" : "s")"
        }
        return clip((["Habits:"] + lines).joined(separator: "\n"))
    }

    /// Up to three notes whose title, tags or text contain the query, each with a short excerpt.
    /// `Note.searchText` (from the rich-text work) is the plain text of a rich note and the Markdown of a
    /// Markdown note, so excerpts carry no formatting marks such as <mark>.
    static func notes(matching query: String, snapshot: PlannerSnapshot, calendar: Calendar = .current) -> String {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let recent = snapshot.notes.sorted { $0.updatedAt > $1.updatedAt }
        guard !recent.isEmpty else { return "There are no notes." }
        guard !wanted.isEmpty else {
            return "Most recent notes: " + recent.prefix(5).map { "“\($0.title)”" }.joined(separator: ", ")
        }
        // Try the whole phrase, then fall back to any single word of three letters or more.
        func hits(_ needle: String) -> [(Note, Int)] {
            recent.compactMap { note in
                if note.title.range(of: needle, options: options) != nil { return (note, 0) }
                if note.tags.contains(where: { $0.range(of: needle, options: options) != nil }) { return (note, 1) }
                if note.searchText.range(of: needle, options: options) != nil { return (note, 2) }
                return nil
            }
        }
        var found = hits(wanted)
        var needle = wanted
        if found.isEmpty {
            for word in wanted.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) where word.count >= 3 {
                found = hits(word)
                if !found.isEmpty { needle = word; break }
            }
        }
        guard !found.isEmpty else { return "No notes mention “\(wanted)”. Notes are separate from tasks; for a task use listTasks." }
        let lines = found.sorted { $0.1 < $1.1 }.prefix(3).map { note, _ in
            "- “\(note.title)” (updated \(AssistantDates.iso(note.updatedAt, calendar: calendar))): \(excerpt(of: note.searchText, around: needle))"
        }
        var result = lines.joined(separator: "\n")
        if found.count > 3 { result += "\n- … and \(found.count - 3) more notes" }
        return clip(result)
    }

    static func excerpt(of body: String, around needle: String, radius: Int = 110) -> String {
        let flat = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " / ")
        guard !flat.isEmpty else { return "(empty)" }
        guard let range = flat.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return flat.count > radius * 2 ? String(flat.prefix(radius * 2)) + "…" : flat
        }
        let lower = flat.index(range.lowerBound, offsetBy: -radius, limitedBy: flat.startIndex) ?? flat.startIndex
        let upper = flat.index(range.upperBound, offsetBy: radius, limitedBy: flat.endIndex) ?? flat.endIndex
        return (lower > flat.startIndex ? "…" : "") + String(flat[lower..<upper]) + (upper < flat.endIndex ? "…" : "")
    }
}

// MARK: - Proposed changes

/// One change the assistant would like to make. Nothing here touches the store.
enum ProposedChange: Equatable, Sendable {
    case createTask(title: String, due: Date?, hasTime: Bool, priority: Priority, folderID: String)
    case createEvent(title: String, start: Date, end: Date, isAllDay: Bool, calendarID: String, location: String)
    case rescheduleTask(id: String, title: String, from: Date?, to: Date, hasTime: Bool)
    case completeTask(id: String, title: String)

    var symbol: String {
        switch self {
        case .createTask: "plus.circle"
        case .createEvent: "calendar.badge.plus"
        case .rescheduleTask: "calendar.badge.clock"
        case .completeTask: "checkmark.circle"
        }
    }

    /// The line shown on the card, in the app's usual date wording ("Tomorrow", "Friday 13:00").
    func cardText(now: Date = Date()) -> String {
        switch self {
        case .createTask(let title, let due, let hasTime, let priority, _):
            var text = title
            if let due { text += " · \(DayText.relative(due, now: now))" + (hasTime ? " \(DayText.time(due))" : "") }
            if priority != .none { text += " · \(priority.label) priority" }
            return text
        case .createEvent(let title, let start, let end, let isAllDay, _, let location):
            var text = "\(title) · \(DayText.relative(start, now: now))"
            text += isAllDay ? " · all day" : " \(DayText.timeRange(start, end))"
            if !location.isEmpty { text += " · \(location)" }
            return text
        case .rescheduleTask(_, let title, let from, let to, let hasTime):
            let old = from.map { DayText.relative($0, now: now) } ?? "no date"
            return "\(title) · \(old) → \(DayText.relative(to, now: now))" + (hasTime ? " \(DayText.time(to))" : "")
        case .completeTask(_, let title):
            return title
        }
    }
}

struct AssistantProposal: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case pending, applied, dismissed
        case failed(String)
    }

    var id = UUID()
    /// "New task", "Move 3 tasks to Wed 2026-12-02", …
    var title: String
    var changes: [ProposedChange]
    var status: Status = .pending
}

/// Turns the loosely typed arguments a model produces into a proposal, or a sentence telling the
/// model what was wrong so it can try again. Never throws: a throwing tool aborts the whole reply.
enum ProposalBuilder {
    enum Outcome: Equatable, Sendable {
        case proposal(AssistantProposal)
        case problem(String)
    }

    /// Dates this far in the past are almost always a model slip (wrong year), not a real request.
    static let oldestAcceptedDayOffset = -31

    /// Reads the model's date, preferring the single day named in the user's own message when the two disagree.
    private static func checkedDay(_ text: String, userText: String?, now: Date, calendar: Calendar) -> (Date?, String?) {
        let spoken = spokenDay(in: userText, now: now, calendar: calendar)
        guard let day = spoken ?? AssistantDates.day(text, now: now, calendar: calendar) else {
            return (nil, "“\(text)” is not a date I understand. Use today, tomorrow, a weekday name or YYYY-MM-DD; today is \(AssistantDates.iso(now, calendar: calendar)).")
        }
        if AssistantDates.daysBetween(now, day, calendar: calendar) < oldestAcceptedDayOffset {
            return (nil, "\(AssistantDates.iso(day, calendar: calendar)) is long past. Today is \(AssistantDates.iso(now, calendar: calendar)); use a current date.")
        }
        return (day, nil)
    }

    private static func isBlank(_ text: String?) -> Bool {
        let value = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value.isEmpty || ["none", "null", "nil", "n/a", "-"].contains(value)
    }

    /// The model is told to send 24-hour times but often turns "lunch at 1" into 01:00. When the user's
    /// own words, read by QuickParser (which treats a bare 1–6 as afternoon), give the same clock time
    /// twelve hours later, trust the user's words.
    static func correctedMinutes(_ minutes: Int, userText: String?, now: Date, calendar: Calendar) -> Int {
        guard let userText, minutes < 12 * 60 else { return minutes }
        var parser = QuickParser()
        parser.calendar = calendar
        guard let spoken = parser.parse(userText, now: now).minutes, spoken == minutes + 12 * 60 else { return minutes }
        return spoken
    }

    private static let dateWords: Set<String> = [
        "today", "tonight", "tomorrow", "yesterday",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mon", "tue", "tues", "wed", "weds", "thu", "thur", "thurs", "fri", "sat", "sun",
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
        "week", "month", "days",
    ]

    /// The day the user's own message names, but only when it names exactly one. Small models slip on
    /// weekday arithmetic ("by Thursday" came back as Friday's date in testing); QuickParser does not.
    static func spokenDay(in userText: String?, now: Date, calendar: Calendar) -> Date? {
        guard let userText else { return nil }
        let words = userText.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).map(String.init)
        let mentions = words.filter { dateWords.contains($0) || AssistantDates.isISODay($0) }.count
        guard mentions == 1 else { return nil }
        var parser = QuickParser()
        parser.calendar = calendar
        return parser.parse(userText, now: now).day
    }

    /// Trims, drops wrapping quotes and capitalises the first letter ("buy milk" → "Buy milk").
    static func tidyTitle(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    private static let priorityCues = ["priority", "urgent", "important", "critical", "asap", "!"]

    /// The model sometimes fills in a priority nobody asked for ("water the plants" came back as
    /// medium). Keep one only when the user's own message mentions priority or urgency.
    static func statedPriority(_ text: String?, userText: String?) -> Priority {
        let wanted = priority(text)
        guard wanted != .none, let userText else { return wanted }
        let lowered = userText.lowercased()
        return priorityCues.contains(where: { lowered.contains($0) }) ? wanted : .none
    }

    static func priority(_ text: String?) -> Priority {
        switch (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "high", "urgent", "!!!": .high
        case "medium", "med", "normal", "!!": .medium
        case "low", "!": .low
        default: .none
        }
    }

    static func createTask(
        title: String, dueDate: String?, dueTime: String?, priority: String?, folder: String?,
        userText: String? = nil, snapshot: PlannerSnapshot, now: Date, calendar: Calendar = .current
    ) -> Outcome {
        let name = tidyTitle(title)
        guard !name.isEmpty else { return .problem("The task needs a title.") }
        var due: Date?
        var hasTime = false
        if !isBlank(dueDate), let dueDate {
            let (day, problem) = checkedDay(dueDate, userText: userText, now: now, calendar: calendar)
            guard let day else { return .problem(problem ?? "Bad date.") }
            due = day
            // A time embedded in the date ("2026-12-04T13:00") counts too.
            let timeText = isBlank(dueTime) ? (dueDate.lowercased().contains("t") && dueDate.contains(":") ? dueDate : nil) : dueTime
            if let timeText, let parsed = AssistantDates.minutes(timeText) {
                let minutes = correctedMinutes(parsed, userText: userText, now: now, calendar: calendar)
                due = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
                hasTime = true
            }
        }
        let wantedFolder = (folder ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let folderID = snapshot.folders.first { $0.name.compare(wantedFolder, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.id
            ?? snapshot.defaultFolderID
        let change = ProposedChange.createTask(title: name, due: due, hasTime: hasTime, priority: statedPriority(priority, userText: userText), folderID: folderID)
        return .proposal(AssistantProposal(title: "New task", changes: [change]))
    }

    static func createEvent(
        title: String, date: String, startTime: String?, durationMinutes: Int?, location: String?,
        userText: String? = nil, snapshot: PlannerSnapshot, now: Date, calendar: Calendar = .current
    ) -> Outcome {
        let name = tidyTitle(title)
        guard !name.isEmpty else { return .problem("The event needs a title.") }
        let (checked, problem) = checkedDay(date, userText: userText, now: now, calendar: calendar)
        guard let day = checked else { return .problem(problem ?? "Bad date.") }
        let place = isBlank(location) ? "" : (location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let timeText = isBlank(startTime) ? (date.lowercased().contains("t") && date.contains(":") ? date : nil) : startTime
        let change: ProposedChange
        if let timeText {
            guard let parsed = AssistantDates.minutes(timeText) else {
                return .problem("“\(timeText)” is not a time I understand. Use 24-hour HH:MM, for example 13:00.")
            }
            let minutes = correctedMinutes(parsed, userText: userText, now: now, calendar: calendar)
            guard let start = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) else {
                return .problem("“\(timeText)” is not a time I understand. Use 24-hour HH:MM, for example 13:00.")
            }
            let length = min(max(durationMinutes ?? 60, 5), 24 * 60)
            change = .createEvent(title: name, start: start, end: start.addingTimeInterval(Double(length) * 60), isAllDay: false, calendarID: snapshot.defaultCalendarID, location: place)
        } else {
            change = .createEvent(title: name, start: day, end: day.addingTimeInterval(86_399), isAllDay: true, calendarID: snapshot.defaultCalendarID, location: place)
        }
        return .proposal(AssistantProposal(title: "New event", changes: [change]))
    }

    private static let overduePhrases: Set<String> = ["overdue", "all overdue", "overdue tasks", "all overdue tasks", "my overdue tasks", "the overdue tasks"]
    private static let todayPhrases: Set<String> = ["today", "today's tasks", "all today", "tasks due today"]

    /// Expands "overdue" and "today", and matches everything else against task titles. Returns the
    /// tasks found and a sentence for each entry that could not be pinned to one task.
    static func resolveTasks(_ entries: [String], snapshot: PlannerSnapshot, now: Date, calendar: Calendar) -> (found: [PlannerTask], problems: [String]) {
        var found: [PlannerTask] = []
        var problems: [String] = []
        func add(_ task: PlannerTask) {
            if !found.contains(where: { $0.id == task.id }) { found.append(task) }
        }
        for entry in entries {
            let piece = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            let lowered = piece.lowercased()
            if overduePhrases.contains(lowered) {
                AssistantSummaries.selectTasks(.overdue, in: snapshot.tasks, now: now, calendar: calendar).forEach(add)
            } else if todayPhrases.contains(lowered) {
                AssistantSummaries.selectTasks(.today, in: snapshot.tasks, now: now, calendar: calendar).forEach(add)
            } else {
                switch TaskMatcher.find(piece, in: snapshot.tasks) {
                case .one(let task): add(task)
                case .none: problems.append("No open task matches “\(piece)”.")
                case .ambiguous(let tasks):
                    problems.append("“\(piece)” matches several tasks: \(tasks.prefix(4).map { "“\($0.title)”" }.joined(separator: ", ")). Use the full title.")
                }
            }
        }
        return (found, problems)
    }

    static func reschedule(
        tasks entries: [String], to date: String,
        userText: String? = nil, snapshot: PlannerSnapshot, now: Date, calendar: Calendar = .current
    ) -> Outcome {
        let (checked, problem) = checkedDay(date, userText: userText, now: now, calendar: calendar)
        guard let day = checked else { return .problem(problem ?? "Bad date.") }
        let (found, problems) = resolveTasks(entries, snapshot: snapshot, now: now, calendar: calendar)
        guard problems.isEmpty else {
            return .problem(problems.joined(separator: " ") + " Call listTasks to see the exact titles, then try again.")
        }
        let open = found.filter { !$0.isDone }
        guard !open.isEmpty else { return .problem("There are no matching open tasks to move.") }
        let changes = open.map { task -> ProposedChange in
            var target = day
            if task.hasTime, let due = task.due {
                let parts = calendar.dateComponents([.hour, .minute], from: due)
                target = calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day) ?? day
            }
            return .rescheduleTask(id: task.id, title: task.title, from: task.due, to: target, hasTime: task.hasTime)
        }
        // The card is for the person, so name the day the way the rest of the app does ("tomorrow", "Friday").
        let label = AssistantDates.friendlyDay(day, now: now, calendar: calendar)
        let title = changes.count == 1 ? "Move task to \(label)" : "Move \(changes.count) tasks to \(label)"
        return .proposal(AssistantProposal(title: title, changes: changes))
    }

    static func complete(
        tasks entries: [String], snapshot: PlannerSnapshot, now: Date, calendar: Calendar = .current
    ) -> Outcome {
        let (found, problems) = resolveTasks(entries, snapshot: snapshot, now: now, calendar: calendar)
        guard problems.isEmpty else {
            return .problem(problems.joined(separator: " ") + " Call listTasks to see the exact titles, then try again.")
        }
        let open = found.filter { !$0.isDone }
        guard !open.isEmpty else { return .problem("Those tasks are already done or do not exist.") }
        let changes = open.map { ProposedChange.completeTask(id: $0.id, title: $0.title) }
        return .proposal(AssistantProposal(title: changes.count == 1 ? "Complete task" : "Complete \(changes.count) tasks", changes: changes))
    }

    /// What the tool hands back to the model. It must make plain that nothing has been saved.
    static func modelReply(_ outcome: Outcome, calendar: Calendar = .current) -> String {
        switch outcome {
        case .problem(let text):
            return "NOT PROPOSED. \(text)"
        case .proposal(let proposal):
            let details = proposal.changes.prefix(6).map { change -> String in
                switch change {
                case .createTask(let title, let due, let hasTime, _, _):
                    guard let due else { return "“\(title)” with no due date" }
                    return "“\(title)” due \(AssistantDates.label(due, calendar: calendar))" + (hasTime ? " \(AssistantDates.clock(due, calendar: calendar))" : "")
                case .createEvent(let title, let start, let end, let isAllDay, _, _):
                    return isAllDay
                        ? "“\(title)” all day \(AssistantDates.label(start, calendar: calendar))"
                        : "“\(title)” \(AssistantDates.label(start, calendar: calendar)) \(AssistantDates.clock(start, calendar: calendar))-\(AssistantDates.clock(end, calendar: calendar))"
                case .rescheduleTask(_, let title, _, _, _), .completeTask(_, let title):
                    return "“\(title)”"
                }
            }.joined(separator: "; ")
            return "PROPOSED, awaiting the user's confirmation; nothing is saved yet. \(proposal.title): \(details). "
                + "The user now sees a card with Apply and Dismiss. Tell them in one short sentence; do not say it is done."
        }
    }
}

// MARK: - Applying

/// Carries out a confirmed proposal through the store's normal methods, then posts one toast with Undo.
@MainActor
enum ProposalApplier {
    struct Result: Equatable {
        var applied = 0
        var skipped = 0
        var message = ""
    }

    @discardableResult
    static func apply(_ proposal: AssistantProposal, to store: PlannerStore) -> Result {
        var result = Result()
        var undos: [() -> Void] = []
        for change in proposal.changes {
            switch change {
            case .createTask(let title, let due, let hasTime, let priority, let folderID):
                let folder = store.folder(folderID)?.id ?? store.defaultFolderID
                let task = PlannerTask(title: title, due: due, hasTime: hasTime, priority: priority, folderID: folder)
                if let saved = store.saveTask(task) {
                    result.applied += 1
                    undos.append { [weak store] in store?.deleteTask(saved.id, includingCopies: false) }
                } else { result.skipped += 1 }

            case .createEvent(let title, let start, let end, let isAllDay, let calendarID, let location):
                let calendar = store.calendar(calendarID)?.isWritable == true ? calendarID : store.defaultCalendarID
                let event = PlannerEvent(title: title, start: start, end: end, isAllDay: isAllDay, calendarID: calendar, location: location)
                if let saved = store.saveEvent(event) {
                    result.applied += 1
                    undos.append { [weak store] in store?.deleteEvent(saved.id) }
                } else { result.skipped += 1 }

            case .rescheduleTask(let id, _, _, let to, let hasTime):
                guard let old = store.task(id) else { result.skipped += 1; continue }
                var task = old
                task.shiftStart(forDueOn: to)
                task.due = to
                task.hasTime = hasTime
                if store.saveTask(task) != nil {
                    result.applied += 1
                    undos.append { [weak store] in
                        guard let store, var current = store.task(id) else { return }
                        current.due = old.due
                        current.hasTime = old.hasTime
                        current.place?.start = old.place?.start
                        store.saveTask(current)
                    }
                } else { result.skipped += 1 }

            case .completeTask(let id, _):
                guard let task = store.task(id), !task.isDone else { result.skipped += 1; continue }
                store.toggleTask(id, announce: false)
                if store.task(id)?.isDone == true {
                    result.applied += 1
                    undos.append { [weak store] in
                        if store?.task(id)?.isDone == true { store?.toggleTask(id, announce: false) }
                    }
                } else { result.skipped += 1 }
            }
        }
        guard result.applied > 0 else {
            result.message = "Nothing was changed: the items no longer exist."
            return result
        }
        result.message = summary(of: proposal, applied: result.applied)
        store.announce(result.message, symbol: proposal.changes.first?.symbol ?? "sparkles") {
            for undo in undos.reversed() { undo() }
        }
        return result
    }

    static func summary(of proposal: AssistantProposal, applied: Int) -> String {
        guard applied == 1, let first = proposal.changes.first, proposal.changes.count == 1 else {
            switch proposal.changes.first {
            case .rescheduleTask: return "Moved \(applied) tasks"
            case .completeTask: return "Completed \(applied) tasks"
            default: return "Applied \(applied) changes"
            }
        }
        switch first {
        case .createTask(let title, _, _, _, _): return "Added “\(title)”"
        case .createEvent(let title, _, _, _, _, _): return "Added “\(title)”"
        case .rescheduleTask(_, let title, _, let to, _): return "Moved “\(title)” to \(DayText.relative(to))"
        case .completeTask(_, let title): return "Completed “\(title)”"
        }
    }
}

// MARK: - Prompt

enum AssistantPrompt {
    /// Short on purpose: the on-device model follows a few plain rules far better than a long brief,
    /// and every token here is paid again on each turn.
    static func instructions(now: Date, calendar: Calendar = .current, recap: String? = nil) -> String {
        let today = calendar.startOfDay(for: now)
        let fullWeekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let weekday = fullWeekdays[(calendar.component(.weekday, from: today) - 1) % 7]
        let upcoming = (1...7).compactMap { offset -> String? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return AssistantDates.label(day, calendar: calendar) + (offset == 1 ? " (tomorrow)" : "")
        }.joined(separator: ", ")
        var text = """
        You are the assistant inside Dayfold, a personal planner app. Be brief, plain and friendly.
        Today is \(weekday) \(AssistantDates.iso(today, calendar: calendar)), time \(AssistantDates.clock(now, calendar: calendar)).
        Coming days: \(upcoming).
        Rules:
        - To answer anything about the user's events, tasks, habits or notes, call a tool first. Never invent items.
        - For "plan my week" or "what's coming up", call getAgenda from today for 7 days, then give a short day-by-day plan.
        - Give dates to tools as today, tomorrow, a weekday name such as friday, or YYYY-MM-DD. Give times as 24-hour HH:MM; "at 1" means 13:00.
        - Name tasks to tools by their titles. A reminder or to-do is a task; a meeting, appointment or meal is an event.
        - In replies, write dates the way people say them (Friday, 4 Dec), not as YYYY-MM-DD.
        - You cannot change the planner yourself. To add, move or complete something, call the matching propose tool once. The app then shows the user a card to Apply or Dismiss. Say it is proposed, never that it is done.
        - If a request is unclear, ask one short question.
        """
        if let recap, !recap.isEmpty {
            text += "\nEarlier in this conversation:\n\(recap)"
        }
        return text
    }

    /// A few lines of the latest exchanges, carried into a fresh session so follow-ups still make sense.
    static func recap(of messages: [(isUser: Bool, text: String)], exchanges: Int = 2, limit: Int = 220) -> String? {
        let recent = messages.suffix(exchanges * 2)
        guard !recent.isEmpty else { return nil }
        return recent.map { message in
            let flat = message.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            let clipped = flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
            return "\(message.isUser ? "User" : "You"): \(clipped)"
        }.joined(separator: "\n")
    }
}

/// When to stop feeding one model session and start a fresh one. Measured on this Mac: a 16-turn
/// session grew to about 4,500 tokens and the wait for the first word rose from 2.6 s to over 6 s.
enum AssistantBudget {
    /// Start over once the transcript fills this share of the context window…
    static let tokenShare = 0.5
    /// …or after this many user turns, whichever comes first. Before macOS 26.4 there is no token
    /// count, so this is then the only rule.
    static let maxTurns = 6

    static func shouldStartFresh(turns: Int, transcriptTokens: Int?, contextSize: Int) -> Bool {
        if turns >= maxTurns { return true }
        if let transcriptTokens, Double(transcriptTokens) >= Double(contextSize) * tokenShare { return true }
        return false
    }
}
