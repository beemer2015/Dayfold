import Foundation

/// What the person chose under Settings › Notifications. Kept as JSON in UserDefaults (key
/// "notificationSettings"), never in planner.json, so saved plans are untouched by this feature.
struct NotificationSettings: Codable, Equatable {
    /// The master switch. Off until the person turns it on, which is also when permission is asked for.
    var isEnabled = false
    /// nil means "use the default for where events and tasks live": on for This Mac, off for Apple
    /// Calendar and Reminders, whose own apps may already alert.
    var taskAlerts: Bool?
    var eventAlerts: Bool?
    /// Minutes into the day at which tasks with a date but no time alert.
    var untimedTaskMinutes = 9 * 60
    var eventLeadMinutes = 10
    var morningBrief = true
    var morningBriefMinutes = 8 * 60
    var habitNudge = true
    var habitNudgeMinutes = 20 * 60
    var snoozeMinutes = 60
    /// The Dock badge needs no notification permission, so it has its own switch.
    var dockBadge = false

    init() {}

    /// Every key is optional on disk, so a blob written by an older or newer build still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationSettings()
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? d.isEnabled
        taskAlerts = try c.decodeIfPresent(Bool.self, forKey: .taskAlerts)
        eventAlerts = try c.decodeIfPresent(Bool.self, forKey: .eventAlerts)
        untimedTaskMinutes = try c.decodeIfPresent(Int.self, forKey: .untimedTaskMinutes) ?? d.untimedTaskMinutes
        eventLeadMinutes = try c.decodeIfPresent(Int.self, forKey: .eventLeadMinutes) ?? d.eventLeadMinutes
        morningBrief = try c.decodeIfPresent(Bool.self, forKey: .morningBrief) ?? d.morningBrief
        morningBriefMinutes = try c.decodeIfPresent(Int.self, forKey: .morningBriefMinutes) ?? d.morningBriefMinutes
        habitNudge = try c.decodeIfPresent(Bool.self, forKey: .habitNudge) ?? d.habitNudge
        habitNudgeMinutes = try c.decodeIfPresent(Int.self, forKey: .habitNudgeMinutes) ?? d.habitNudgeMinutes
        snoozeMinutes = try c.decodeIfPresent(Int.self, forKey: .snoozeMinutes) ?? d.snoozeMinutes
        dockBadge = try c.decodeIfPresent(Bool.self, forKey: .dockBadge) ?? d.dockBadge
    }

    func alertsForTasks(in mode: StorageMode?) -> Bool { taskAlerts ?? (mode != .apple) }
    func alertsForEvents(in mode: StorageMode?) -> Bool { eventAlerts ?? (mode != .apple) }
}

enum NotificationPermission: Equatable {
    case notDetermined, denied, authorized
}

/// What Settings should say about notifications right now.
enum NotificationStatus: Equatable {
    /// Switched off in Dayfold.
    case off
    /// `--demo` or a test run: nothing is ever handed to macOS.
    case demo
    /// Switched on, macOS has asked, and the person hasn't answered yet.
    case waiting
    /// Switched on in Dayfold but refused in System Settings.
    case denied
    case active

    static func resolve(isEnabled: Bool, permission: NotificationPermission, isLive: Bool) -> NotificationStatus {
        guard isEnabled else { return .off }
        guard isLive else { return .demo }
        switch permission {
        case .authorized: return .active
        case .denied: return .denied
        case .notDetermined: return .waiting
        }
    }
}

/// One alert Dayfold wants macOS to show. Plain data, so the plan can be compared and tested.
struct PlannedNotification: Identifiable, Equatable {
    enum Kind: String {
        case taskDue, taskSnooze, taskDigest, event, morningBrief, habitNudge
    }

    /// Also the system request identifier, so re-adding the same alert replaces it.
    var id: String
    var kind: Kind
    var fireDate: Date
    var title: String
    var body: String
    var taskID: String?
    var eventID: String?

