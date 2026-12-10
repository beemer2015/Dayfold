import Foundation

/// What was picked by hand while adding something, on top of what the typed line says.
///
/// A pick wins over the words: choose Friday, and a "tomorrow" in the text no longer counts. Each
/// field is nil until it is picked; a date, time or repeat can also be picked as "none".
struct EntryChoices: Equatable {
    /// The day it falls on. `.some(nil)` is a picked "no date".
    var day: Date??
    /// Minutes after midnight. `.some(nil)` is a picked "no time".
    var minutes: Int??
    /// `.some(nil)` is a picked "never".
    var repeatRule: RepeatRule??
    var priority: Priority?
    /// The list a task goes to.
    var folderID: String?

    var isEmpty: Bool { self == EntryChoices() }

    func applied(to entry: ParsedEntry, calendar: Calendar = .current, now: Date = Date()) -> ParsedEntry {
        var entry = entry
        if let day {
            entry.day = day.map { calendar.startOfDay(for: $0) }
            // Without a day there is nothing for a time to fall on.
            if day == nil { entry.minutes = nil }
        }
        if let minutes {
            entry.minutes = minutes
            if minutes != nil, entry.day == nil { entry.day = calendar.startOfDay(for: now) }
        }
        if let repeatRule { entry.repeatRule = repeatRule }
        if let priority { entry.priority = priority }
        return entry
    }

    /// The next half hour, as minutes after midnight: where a newly switched-on time starts.
    static func nextHalfHour(after now: Date = Date(), calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minutes = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
        return min((minutes / 30 + 1) * 30, 23 * 60 + 30)
    }
}
