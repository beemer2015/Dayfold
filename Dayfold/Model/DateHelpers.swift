import Foundation

extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }

    var startOfWeek: Date {
        Calendar.current.dateInterval(of: .weekOfYear, for: self)?.start ?? startOfDay
    }

    var isToday: Bool { Calendar.current.isDateInToday(self) }

    var minutesIntoDay: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: self)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// yyyy-MM-dd in the current calendar; used as a stable per-day key.
    var dayKey: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func addingDays(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: self) ?? self
    }

    func addingMinutes(_ minutes: Int) -> Date { addingTimeInterval(Double(minutes) * 60) }

    func isSameDay(as other: Date) -> Bool { Calendar.current.isDate(self, inSameDayAs: other) }

    /// The same clock time on another day.
    func movedToDay(_ day: Date) -> Date {
        let minutes = minutesIntoDay
        return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day.startOfDay) ?? day
    }
}

enum DayText {
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let days = Calendar.current.dateComponents([.day], from: now.startOfDay, to: date.startOfDay).day ?? 0
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    /// The same in the middle of a sentence: "tomorrow", but still "Friday".
    static func inSentence(_ date: Date, now: Date = Date()) -> String { inSentence(relative(date, now: now)) }

    static func inSentence(_ dayName: String) -> String {
        ["Today", "Tomorrow", "Yesterday"].contains(dayName) ? dayName.lowercased() : dayName
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func timeRange(_ start: Date, _ end: Date) -> String { "\(time(start)) – \(time(end))" }

    static func duration(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        if rest == 0 { return "\(hours) hr" }
        return "\(hours) hr \(rest) min"
    }

    static func due(_ task: PlannerTask) -> String? {
        guard let due = task.due else { return nil }
        return task.hasTime ? "\(relative(due)) \(time(due))" : relative(due)
    }
}
