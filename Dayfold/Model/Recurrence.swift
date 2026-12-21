import Foundation

/// How often an event or task repeats: every so many days, weeks, months or years, on chosen days
/// of the week, or on "the last Friday" of the month.
struct RepeatRule: Hashable, Identifiable {
    enum Unit: String, Codable, CaseIterable, Identifiable {
        case day, week, month, year
        var id: String { rawValue }

        func name(_ count: Int) -> String { count == 1 ? rawValue : "\(rawValue)s" }
    }

    var unit: Unit
    /// Every how many units: 1 for every week, 2 for every other week.
    var interval = 1
    /// For a weekly rule, the days it falls on (1 is Sunday, 7 is Saturday, as in `Calendar`). Empty
    /// means the day of the week it began on.
    var weekdays: Set<Int> = []
    /// For a monthly rule on a day of the week: which one in the month (1 to 4, or -1 for the last),
    /// with the day in `weekdays`. nil repeats on the same date each month.
    var weekOfMonth: Int?
    /// A pattern set up in Apple Calendar or Reminders that Dayfold can't show (say, "the 1st and
    /// 15th of each month"). It is shown, and left exactly as it is unless a different rule is chosen.
    var isCustom = false

    init(unit: Unit, interval: Int = 1, weekdays: Set<Int> = [], weekOfMonth: Int? = nil, isCustom: Bool = false) {
        self.unit = unit
        self.interval = max(1, interval)
        self.weekdays = weekdays
        self.weekOfMonth = weekOfMonth
        self.isCustom = isCustom
    }

    static let daily = RepeatRule(unit: .day)
    static let weekdays = RepeatRule(unit: .week, weekdays: [2, 3, 4, 5, 6])
    static let weekly = RepeatRule(unit: .week)
    static let biweekly = RepeatRule(unit: .week, interval: 2)
    static let monthly = RepeatRule(unit: .month)
    static let yearly = RepeatRule(unit: .year)
    static let custom = RepeatRule(unit: .day, isCustom: true)

    /// The rules offered when choosing.
    static let choices: [RepeatRule] = [.daily, .weekdays, .weekly, .biweekly, .monthly, .yearly]

    /// The names the offered rules are saved under, as they were before rules could be anything else.
    private static let names: [String: RepeatRule] = [
        "daily": .daily, "weekdays": .weekdays, "weekly": .weekly, "biweekly": .biweekly,
        "monthly": .monthly, "yearly": .yearly, "custom": .custom,
    ]
    private var name: String? { Self.names.first { $0.value == self }?.key }

    var id: String { name ?? "\(unit.rawValue).\(interval).\(weekdays.sorted()).\(weekOfMonth.map(String.init) ?? "-")" }

    /// One of the plain choices, rather than one set up with Custom.
    var isChoice: Bool { Self.choices.contains(self) }

    /// The same rule, said the simplest way for a series that begins on `start`: a weekly rule on just
    /// the day it begins is the plain weekly rule.
    func normalized(start: Date?, calendar: Calendar = .current) -> RepeatRule {
        var rule = self
        if unit != .week, weekOfMonth == nil { rule.weekdays = [] }
        if unit != .month { rule.weekOfMonth = nil }
        if unit == .month, rule.weekOfMonth != nil, rule.weekdays.count != 1 { rule.weekOfMonth = nil; rule.weekdays = [] }
        if unit == .week, rule.weekdays.count == 1, let start, rule.weekdays.first == calendar.component(.weekday, from: start) {
            rule.weekdays = []
        }
        return rule
    }

    var label: String {
        if isCustom { return "Custom" }
        if self == .weekdays { return "Every weekday" }
        if self == .biweekly { return "Every 2 weeks" }
        var text = interval == 1 ? "Every \(unit.rawValue)" : "Every \(interval) \(unit.name(interval))"
        if unit == .week, !weekdays.isEmpty { text += " on \(Self.dayList(weekdays, short: weekdays.count > 2))" }
        if let position = monthPosition { text += " on the \(position)" }
        return text
    }

