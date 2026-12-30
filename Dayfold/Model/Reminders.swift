import Foundation

/// A moment offered for a reminder with one click: "In 1 hour", "This evening", "Tomorrow", "Monday".
struct ReminderMoment: Identifiable, Equatable {
    var label: String
    var date: Date

    var id: String { "\(label) \(date.formatted(date: .omitted, time: .shortened))" }

    static func choices(now: Date = Date(), calendar: Calendar = .current) -> [ReminderMoment] {
        let today = calendar.startOfDay(for: now)
        func at(_ hour: Int, daysAhead: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: daysAhead, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        let inAnHour = DayPlanner.roundedUp(now.addingTimeInterval(3_600), step: 5)
        let morning = ReminderMoment(label: "Tomorrow", date: at(9, daysAhead: 1))
        // This evening while it is further off than that hour; after that, tomorrow's.
        let evening = at(18, daysAhead: 0)
        let middle = evening > inAnHour
            ? [ReminderMoment(label: "This evening", date: evening), morning]
            : [morning, ReminderMoment(label: "Tomorrow", date: at(18, daysAhead: 1))]
        // The coming Monday, or a week from today when that is today or tomorrow.
        let untilMonday = (2 - calendar.component(.weekday, from: today) + 7) % 7
        let later = untilMonday > 1
            ? ReminderMoment(label: "Monday", date: at(9, daysAhead: untilMonday))
            : ReminderMoment(label: "Next week", date: at(9, daysAhead: 7))
        return [ReminderMoment(label: "In 1 hour", date: inAnHour)] + middle + [later]
    }
}

extension ParsedEntry {
    /// Whether adding this makes something that speaks up: a task with a time.
    var isReminder: Bool { kind == .task && day != nil && minutes != nil }

    /// When its alert goes off; nil when there is none.
    func alertDate(calendar: Calendar = .current) -> Date? {
        guard isReminder, let start = start(calendar: calendar) else { return nil }
        return start.addingTimeInterval(Double(-(alertBefore ?? 0) * 60))
    }

    /// Whether that moment has already gone, which leaves it silent. One that repeats speaks up the
    /// next time round.
    func alertHasPassed(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard repeatRule == nil, let alert = alertDate(calendar: calendar) else { return false }
        return alert <= now
    }

    /// What to say once it has been added: "You'll be reminded tomorrow at 9:00 AM". nil when it is not
    /// a reminder.
    /// - Parameter isHeard: Whether alerts for tasks are switched on.
    func reminderConfirmation(isHeard: Bool = true, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let alert = alertDate(calendar: calendar) else { return nil }
        if alertHasPassed(now: now, calendar: calendar) { return "Added. That moment has passed, so no alert will come" }
        guard isHeard else { return "Added, but Dayfold's alerts are off" }
        // A repeating one whose first alert has gone speaks up next time.
        guard alert > now else { return "Added. You'll be reminded the next time it's due" }
        let day = DayText.relative(alert, now: now)
        let inSentence = ["Today", "Tomorrow"].contains(day) ? day.lowercased() : "on \(day)"
        return "You'll be reminded \(inSentence) at \(DayText.time(alert))"
    }
}

extension EntryChoices {
    /// Makes a reminder of what is being added. A time the line already gives is kept; without one it
    /// starts at the next half hour today, or at 9 in the morning on another day. A day already gone
    /// has nothing left to be reminded of, so it starts from today instead.
    mutating func startReminder(for entry: ParsedEntry, now: Date = Date(), calendar: Calendar = .current) {
        kind = .task
        guard entry.day == nil || entry.minutes == nil else { return }
        let today = calendar.startOfDay(for: now)
        var day = max(entry.day ?? today, today)
        var minutes = 9 * 60
        if calendar.isDate(day, inSameDayAs: now) {
            let parts = calendar.dateComponents([.hour, .minute], from: now)
            let next = Self.nextHalfHour(after: now, calendar: calendar)
            if next > (parts.hour ?? 0) * 60 + (parts.minute ?? 0) {
                minutes = next
            } else {
                // The last half hour of the day: tomorrow morning is next.
                day = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            }
        }
        self.day = .some(day)
        self.minutes = .some(minutes)
    }

    mutating func setReminder(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        day = .some(calendar.startOfDay(for: date))
        minutes = .some((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        kind = .task
    }

    /// Takes the reminder away again. What the line itself says counts once more, so "Dentist 3pm" is
    /// back to being an event; a task gives up its time too, as a task with a time alerts.
    /// - Parameter typed: The line as it reads without any picks.
    mutating func clearReminder(typed: ParsedEntry) {
        day = nil
        minutes = typed.kind == .task && typed.minutes != nil ? .some(nil) : nil
        alertBefore = nil
        kind = nil
    }
}
