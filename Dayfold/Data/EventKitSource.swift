import AppKit
import EventKit

/// Reads and writes Apple Calendar events and Apple Reminders through EventKit.
@MainActor
final class EventKitSource {
    let store = EKEventStore()

    var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
            && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    /// Asks for full access to both Calendar and Reminders. Returns true only if both were granted.
    func requestAccess() async -> Bool {
        let events = (try? await store.requestFullAccessToEvents()) ?? false
        let reminders = (try? await store.requestFullAccessToReminders()) ?? false
        return events && reminders
    }

    var defaultCalendarID: String? { store.defaultCalendarForNewEvents?.calendarIdentifier }
    var defaultFolderID: String? { store.defaultCalendarForNewReminders()?.calendarIdentifier }

    func calendars() -> [PlannerCalendar] {
        store.calendars(for: .event)
            .map { PlannerCalendar(id: $0.calendarIdentifier, name: $0.title, colorHex: Self.hex($0.cgColor), isWritable: $0.allowsContentModifications) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func folders() -> [Folder] {
        store.calendars(for: .reminder)
            .map { Folder(id: $0.calendarIdentifier, name: $0.title, colorHex: Self.hex($0.cgColor)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Events

    func events(in interval: DateInterval) -> [PlannerEvent] {
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        return store.events(matching: predicate).map(Self.mapEvent)
    }

    /// - Parameter scope: For a repeating event, whether the change is for this occurrence or for it and
    ///   every later one. Choosing a different repeat rule always applies from this occurrence on.
    func save(_ event: PlannerEvent, scope: EventScope = .thisOnly) throws -> PlannerEvent {
        let existing = ekEvent(for: event)
        let item = existing ?? EKEvent(eventStore: store)
        var span: EKSpan = scope == .future ? .futureEvents : .thisEvent
        if event.repeatRule != Self.repeatRule(item.recurrenceRules), event.repeatRule != .custom {
            item.recurrenceRules = event.repeatRule.flatMap(Self.ekRule).map { [$0] }
            span = .futureEvents
        }
        item.title = event.title
        item.isAllDay = event.isAllDay
        item.startDate = event.start
        item.endDate = event.end
        item.location = event.location.isEmpty ? nil : event.location
        item.notes = event.notes.isEmpty ? nil : event.notes
        if item.calendar?.calendarIdentifier != event.calendarID {
            item.calendar = store.calendar(withIdentifier: event.calendarID) ?? store.defaultCalendarForNewEvents
        }
        // An event made here gets an alert, as one made in Calendar would, so the phone and watch speak
        // up too. Calendar's own default alert is not applied to events another app creates. An event
        // that already exists keeps whatever alerts it has: they move with it.
        if existing == nil, !event.isAllDay, let lead = Self.newEventAlertLead() {
            item.addAlarm(EKAlarm(relativeOffset: TimeInterval(-lead * 60)))
        }
        try store.save(item, span: span, commit: true)
        return Self.mapEvent(item)
    }

    func delete(_ event: PlannerEvent, scope: EventScope = .thisOnly) throws {
        guard let item = ekEvent(for: event) else { return }
        try store.remove(item, span: scope == .future ? .futureEvents : .thisEvent, commit: true)
    }

    /// Finds the exact occurrence an event was read from, so repeating events edit the right day.
    private func ekEvent(for event: PlannerEvent) -> EKEvent? {
        guard let sourceID = event.sourceID else { return nil }
        if let occurrence = event.occurrenceStart {
            let predicate = store.predicateForEvents(
                withStart: occurrence.addingTimeInterval(-1), end: occurrence.addingTimeInterval(86_400), calendars: nil
            )
            let match = store.events(matching: predicate).first {
                $0.eventIdentifier == sourceID && abs($0.startDate.timeIntervalSince(occurrence)) < 1
            }
            if let match { return match }
        }
        return store.event(withIdentifier: sourceID)
    }

    nonisolated static func mapEvent(_ item: EKEvent) -> PlannerEvent {
        let sourceID: String = item.eventIdentifier ?? UUID().uuidString
        let start: Date = item.startDate ?? Date()
        let end: Date = item.endDate ?? start
        return PlannerEvent(
            id: "\(sourceID)|\(Int(start.timeIntervalSinceReferenceDate))",
            title: item.title ?? "Untitled",
            start: start,
            end: end,
            isAllDay: item.isAllDay,
            calendarID: item.calendar?.calendarIdentifier ?? "",
            location: item.location ?? "",
            notes: item.notes ?? "",
            sourceID: sourceID,
            occurrenceStart: start,
            repeatRule: repeatRule(item.recurrenceRules)
        )
    }

    // MARK: Reminders

    /// Every open reminder, plus those completed in the last 30 days.
    func tasks() async -> [PlannerTask] {
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let done = store.predicateForCompletedReminders(
            withCompletionDateStarting: Date().addingTimeInterval(-30 * 86_400), ending: nil, calendars: nil
        )
        let openTasks = await fetch(open)
        let doneTasks = await fetch(done)
        return openTasks + doneTasks
    }

    private func fetch(_ predicate: NSPredicate) async -> [PlannerTask] {
        await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(Self.mapReminder))
            }
        }
    }

    func save(_ task: PlannerTask) throws -> PlannerTask {
        let item = (store.calendarItem(withIdentifier: task.id) as? EKReminder) ?? EKReminder(eventStore: store)
        item.title = task.title
        item.notes = task.notes.isEmpty ? nil : task.notes
        // A reminder only speaks up, here or on the phone, if it carries an alert: a due time alone is
        // silent. So a task with a time gets an alert at that time, and it follows the time around.
        let change = Self.alertChange(
            alerts: (item.alarms ?? []).map(\.absoluteDate),
            oldTime: Self.timedDue(item.dueDateComponents),
            // Ticking a task off leaves its alert be: a finished reminder is silent anyway, and one
            // that repeats needs its alert for the next time round.
            newTime: task.hasTime ? task.due : nil
        )
        let alarms = item.alarms ?? []
        for index in change.remove where alarms.indices.contains(index) { item.removeAlarm(alarms[index]) }
        if let date = change.add, Self.isWorthAlerting(at: date, repeats: task.repeatRule != nil) {
            item.addAlarm(EKAlarm(absoluteDate: date))
        }
        // The due date is only written when it has changed, so a reminder made on the phone keeps its
        // own (its time zone, say) when all that changed here was its name.
        if Self.dueNeedsWriting(existing: item.dueDateComponents, due: task.due, hasTime: task.hasTime) {
            item.dueDateComponents = task.due.map { Self.dueParts($0, hasTime: task.hasTime) }
        }
        if Self.priority(item.priority) != task.priority { item.priority = Self.ekPriority(task.priority) }
        if task.repeatRule != Self.repeatRule(item.recurrenceRules), task.repeatRule != .custom {
            // Reminders only repeats something that has a due date.
            item.recurrenceRules = task.due == nil ? nil : task.repeatRule.flatMap(Self.ekRule).map { [$0] }
        }
        if item.isCompleted != task.isDone { item.isCompleted = task.isDone }
        if item.calendar?.calendarIdentifier != task.folderID {
            item.calendar = store.calendar(withIdentifier: task.folderID) ?? store.defaultCalendarForNewReminders()
        }
        try store.save(item, commit: true)
        var saved = Self.mapReminder(item)
        saved.tags = task.tags
        saved.subtasks = task.subtasks
        saved.estimate = task.estimate
        return saved
    }

    /// The due date written to a reminder.
    ///
    /// A due time carries the time zone it was set in, as Reminders' own do: without one the time
    /// floats, and Reminders can't move the alert of a repeating reminder on to its next time. A
    /// due day has no time zone, so it stays the same day wherever you are.
    nonisolated static func dueParts(_ due: Date, hasTime: Bool, calendar: Calendar = .current) -> DateComponents {
        let fields: Set<Calendar.Component> = hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        var parts = calendar.dateComponents(fields, from: due)
        if hasTime { parts.timeZone = calendar.timeZone }
        return parts
    }

    /// Whether a reminder's due date differs from the one a task now has.
    ///
    /// A due time with no time zone (one written by an older Dayfold) is written again, in place,
    /// so it gains one.
    nonisolated static func dueNeedsWriting(existing: DateComponents?, due: Date?, hasTime: Bool) -> Bool {
        guard let existing else { return due != nil }
        guard let due, let current = Calendar.current.date(from: existing) else { return true }
        if existing.hour != nil, existing.timeZone == nil { return true }
        return (existing.hour != nil) != hasTime || abs(current.timeIntervalSince(due)) >= 1
    }

    /// The moment a reminder is due, if its due date has a time of day.
    nonisolated static func timedDue(_ parts: DateComponents?) -> Date? {
        guard let parts, parts.hour != nil else { return nil }
        return Calendar.current.date(from: parts)
    }

    /// What to do to a reminder's alerts when its due time is set.
    ///
    /// The alert that sits exactly on the due time is the one that goes with it (Reminders writes the
    /// same when a time is chosen there), so it is moved when the time moves and removed when the time
    /// goes. Any other alert was chosen by the person, and is left alone; a reminder that has one is
    /// not given another.
    /// - Parameter alerts: The fixed moment of each alert the reminder has, nil for one that is
    ///   relative or tied to a place.
    nonisolated static func alertChange(alerts: [Date?], oldTime: Date?, newTime: Date?) -> (remove: [Int], add: Date?) {
        func same(_ a: Date?, _ b: Date?) -> Bool {
            guard let a, let b else { return false }
            return abs(a.timeIntervalSince(b)) < 60
        }
        if alerts.contains(where: { same($0, newTime) }) {
            // Already alerting at the right moment; only a stale one for the old time needs to go.
            return (alerts.indices.filter { same(alerts[$0], oldTime) && !same(alerts[$0], newTime) }, nil)
        }
        let stale = alerts.indices.filter { same(alerts[$0], oldTime) }
        let hasOwn = alerts.count > stale.count
        return (stale, hasOwn ? nil : newTime)
    }

    /// Whether a time is worth an alert. One for a moment already gone goes off at once on every
    /// device, which is what happened to each half-typed time ("10:02", "10:05" on the way to 10:25 PM)
    /// while a time was being entered. A task that repeats keeps its alert, for the next time round.
    nonisolated static func isWorthAlerting(at date: Date, now: Date = Date(), repeats: Bool) -> Bool {
        repeats || date > now
    }

    /// How long before a new event its alert goes off, from Dayfold's notification settings; nil to
    /// leave new events without one.
    static func newEventAlertLead(defaults: UserDefaults = .standard) -> Int? {
        if defaults.object(forKey: newEventAlertsKey) as? Bool == false { return nil }
        guard let data = defaults.data(forKey: NotificationCoordinator.settingsKey),
              let settings = try? JSONDecoder().decode(NotificationSettings.self, from: data) else {
            return NotificationSettings().eventLeadMinutes
        }
        return max(0, settings.eventLeadMinutes)
    }

    nonisolated static let newEventAlertsKey = "appleNewEventAlerts"
    nonisolated static let backfillKey = "appleReminderAlertsAdded"

    /// Gives an alert to every open reminder that has a time still ahead and no alert at all: the ones
    /// saved before Dayfold wrote alerts. Returns how many were changed.
    func addMissingAlerts(now: Date = Date()) async -> Int {
        let open = store.predicateForIncompleteReminders(withDueDateStarting: now, ending: nil, calendars: nil)
        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: open) { continuation.resume(returning: $0 ?? []) }
        }
        var changed = 0
        for item in reminders where (item.alarms ?? []).isEmpty && item.calendar?.allowsContentModifications != false {
            guard let due = Self.timedDue(item.dueDateComponents), due > now else { continue }
            item.addAlarm(EKAlarm(absoluteDate: due))
            if (try? store.save(item, commit: false)) != nil { changed += 1 }
        }
        if changed > 0 {
            do { try store.commit() } catch { store.reset(); return 0 }
        }
        return changed
    }