    /// Only single-task alerts carry the Complete and Snooze buttons.
    var hasTaskActions: Bool { kind == .taskDue || kind == .taskSnooze }

    var symbol: String {
        switch kind {
        case .taskDue, .taskDigest: "checkmark.circle"
        case .taskSnooze: "zzz"
        case .event: "calendar"
        case .morningBrief: "sun.max"
        case .habitNudge: "flame"
        }
    }

    /// Travels with the alert and comes back when the person acts on it.
    var userInfo: [String: String] {
        var info = ["kind": kind.rawValue]
        if let taskID { info["taskID"] = taskID }
        if let eventID { info["eventID"] = eventID }
        return info
    }
}

/// Where a click on an alert should take the person.
enum NotificationRoute: Equatable {
    case task(String), event(String), today, habits
}

/// What a response to an alert asks Dayfold to do.
enum NotificationIntent: Equatable {
    case complete(taskID: String)
    case snooze(taskID: String)
    case open(NotificationRoute)
    case none
}

/// Decides which alerts should exist. A pure function of the data, the settings and the clock.
enum NotificationPlanner {
    /// How far ahead alerts are handed to macOS. Dayfold re-plans whenever anything changes.
    static let horizonDays = 7
    /// Kept well under the 64 pending requests iOS documents; macOS states no number.
    static let maxPending = 48
    /// More untimed tasks than this on one day become a single "5 tasks due today" alert.
    static let digestThreshold = 3
    static let identifierPrefix = "dayfold."

    static let completeAction = "dayfold.complete"
    static let snoozeAction = "dayfold.snooze"
    /// The live client maps the system's "clicked the alert itself" identifier to this.
    static let openAction = "dayfold.open"
    static let taskCategory = "dayfold.task"
    static let infoCategory = "dayfold.info"

    struct Input {
        var tasks: [PlannerTask] = []
        var events: [PlannerEvent] = []
        var habits: [Habit] = []
        var hiddenCalendarIDs: Set<String> = []
        var settings = NotificationSettings()
        var mode: StorageMode? = .local
        /// Task id to the moment a snoozed alert should come back.
        var snoozes: [String: Date] = [:]
        var now: Date
        var calendar: Calendar = .current
    }

