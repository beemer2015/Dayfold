import Foundation

/// What a line of natural-language text was understood to mean.
struct ParsedEntry: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case task, event, note

        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .task: "checkmark.circle"
            case .event: "calendar"
            case .note: "note.text"
            }
        }
    }

    var kind: Kind = .task
    var title = ""
    /// Start of the day the entry falls on.
    var day: Date?
    /// Minutes after midnight.
    var minutes: Int?
    /// Length in minutes.
    var duration: Int?
    var tags: [String] = []
    var priority: Priority = .none
    /// "every week", "daily" and the like.
    var repeatRule: RepeatRule?
    /// How many minutes before its time a task alerts; nil for at the time.
    var alertBefore: Int?

    func start(calendar: Calendar = .current) -> Date? {
        guard let day else { return nil }
        guard let minutes else { return day }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }
}

/// Turns text such as "Coffee with Lena fri 9:30 for 1h #work" into a `ParsedEntry`.
///
/// Understands: `#tags`, `!low` / `!med` / `!high` (or `!`, `!!`, `!!!`), `for 1h30m`, `today`,
/// `tomorrow`, `tonight`, weekday names, `next fri`, `next week`, `in 3 days`, `12 dec`, `dec 12`,
/// `2026-12-25`, repeats (`daily`, `every week`, `every 3 days`, `every fri`, `every mon and thu`, `every last fri`), clock times (`9:30`, `3pm`, `at 5`, `noon`) and ranges (`9-10am`, `14:00-15:30`).
/// A leading `task:`, `event:` or `note:` forces the kind.
struct QuickParser {
    var calendar: Calendar = .current

