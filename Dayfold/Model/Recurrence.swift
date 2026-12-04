import Foundation

/// How often an event or task repeats.
enum RepeatRule: String, Codable, CaseIterable, Identifiable, Hashable {
    case daily, weekdays, weekly, biweekly, monthly, yearly
    /// A pattern set up in Apple Calendar or Reminders that Dayfold has no name for (say, "the last
    /// Friday of each month"). It is shown, and left exactly as it is unless a different rule is chosen.
    case custom

    var id: String { rawValue }

    /// The rules offered when choosing.
    static let choices: [RepeatRule] = [.daily, .weekdays, .weekly, .biweekly, .monthly, .yearly]

    var label: String {
        switch self {
        case .daily: "Every day"
        case .weekdays: "Every weekday"
        case .weekly: "Every week"
        case .biweekly: "Every 2 weeks"
        case .monthly: "Every month"
        case .yearly: "Every year"
        case .custom: "Custom"
        }
    }

    /// One word, for chips and tight rows.
    var shortLabel: String {
        switch self {
        case .daily: "Daily"
        case .weekdays: "Weekdays"
        case .weekly: "Weekly"
        case .biweekly: "Fortnightly"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        case .custom: "Repeats"
        }
    }
}

/// Which occurrences of a repeating event a change applies to.
enum EventScope: String, CaseIterable, Identifiable {
    case thisOnly, future

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thisOnly: "This event only"
        case .future: "This and future events"
        }
    }
}

/// The date arithmetic behind repeating events and tasks.
enum Recurrence {
    /// The `index`th occurrence (0 is the first) of a series beginning at `first`. Always counted from
    /// the first one, so a monthly series begun on the 31st returns to the 31st after a shorter month.
    static func occurrence(_ index: Int, rule: RepeatRule, first: Date, calendar: Calendar = .current) -> Date? {
        switch rule {
        case .daily, .weekdays: calendar.date(byAdding: .day, value: index, to: first)
        case .weekly: calendar.date(byAdding: .day, value: index * 7, to: first)
        case .biweekly: calendar.date(byAdding: .day, value: index * 14, to: first)
        case .monthly: calendar.date(byAdding: .month, value: index, to: first)
        case .yearly: calendar.date(byAdding: .year, value: index, to: first)
        case .custom: index == 0 ? first : nil
        }
    }

    /// Start times of the occurrences that begin inside `interval` (its end excluded).
    /// - Parameter until: The last moment an occurrence may begin, for a series that was cut short.
    static func starts(
        rule: RepeatRule, first: Date, until: Date? = nil, in interval: DateInterval, calendar: Calendar = .current
    ) -> [Date] {
        var result: [Date] = []
        var index = firstIndex(rule: rule, first: first, reaching: interval.start, calendar: calendar)
        // A generous ceiling, so a mistake in the arithmetic could never spin forever.
        for _ in 0..<5_000 {
            guard let start = occurrence(index, rule: rule, first: first, calendar: calendar) else { break }
            if start >= interval.end { break }
            if let until, start > until { break }
            if start >= interval.start, index == 0 || rule != .weekdays || !calendar.isDateInWeekend(start) {
                result.append(start)
            }
            index += 1
        }
        return result
    }

    /// The first occurrence after both `date` and `now`: when a repeating task comes round again.
    /// Something a week overdue comes back tomorrow, not six days ago.
    static func next(after date: Date, rule: RepeatRule, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard rule != .custom else { return nil }
        let threshold = max(date, now)
        let window = DateInterval(start: threshold, end: threshold.addingTimeInterval(800 * 86_400))
        return starts(rule: rule, first: date, in: window, calendar: calendar).first { $0 > threshold }
    }

    /// An index at or just before the first occurrence that could reach `target`, so a series begun
    /// years ago isn't walked from its beginning.
    private static func firstIndex(rule: RepeatRule, first: Date, reaching target: Date, calendar: Calendar) -> Int {
        guard target > first else { return 0 }
        let gap = calendar.dateComponents([.day, .month, .year], from: first, to: target)
        let days = calendar.dateComponents([.day], from: first, to: target).day ?? 0
        let estimate: Int
        switch rule {
        case .daily, .weekdays: estimate = days
        case .weekly: estimate = days / 7
        case .biweekly: estimate = days / 14
        case .monthly: estimate = (gap.year ?? 0) * 12 + (gap.month ?? 0)
        case .yearly: estimate = gap.year ?? 0
        case .custom: estimate = 0
        }
        return max(0, estimate - 1)
    }

    /// The events to show for `range`: one-off events as they are, and one copy of each repeating event
    /// per occurrence. A copy carries its series' id in `sourceID` and its own start in `occurrenceStart`.
    static func expand(_ stored: [PlannerEvent], in range: DateInterval, calendar: Calendar = .current) -> [PlannerEvent] {
        var result: [PlannerEvent] = []
        for event in stored {
            guard let rule = event.repeatRule, rule != .custom else {
                result.append(event)
                continue
            }
            // Length as days and clock time, so an occurrence across a clock change keeps its end time.
            let length = calendar.dateComponents([.day, .hour, .minute, .second], from: event.start, to: event.end)
            let reach = max(0, event.end.timeIntervalSince(event.start))
            let window = DateInterval(start: range.start.addingTimeInterval(-reach), end: range.end)
            let skipped = event.skipped ?? []
            for start in starts(rule: rule, first: event.start, until: event.repeatUntil, in: window, calendar: calendar) {
                if skipped.contains(where: { abs($0.timeIntervalSince(start)) < 1 }) { continue }
                var copy = event
                copy.id = occurrenceID(series: event.id, start: start)
                copy.start = start
                copy.end = calendar.date(byAdding: length, to: start) ?? start.addingTimeInterval(reach)
                copy.sourceID = event.id
                copy.occurrenceStart = start
                copy.skipped = nil
                result.append(copy)
            }
        }
        return result
    }

    static func occurrenceID(series: String, start: Date) -> String {
        "\(series)|\(Int(start.timeIntervalSinceReferenceDate))"
    }
}