    /// A few words, for chips and tight rows.
    var shortLabel: String {
        if isCustom { return "Repeats" }
        if let name, let word = Self.shortNames[name] { return word }
        if unit == .week, !weekdays.isEmpty, interval == 1 { return Self.dayList(weekdays, short: true) }
        if let position = monthPosition, interval == 1 { return position.prefix(1).uppercased() + position.dropFirst() }
        return label
    }

    private static let shortNames = [
        "daily": "Daily", "weekdays": "Weekdays", "weekly": "Weekly", "biweekly": "Fortnightly",
        "monthly": "Monthly", "yearly": "Yearly",
    ]

    /// "last Friday", "second Tuesday".
    private var monthPosition: String? {
        guard unit == .month, let week = weekOfMonth, let day = weekdays.first else { return nil }
        return "\(Self.ordinalName(week)) \(Self.dayName(day))"
    }

    static let ordinals = [1, 2, 3, 4, -1]

    static func ordinalName(_ week: Int) -> String {
        switch week {
        case 1: "first"
        case 2: "second"
        case 3: "third"
        case 4: "fourth"
        default: "last"
        }
    }

    /// The weekdays in the order this Mac's week runs, from its first day.
    static func weekOrder(calendar: Calendar = .current) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    static func dayName(_ weekday: Int, short: Bool = false, calendar: Calendar = .current) -> String {
        let names = short ? calendar.shortWeekdaySymbols : calendar.weekdaySymbols
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : ""
    }

    /// "Monday and Thursday", "Mon, Wed, Fri".
    static func dayList(_ days: Set<Int>, short: Bool, calendar: Calendar = .current) -> String {
        let names = weekOrder(calendar: calendar).filter(days.contains).map { dayName($0, short: short, calendar: calendar) }
        if short || names.count < 2 { return names.joined(separator: ", ") }
        return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }
}

extension RepeatRule: Codable {
    private enum CodingKeys: String, CodingKey { case unit, interval, weekdays, weekOfMonth, isCustom }