    func parse(_ text: String, now: Date = Date()) -> ParsedEntry {
        var tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var entry = ParsedEntry()
        var explicitKind: ParsedEntry.Kind?
        var taskHint = false
        var tonight = false

        let prefixes: [String: ParsedEntry.Kind] = ["task:": .task, "todo:": .task, "event:": .event, "note:": .note]
        if let first = tokens.first?.lowercased(), let kind = prefixes[first] {
            explicitKind = kind
            tokens.removeFirst()
        }

        let lower = tokens.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.;")) }
        var used = [Bool](repeating: false, count: tokens.count)
        let today = calendar.startOfDay(for: now)

        func consumeConnector(before index: Int) {
            guard index > 0, !used[index - 1] else { return }
            switch lower[index - 1] {
            case "on", "at", "@":
                used[index - 1] = true
            case "by", "due":
                used[index - 1] = true
                taskHint = true
            default:
                break
            }
        }

        for i in tokens.indices where !used[i] {
            let raw = tokens[i]
            let word = lower[i]
            let next: String? = i + 1 < tokens.count && !used[i + 1] ? lower[i + 1] : nil

            // #tag
            if raw.hasPrefix("#"), raw.count > 1 {
                let tag = String(raw.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ",.;#"))
                if !tag.isEmpty {
                    if !entry.tags.contains(tag) { entry.tags.append(tag) }
                    used[i] = true
                    continue
                }
            }

            // !priority
            if let priority = Self.priority(word) {
                entry.priority = priority
                used[i] = true
                continue
            }

            // daily / every week / every 2 weeks / every other week / every fri
            if entry.repeatRule == nil {
                // A bare "weekly" only counts at the end, so "Send weekly report" keeps its title.
                let closes = tokens[(i + 1)...].allSatisfy { $0.hasPrefix("#") || $0.hasPrefix("!") }
                if closes, let rule = Self.repeatWord(word) {
                    entry.repeatRule = rule
                    used[i] = true
                    continue
                }
                if word == "every", let next {
                    if let rule = Self.repeatUnit(next) {
                        entry.repeatRule = rule
                        used[i] = true
                        used[i + 1] = true
                        continue
                    }
                    // every 3 days, every other week, every 6 months
                    if let count = next == "other" ? 2 : Self.count(next), i + 2 < tokens.count, !used[i + 2],
                       let unit = Self.unitWord(lower[i + 2]) {
                        entry.repeatRule = RepeatRule(unit: unit, interval: count)
                        used[i] = true
                        used[i + 1] = true
                        used[i + 2] = true
                        continue
                    }
                    // every last fri, every second tuesday
                    if let week = Self.ordinal(next), i + 2 < tokens.count, !used[i + 2], let weekday = Self.weekday(lower[i + 2]) {
                        let rule = RepeatRule(unit: .month, weekdays: [weekday], weekOfMonth: week)
                        entry.repeatRule = rule
                        entry.day = (0..<62).lazy.compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
                            .first { Recurrence.isInSeries($0, rule: rule, calendar: calendar) }
                        used[i] = true
                        used[i + 1] = true
                        used[i + 2] = true
                        continue
                    }
                    // every fri, every mon and thu, every mon, wed, fri
                    if let weekday = Self.weekday(next) {
                        var days: Set<Int> = [weekday]
                        var last = i + 1
                        var j = i + 2
                        while j < tokens.count, !used[j] {
                            if lower[j] == "and" || lower[j] == "&" { j += 1; continue }
                            guard let more = Self.weekday(lower[j]) else { break }
                            days.insert(more)
                            last = j
                            j += 1
                        }
                        let first = days.map { upcoming($0, from: today) }.min() ?? upcoming(weekday, from: today)
                        entry.repeatRule = RepeatRule(unit: .week, weekdays: days).normalized(start: first, calendar: calendar)
                        entry.day = first
                        for k in i...last { used[k] = true }
                        continue
                    }
                }
            }

            // for 1h30m / for 45 min
            if word == "for", let next {
                if let minutes = Self.durationMinutes(next) {
                    entry.duration = minutes
                    used[i] = true
                    used[i + 1] = true
                    continue
                }
                if let amount = Double(next), i + 2 < tokens.count, let unit = Self.unitMinutes(lower[i + 2]) {
                    entry.duration = Int(amount * Double(unit))
                    used[i] = true
                    used[i + 1] = true
                    used[i + 2] = true
                    continue
                }
            }

            // in 3 days / in 2 hours
            if word == "in", let next, let amount = Int(next), i + 2 < tokens.count {
                let unit = lower[i + 2]
                var matched = true
                if ["day", "days"].contains(unit) {
                    entry.day = calendar.date(byAdding: .day, value: amount, to: today)
                } else if ["week", "weeks"].contains(unit) {
                    entry.day = calendar.date(byAdding: .day, value: amount * 7, to: today)
                } else if let unitMinutes = Self.unitMinutes(unit) {
                    let moment = now.addingTimeInterval(Double(amount * unitMinutes) * 60)
                    let parts = calendar.dateComponents([.hour, .minute], from: moment)
                    entry.day = calendar.startOfDay(for: moment)
                    entry.minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                } else {
                    matched = false
                }
                if matched {
                    used[i] = true
                    used[i + 1] = true
                    used[i + 2] = true
                    continue
                }
            }

            // today / tomorrow / tonight
            if ["today", "tod"].contains(word) {
                entry.day = today
                used[i] = true
                consumeConnector(before: i)
                continue
            }
            if ["tomorrow", "tmrw", "tmr"].contains(word) {
                entry.day = calendar.date(byAdding: .day, value: 1, to: today)
                used[i] = true
                consumeConnector(before: i)
                continue
            }
            if word == "tonight" {
                entry.day = today
                tonight = true
                used[i] = true
                continue
            }

            // next week / next fri / this fri
            if word == "next" || word == "this", let next {
                if word == "next", next == "week" {
                    entry.day = calendar.date(byAdding: .day, value: 7, to: today)
                    used[i] = true
                    used[i + 1] = true
                    continue
                }
                if let weekday = Self.weekday(next) {
                    entry.day = word == "next" ? nextWeek(weekday, from: today) : upcoming(weekday, from: today)
                    used[i] = true
                    used[i + 1] = true
                    consumeConnector(before: i)
                    continue
                }
            }

            // fri / friday
            if let weekday = Self.weekday(word) {
                entry.day = upcoming(weekday, from: today)
                used[i] = true
                consumeConnector(before: i)
                continue
            }

            // 12 dec / dec 12
            if let month = Self.month(word) {
                if i > 0, !used[i - 1], let day = Self.dayNumber(lower[i - 1]) {
                    entry.day = monthDay(month: month, day: day, from: today)
                    used[i] = true
                    used[i - 1] = true
                    consumeConnector(before: i - 1)
                    continue
                }
                if let next, let day = Self.dayNumber(next) {
                    entry.day = monthDay(month: month, day: day, from: today)
                    used[i] = true
                    used[i + 1] = true
                    consumeConnector(before: i)
                    continue
                }
            }

            // 2026-12-25
            if let date = isoDate(word) {
                entry.day = date
                used[i] = true
                consumeConnector(before: i)
                continue
            }

            // 9-10am / 14:00-15:30
            if let range = Self.timeRange(word) {
                entry.minutes = range.start
                entry.duration = range.end - range.start
                used[i] = true
                consumeConnector(before: i)
                continue
            }

            // noon / midnight
            if word == "noon" || word == "midday" {
                entry.minutes = 12 * 60
                used[i] = true
                consumeConnector(before: i)
                continue
            }

            // 9:30 / 3pm / at 5 / 9 am
            let afterAt = i > 0 && !used[i - 1] && ["at", "@"].contains(lower[i - 1])
            if let next, ["am", "pm"].contains(next), let time = Self.time(word + next, allowBare: false) {
                entry.minutes = time
                used[i] = true
                used[i + 1] = true
                consumeConnector(before: i)
                continue
            }
            if let time = Self.time(word, allowBare: afterAt) {
                entry.minutes = time
                used[i] = true
                consumeConnector(before: i)
                continue
            }
        }