    func delete(_ task: PlannerTask) throws {
        guard let item = store.calendarItem(withIdentifier: task.id) as? EKReminder else { return }
        try store.remove(item, commit: true)
    }

    func createFolder(name: String, colorHex: String) throws -> Folder {
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.title = name
        list.cgColor = Self.cgColor(hex: colorHex)
        list.source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first { $0.sourceType == .local }
        try store.saveCalendar(list, commit: true)
        return Folder(id: list.calendarIdentifier, name: name, colorHex: colorHex)
    }

    nonisolated static func mapReminder(_ item: EKReminder) -> PlannerTask {
        var due: Date?
        var hasTime = false
        if let parts = item.dueDateComponents {
            due = Calendar.current.date(from: parts)
            hasTime = parts.hour != nil
        }
        return PlannerTask(
            id: item.calendarItemIdentifier,
            title: item.title ?? "Untitled",
            notes: item.notes ?? "",
            due: due,
            hasTime: hasTime,
            isDone: item.isCompleted,
            completedAt: item.completionDate,
            priority: priority(item.priority),
            folderID: item.calendar?.calendarIdentifier ?? "",
            repeatRule: repeatRule(item.recurrenceRules)
        )
    }

    // MARK: Conversions

    /// Dayfold's name for an Apple repeat pattern, `.custom` for one it has no name for, nil for none.
    nonisolated static func repeatRule(_ rules: [EKRecurrenceRule]?) -> RepeatRule? {
        guard let rule = rules?.first else { return nil }
        guard rules?.count == 1 else { return .custom }
        let days = Set((rule.daysOfTheWeek ?? []).map(\.dayOfTheWeek))
        let isPlain = (rule.daysOfTheMonth ?? []).count <= 1 && (rule.setPositions ?? []).isEmpty
            && (rule.monthsOfTheYear ?? []).count <= 1 && (rule.weeksOfTheYear ?? []).isEmpty
            && (rule.daysOfTheYear ?? []).isEmpty
            && !(rule.daysOfTheWeek ?? []).contains { $0.weekNumber != 0 }
        guard isPlain else { return .custom }
        switch (rule.frequency, rule.interval) {
        case (.daily, 1) where days.isEmpty: return .daily
        case (.weekly, 1) where days == weekdaySet: return .weekdays
        case (.weekly, 1) where days.count <= 1: return .weekly
        case (.weekly, 2) where days.count <= 1: return .biweekly
        case (.monthly, 1) where days.isEmpty: return .monthly
        case (.yearly, 1) where days.isEmpty: return .yearly
        default: return .custom
        }
    }