    /// Every alert due after `now` and within the horizon, soonest first, at most `maxPending`.
    static func plan(_ input: Input) -> [PlannedNotification] {
        let settings = input.settings
        guard settings.isEnabled else { return [] }
        let calendar = input.calendar
        let now = input.now
        let today = calendar.startOfDay(for: now)
        guard let horizon = calendar.date(byAdding: .day, value: horizonDays, to: now) else { return [] }
        func inWindow(_ date: Date) -> Bool { date > now && date <= horizon }
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        var planned: [PlannedNotification] = []
        let open = input.tasks.filter { !$0.isDone }

        if settings.alertsForTasks(in: input.mode) {
            for task in open where task.hasTime {
                guard let fire = task.alertDate, inWindow(fire) else { continue }
                let lead = max(0, task.alertBefore ?? 0)
                let due = task.due ?? fire
                // The day as it is called when the alert comes, which can be days after this is planned.
                let body = lead == 0 ? "Due now" : lead >= 1_440 ? "Due \(DayText.inSentence(due, now: fire)) at \(DayText.time(due))"
                    : "Due in \(DayText.duration(minutes: lead))"
                planned.append(PlannedNotification(
                    id: "\(identifierPrefix)task.\(task.id)", kind: .taskDue, fireDate: fire,
                    title: task.title, body: body, taskID: task.id
                ))
            }
            let untimed = Dictionary(grouping: open.filter { !$0.hasTime && $0.due != nil }) {
                calendar.startOfDay(for: $0.due ?? now)
            }
            for (dueDay, tasks) in untimed {
                guard let fire = time(settings.untimedTaskMinutes, on: dueDay, calendar: calendar), inWindow(fire) else { continue }
                let sorted = TaskGrouping.sorted(tasks)
                if sorted.count > digestThreshold {
                    let names = sorted.prefix(3).map(\.title).joined(separator: ", ")
                    planned.append(PlannedNotification(
                        id: "\(identifierPrefix)tasks.\(dayKey(dueDay, calendar: calendar))", kind: .taskDigest, fireDate: fire,
                        title: "\(sorted.count) tasks due today", body: "\(names) and \(sorted.count - 3) more"
                    ))
                } else {
                    for task in sorted {
                        planned.append(PlannedNotification(
                            id: "\(identifierPrefix)task.\(task.id)", kind: .taskDue, fireDate: fire,
                            title: task.title, body: "Due today", taskID: task.id
                        ))
                    }
                }
            }
        }

        // A snoozed alert comes back even if task alerts were switched off in the meantime.
        for task in open {
            guard let until = input.snoozes[task.id], inWindow(until) else { continue }
            planned.append(PlannedNotification(
                id: "\(identifierPrefix)snooze.\(task.id)", kind: .taskSnooze, fireDate: until,
                title: task.title, body: "Snoozed reminder", taskID: task.id
            ))
        }

        let visibleEvents = input.events.filter { !input.hiddenCalendarIDs.contains($0.calendarID) }
        if settings.alertsForEvents(in: input.mode) {
            let lead = max(0, settings.eventLeadMinutes)
            for event in visibleEvents where !event.isAllDay {
                let fire = event.start.addingTimeInterval(Double(-lead * 60))
                guard inWindow(fire) else { continue }
                var body = lead == 0 ? "Starting now" : "Starts in \(DayText.duration(minutes: lead))"
                if !event.location.isEmpty { body += " · \(event.location)" }
                planned.append(PlannedNotification(
                    id: "\(identifierPrefix)event.\(event.id)", kind: .event, fireDate: fire,
                    title: event.title, body: body, eventID: event.id
                ))
            }
        }

        for offset in 0..<horizonDays {
            let start = day(offset), end = day(offset + 1)
            if settings.morningBrief, let fire = time(settings.morningBriefMinutes, on: start, calendar: calendar), inWindow(fire) {
                let events = visibleEvents.filter { $0.start < end && $0.end > start }.count
                let dueThatDay = open.filter { ($0.due ?? .distantFuture) >= start && ($0.due ?? .distantFuture) < end }.count
                let overdue = open.filter { ($0.due ?? .distantFuture) < start }.count
                if let body = briefBody(events: events, tasks: dueThatDay, overdue: overdue) {
                    planned.append(PlannedNotification(
                        id: "\(identifierPrefix)brief.\(dayKey(start, calendar: calendar))", kind: .morningBrief, fireDate: fire,
                        title: "Your day", body: body
                    ))
                }
            }
            if settings.habitNudge, let fire = time(settings.habitNudgeMinutes, on: start, calendar: calendar), inWindow(fire) {
                let key = dayKey(start, calendar: calendar)
                let stillOpen = input.habits.filter { !$0.completions.contains(key) }
                if let body = habitBody(stillOpen.map(\.name)) {
                    planned.append(PlannedNotification(
                        id: "\(identifierPrefix)habits.\(key)", kind: .habitNudge, fireDate: fire,
                        title: stillOpen.count == 1 ? "1 habit still open" : "\(stillOpen.count) habits still open", body: body
                    ))
                }
            }
        }

        planned.sort { $0.fireDate != $1.fireDate ? $0.fireDate < $1.fireDate : $0.id < $1.id }
        return Array(planned.prefix(maxPending))
    }