        entry.title = tokens.indices.filter { !used[$0] }.map { tokens[$0] }.joined(separator: " ")

        if tonight, entry.minutes == nil { entry.minutes = 19 * 60 }

        // A bare time means the next time that clock time comes round.
        if let minutes = entry.minutes, entry.day == nil {
            let candidate = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: today) ?? today
            entry.day = candidate > now ? today : calendar.date(byAdding: .day, value: 1, to: today)
        }

        if let explicitKind {
            entry.kind = explicitKind
        } else if taskHint || entry.priority != .none {
            entry.kind = .task
        } else {
            entry.kind = entry.minutes != nil ? .event : .task
        }
        return entry
    }

    // MARK: Dates

    /// The next day with this weekday, today included.
    private func upcoming(_ weekday: Int, from today: Date) -> Date {
        let current = calendar.component(.weekday, from: today)
        let delta = (weekday - current + 7) % 7
        return calendar.date(byAdding: .day, value: delta, to: today) ?? today
    }

    /// This weekday in the following calendar week.
    private func nextWeek(_ weekday: Int, from today: Date) -> Date {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let nextStart = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? today
        return upcoming(weekday, from: nextStart)
    }

    private func monthDay(month: Int, day: Int, from today: Date) -> Date? {
        var parts = calendar.dateComponents([.year], from: today)
        parts.month = month
        parts.day = day
        guard let date = calendar.date(from: parts) else { return nil }
        if date >= today { return date }
        parts.year = (parts.year ?? 0) + 1
        return calendar.date(from: parts)
    }

    private func isoDate(_ word: String) -> Date? {
        let pieces = word.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, pieces[0].count == 4,
              let year = Int(pieces[0]), let month = Int(pieces[1]), let day = Int(pieces[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    // MARK: Token tables

    static func repeatWord(_ word: String) -> RepeatRule? {
        switch word {
        case "daily": .daily
        case "weekly": .weekly
        case "fortnightly", "biweekly": .biweekly
        case "monthly": .monthly
        case "yearly", "annually": .yearly
        default: nil
        }
    }

    /// The word after "every".
    static func repeatUnit(_ word: String) -> RepeatRule? {
        switch word {
        case "day": .daily
        case "weekday": .weekdays
        case "week": .weekly
        case "fortnight": .biweekly
        case "month": .monthly
        case "year": .yearly
        default: nil
        }
    }

    /// The number after "every": "3", "three".
    static func count(_ word: String) -> Int? {
        if let number = Int(word) { return (1...99).contains(number) ? number : nil }
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        return words.firstIndex(of: word).map { $0 + 1 }
    }

    /// "days", "week" and so on, after a number.
    static func unitWord(_ word: String) -> RepeatRule.Unit? {
        switch word {
        case "day", "days": .day
        case "week", "weeks": .week
        case "month", "months": .month
        case "year", "years": .year
        default: nil
        }
    }

    /// "first" to "fourth", or "last", before a weekday.
    static func ordinal(_ word: String) -> Int? {
        switch word {
        case "first", "1st": 1
        case "second", "2nd": 2
        case "third", "3rd": 3
        case "fourth", "4th": 4
        case "last": -1
        default: nil
        }
    }

    static func priority(_ word: String) -> Priority? {
        switch word {
        case "!", "!low", "!l": .low
        case "!!", "!med", "!medium", "!m": .medium
        case "!!!", "!high", "!h", "!urgent": .high
        default: nil
        }
    }

    /// 1 = Sunday … 7 = Saturday, matching `Calendar`.
    static func weekday(_ word: String) -> Int? {
        switch word {
        case "sun", "sunday": 1
        case "mon", "monday": 2
        case "tue", "tues", "tuesday": 3
        case "wed", "weds", "wednesday": 4
        case "thu", "thur", "thurs", "thursday": 5
        case "fri", "friday": 6
        case "sat", "saturday": 7
        default: nil
        }
    }

    static func month(_ word: String) -> Int? {
        let names = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        if let index = names.firstIndex(of: word) { return index + 1 }
        if word == "sept" { return 9 }
        if word.count == 3, let index = names.firstIndex(where: { $0.hasPrefix(word) }) { return index + 1 }
        return nil
    }

    /// "12", "12th", "1st" → 12, 12, 1.
    static func dayNumber(_ word: String) -> Int? {
        var digits = word
        for suffix in ["st", "nd", "rd", "th"] where digits.hasSuffix(suffix) {
            digits.removeLast(2)
            break
        }
        guard !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit), let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    static func unitMinutes(_ word: String) -> Int? {
        switch word {
        case "h", "hr", "hrs", "hour", "hours": 60
        case "m", "min", "mins", "minute", "minutes": 1
        default: nil
        }
    }

    /// "1h", "1h30", "1h30m", "1.5h", "90m", "45min" → minutes.
    static func durationMinutes(_ word: String) -> Int? {
        let number = word.prefix { $0.isASCIIDigit || $0 == "." }
        let rest = String(word.dropFirst(number.count))
        guard let value = Double(number), !rest.isEmpty else { return nil }
        if let unit = unitMinutes(rest) { return Int(value * Double(unit)) }
        if rest.hasPrefix("h") {
            var tail = String(rest.dropFirst())
            if tail.hasSuffix("m") { tail.removeLast() }
            if let extra = Int(tail), extra < 60 { return Int(value) * 60 + extra }
        }
        return nil
    }

    /// Minutes after midnight for "9:30", "3pm", "17:00", or a bare hour when `allowBare` is set.
    /// Without am/pm, hours 1–6 are read as afternoon ("at 3" → 15:00) unless written with a leading zero.
    static func time(_ word: String, allowBare: Bool) -> Int? {
        var body = word
        var meridiem: String?
        if body.hasSuffix("am") || body.hasSuffix("pm") {
            meridiem = String(body.suffix(2))
            body.removeLast(2)
        }
        let pieces = body.split(separator: ":", omittingEmptySubsequences: false)
        guard pieces.count <= 2, let hourText = pieces.first, !hourText.isEmpty, hourText.count <= 2,
              hourText.allSatisfy(\.isASCIIDigit), var hour = Int(hourText) else { return nil }

        var minute = 0
        if pieces.count == 2 {
            guard pieces[1].count == 2, pieces[1].allSatisfy(\.isASCIIDigit), let value = Int(pieces[1]), value < 60 else { return nil }
            minute = value
        } else if meridiem == nil, !allowBare {
            return nil
        }

        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "pm", hour < 12 { hour += 12 }
            if meridiem == "am", hour == 12 { hour = 0 }
        } else {
            guard (0...23).contains(hour) else { return nil }
            if (1...6).contains(hour), !hourText.hasPrefix("0") { hour += 12 }
        }
        return hour * 60 + minute
    }

    /// "9-10am", "9:30-11", "14:00-15:30" → start and end minutes.
    static func timeRange(_ word: String) -> (start: Int, end: Int)? {
        let pieces = word.split(whereSeparator: { $0 == "-" || $0 == "–" }).map(String.init)
        guard pieces.count == 2 else { return nil }
        let isExplicit: (String) -> Bool = { $0.contains(":") || $0.hasSuffix("am") || $0.hasSuffix("pm") }
        guard isExplicit(pieces[0]) || isExplicit(pieces[1]) else { return nil }

        var startText = pieces[0]
        let endHasMeridiem = pieces[1].hasSuffix("am") || pieces[1].hasSuffix("pm")
        let startHasMeridiem = startText.hasSuffix("am") || startText.hasSuffix("pm")
        guard var end = time(pieces[1], allowBare: true) else { return nil }

        // "9-10am" means 9am: borrow the end's am/pm, unless that would put the start after the end.
        if endHasMeridiem, !startHasMeridiem {
            let borrowed = startText + pieces[1].suffix(2)
            if let candidate = time(borrowed, allowBare: true), candidate < end {
                startText = borrowed
            } else if pieces[1].hasSuffix("pm"), let morning = time(startText + "am", allowBare: true), morning < end {
                startText += "am"
            }
        }
        guard let start = time(startText, allowBare: true) else { return nil }
        if end <= start { end += 12 * 60 }
        guard end > start, end <= 24 * 60 else { return nil }
        return (start, end)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