    nonisolated static func ekRule(_ rule: RepeatRule) -> EKRecurrenceRule? {
        switch rule {
        case .daily: EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        case .weekdays:
            EKRecurrenceRule(
                recurrenceWith: .weekly, interval: 1,
                daysOfTheWeek: [EKWeekday.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) },
                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil
            )
        case .weekly: EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        case .biweekly: EKRecurrenceRule(recurrenceWith: .weekly, interval: 2, end: nil)
        case .monthly: EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
        case .yearly: EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        case .custom: nil
        }
    }

    private nonisolated static let weekdaySet: Set<EKWeekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]

    /// EventKit uses 1–4 for high, 5 for medium, 6–9 for low and 0 for none.
    nonisolated static func priority(_ value: Int) -> Priority {
        switch value {
        case 1...4: .high
        case 5: .medium
        case 6...9: .low
        default: .none
        }
    }

    nonisolated static func ekPriority(_ priority: Priority) -> Int {
        switch priority {
        case .none: 0
        case .low: 9
        case .medium: 5
        case .high: 1
        }
    }

    nonisolated static func hex(_ color: CGColor?) -> String {
        guard let color, let rgb = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return "#8D8D8D" }
        return String(format: "#%02X%02X%02X", Int(round(rgb.redComponent * 255)), Int(round(rgb.greenComponent * 255)), Int(round(rgb.blueComponent * 255)))
    }

    nonisolated static func cgColor(hex: String) -> CGColor {
        var text = hex
        if text.hasPrefix("#") { text.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: text).scanHexInt64(&value)
        return CGColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1
        )
    }
}