    /// "3 events, 5 tasks today, 1 overdue". nil when there is nothing to say.
    static func briefBody(events: Int, tasks: Int, overdue: Int) -> String? {
        var parts: [String] = []
        if events > 0 { parts.append(events == 1 ? "1 event" : "\(events) events") }
        if tasks > 0 { parts.append(tasks == 1 ? "1 task today" : "\(tasks) tasks today") }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func habitBody(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? "\(shown) and \(names.count - 3) more" : shown
    }

    /// Open tasks due today or earlier: the same number the menu bar shows.
    static func badgeCount(tasks: [PlannerTask], now: Date, calendar: Calendar = .current) -> Int {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return tasks.filter { !$0.isDone && ($0.due ?? .distantFuture) < tomorrow }.count
    }

    /// Drops snoozes that have fired or whose task is finished. A task that is missing from `tasks`
    /// counts as gone only when `missingMeansGone` is true: in Apple mode the list is empty (or still
    /// holds the plans stored on this Mac) for a moment after launch, and a snooze must survive that.
    static func prunedSnoozes(_ snoozes: [String: Date], tasks: [PlannerTask], now: Date, missingMeansGone: Bool) -> [String: Date] {
        let known = Dictionary(tasks.map { ($0.id, $0.isDone) }, uniquingKeysWith: { a, _ in a })
        return snoozes.filter { id, until in
            guard until > now else { return false }
            guard let isDone = known[id] else { return !missingMeansGone }
            return !isDone
        }
    }

    /// What to change in the system's pending list to make it match the plan. Requests that are not
    /// Dayfold's are left alone; an alert is re-added only if it is missing or its content changed.
    static func changes(
        pendingIDs: [String], synced: [String: PlannedNotification], plan: [PlannedNotification]
    ) -> (remove: [String], add: [PlannedNotification]) {
        let wanted = Set(plan.map(\.id))
        let pending = Set(pendingIDs)
        let remove = pendingIDs.filter { $0.hasPrefix(identifierPrefix) && !wanted.contains($0) }
        let add = plan.filter { !pending.contains($0.id) || synced[$0.id] != $0 }
        return (remove, add)
    }

    /// Delivered task alerts whose task has since been finished (or, when `missingMeansGone`, deleted),
    /// to clear from Notification Centre. See `prunedSnoozes` for why a missing task is not always gone.
    static func staleDelivered(_ deliveredIDs: [String], tasks: [PlannerTask], missingMeansGone: Bool) -> [String] {
        let known = Dictionary(tasks.map { ($0.id, $0.isDone) }, uniquingKeysWith: { a, _ in a })
        return deliveredIDs.filter { id in
            for kind in ["task.", "snooze."] where id.hasPrefix(identifierPrefix + kind) {
                return known[String(id.dropFirst(identifierPrefix.count + kind.count))] ?? missingMeansGone
            }
            return false
        }
    }

    static func intent(action: String, userInfo: [String: String]) -> NotificationIntent {
        let kind = userInfo["kind"].flatMap(PlannedNotification.Kind.init(rawValue:))
        switch action {
        case completeAction:
            return userInfo["taskID"].map { .complete(taskID: $0) } ?? .none
        case snoozeAction:
            return userInfo["taskID"].map { .snooze(taskID: $0) } ?? .none
        case openAction:
            switch kind {
            case .taskDue, .taskSnooze: return userInfo["taskID"].map { .open(.task($0)) } ?? .open(.today)
            case .event: return userInfo["eventID"].map { .open(.event($0)) } ?? .open(.today)
            case .habitNudge: return .open(.habits)
            case .taskDigest, .morningBrief, nil: return .open(.today)
            }
        default:
            return .none
        }
    }

    /// yyyy-MM-dd in the given calendar. Matches `Date.dayKey`, which always uses the current calendar.
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The given clock time (minutes after midnight) on a day.
    static func time(_ minutes: Int, on day: Date, calendar: Calendar) -> Date? {
        let clamped = min(max(minutes, 0), 24 * 60 - 1)
        return calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: calendar.startOfDay(for: day))
    }

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