    /// The offered rules are saved as their name, as before, so older files load and older builds can
    /// still read anything they could make themselves.
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let name = try? single.decode(String.self) {
            guard let rule = Self.names[name] else {
                throw DecodingError.dataCorruptedError(in: single, debugDescription: "Unknown repeat rule \(name)")
            }
            self = rule
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            unit: try c.decode(Unit.self, forKey: .unit),
            interval: try c.decodeIfPresent(Int.self, forKey: .interval) ?? 1,
            weekdays: Set(try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? []),
            weekOfMonth: try c.decodeIfPresent(Int.self, forKey: .weekOfMonth),
            isCustom: try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        )
    }

    func encode(to encoder: Encoder) throws {
        if let name {
            var single = encoder.singleValueContainer()
            try single.encode(name)
            return
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(unit, forKey: .unit)
        try c.encode(interval, forKey: .interval)
        if !weekdays.isEmpty { try c.encode(weekdays.sorted(), forKey: .weekdays) }
        try c.encodeIfPresent(weekOfMonth, forKey: .weekOfMonth)
        if isCustom { try c.encode(true, forKey: .isCustom) }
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
    /// Whether a series is found by stepping a fixed amount (every 3 days, every month on the 31st) or
    /// by looking at each day in turn (Mon, Wed and Fri; the last Friday of the month).
    private static func looksAtEachDay(_ rule: RepeatRule) -> Bool {
        (rule.unit == .week && !rule.weekdays.isEmpty) || (rule.unit == .month && rule.weekOfMonth != nil)
    }

    /// The `index`th candidate (0 is the first) of a series beginning at `first`. A stepped series is
    /// always counted from the first one, so a monthly series begun on the 31st returns to the 31st
    /// after a shorter month. A series that looks at each day has a candidate per day, kept or not by
    /// `falls(on:)`.
    static func occurrence(_ index: Int, rule: RepeatRule, first: Date, calendar: Calendar = .current) -> Date? {
        if rule.isCustom { return index == 0 ? first : nil }
        if looksAtEachDay(rule) { return calendar.date(byAdding: .day, value: index, to: first) }
        let step = rule.interval * index
        switch rule.unit {
        case .day: return calendar.date(byAdding: .day, value: step, to: first)
        case .week: return calendar.date(byAdding: .day, value: step * 7, to: first)
        case .month: return calendar.date(byAdding: .month, value: step, to: first)
        case .year: return calendar.date(byAdding: .year, value: step, to: first)
        }
    }

    /// Whether a candidate day belongs to the series. The first occurrence always does.
    private static func falls(on date: Date, index: Int, rule: RepeatRule, first: Date, calendar: Calendar) -> Bool {
        guard index > 0, looksAtEachDay(rule) else { return true }
        let weekday = calendar.component(.weekday, from: date)
        guard rule.weekdays.contains(weekday) else { return false }
        if rule.unit == .week {
            guard rule.interval > 1 else { return true }
            guard let a = calendar.dateInterval(of: .weekOfYear, for: first)?.start,
                  let b = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return true }
            let weeks = Int((Double(calendar.dateComponents([.day], from: a, to: b).day ?? 0) / 7).rounded())
            return weeks % rule.interval == 0
        }
        // Monthly, on "the second Tuesday" or "the last Friday".
        let a = calendar.dateComponents([.year, .month], from: first), b = calendar.dateComponents([.year, .month, .day], from: date)
        let months = ((b.year ?? 0) - (a.year ?? 0)) * 12 + (b.month ?? 0) - (a.month ?? 0)
        guard months % rule.interval == 0, let day = b.day, let week = rule.weekOfMonth else { return false }
        if week > 0 { return (day - 1) / 7 + 1 == week }
        let length = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
        return day + 7 > length
    }

    /// Whether a day suits a rule's days of the week ("the last Friday"), leaving aside how often it
    /// comes round: where a series set up that way can begin.
    static func isInSeries(_ day: Date, rule: RepeatRule, calendar: Calendar = .current) -> Bool {
        var plain = rule
        plain.interval = 1
        return falls(on: day, index: 1, rule: plain, first: day, calendar: calendar)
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
            if start >= interval.start, falls(on: start, index: index, rule: rule, first: first, calendar: calendar) {
                result.append(start)
            }
            index += 1
        }
        return result
    }

    /// The first occurrence after both `date` and `now`: when a repeating task comes round again.
    /// Something a week overdue comes back tomorrow, not six days ago.
    static func next(after date: Date, rule: RepeatRule, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard !rule.isCustom else { return nil }
        let threshold = max(date, now)
        let reach = Double(800 + 400 * rule.interval) * 86_400
        let window = DateInterval(start: threshold, end: threshold.addingTimeInterval(reach))
        return starts(rule: rule, first: date, in: window, calendar: calendar).first { $0 > threshold }
    }

    /// An index at or just before the first occurrence that could reach `target`, so a series begun
    /// years ago isn't walked from its beginning.
    private static func firstIndex(rule: RepeatRule, first: Date, reaching target: Date, calendar: Calendar) -> Int {
        guard target > first, !rule.isCustom else { return 0 }
        if looksAtEachDay(rule) { return max(0, (calendar.dateComponents([.day], from: first, to: target).day ?? 0) - 1) }
        let gap = calendar.dateComponents([.day, .month, .year], from: first, to: target)
        let days = calendar.dateComponents([.day], from: first, to: target).day ?? 0
        let units: Int
        switch rule.unit {
        case .day: units = days
        case .week: units = days / 7
        case .month: units = (gap.year ?? 0) * 12 + (gap.month ?? 0)
        case .year: units = gap.year ?? 0
        }
        return max(0, units / rule.interval - 1)
    }

    /// The events to show for `range`: one-off events as they are, and one copy of each repeating event
    /// per occurrence. A copy carries its series' id in `sourceID` and its own start in `occurrenceStart`.
    static func expand(_ stored: [PlannerEvent], in range: DateInterval, calendar: Calendar = .current) -> [PlannerEvent] {
        var result: [PlannerEvent] = []
        for event in stored {
            guard let rule = event.repeatRule, !rule.isCustom else {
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
