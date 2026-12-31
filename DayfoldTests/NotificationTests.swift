import UserNotifications
import XCTest
@testable import Dayfold

final class NotificationPlannerTests: XCTestCase {
    /// A fixed calendar and clock, so nothing here depends on when or where the tests run.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// A moment `day` days after Tuesday 1 December 2026, at the given UTC time.
    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 1 + day, hour: hour, minute: minute))!
    }

    private var now: Date { at(0, 7) }

    private func enabled(_ change: (inout NotificationSettings) -> Void = { _ in }) -> NotificationSettings {
        var settings = NotificationSettings()
        settings.isEnabled = true
        settings.morningBrief = false
        settings.habitNudge = false
        change(&settings)
        return settings
    }

    private func plan(
        tasks: [PlannerTask] = [], events: [PlannerEvent] = [], habits: [Habit] = [], hidden: Set<String> = [],
        settings: NotificationSettings? = nil, mode: StorageMode? = .local, snoozes: [String: Date] = [:], now: Date? = nil
    ) -> [PlannedNotification] {
        NotificationPlanner.plan(.init(
            tasks: tasks, events: events, habits: habits, hiddenCalendarIDs: hidden, settings: settings ?? enabled(),
            mode: mode, snoozes: snoozes, now: now ?? self.now, calendar: calendar
        ))
    }

    private func task(_ title: String, id: String? = nil, due: Date?, hasTime: Bool = false, isDone: Bool = false) -> PlannerTask {
        PlannerTask(id: id ?? title, title: title, due: due, hasTime: hasTime, isDone: isDone, folderID: "f")
    }

    private func event(_ title: String, start: Date, minutes: Int = 60, allDay: Bool = false, calendarID: String = "c", location: String = "") -> PlannerEvent {
        PlannerEvent(id: title, title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60), isAllDay: allDay, calendarID: calendarID, location: location)
    }

    // MARK: Tasks

    func testNothingIsPlannedWhileSwitchedOff() {
        var settings = NotificationSettings()
        settings.morningBrief = true
        XCTAssertFalse(settings.isEnabled)
        XCTAssertTrue(plan(tasks: [task("a", due: at(0, 17), hasTime: true)], settings: settings).isEmpty)
    }

    func testTimedTaskAlertsAtItsDueTime() throws {
        let planned = plan(tasks: [task("Book train tickets", id: "t1", due: at(0, 17), hasTime: true)])
        XCTAssertEqual(planned.count, 1)
        let alert = try XCTUnwrap(planned.first)
        XCTAssertEqual(alert.id, "dayfold.task.t1")
        XCTAssertEqual(alert.kind, .taskDue)
        XCTAssertEqual(alert.fireDate, at(0, 17))
        XCTAssertEqual(alert.title, "Book train tickets")
        XCTAssertEqual(alert.body, "Due now")
        XCTAssertEqual(alert.taskID, "t1")
        XCTAssertTrue(alert.hasTaskActions)
        XCTAssertEqual(alert.userInfo, ["kind": "taskDue", "taskID": "t1"])
    }

    func testATaskCanAlertBeforeItsTime() throws {
        var early = task("Leave for the airport", id: "t2", due: at(0, 17), hasTime: true)
        early.alertBefore = 30
        var dayAhead = task("Renew passport", id: "t3", due: at(2, 10), hasTime: true)
        dayAhead.alertBefore = 1_440
        var daysAhead = task("Send the parcel", id: "t4", due: at(5, 10), hasTime: true)
        daysAhead.alertBefore = 3 * 1_440
        let planned = plan(tasks: [early, dayAhead, daysAhead])
        let first = try XCTUnwrap(planned.first { $0.taskID == "t2" })
        XCTAssertEqual(first.fireDate, at(0, 16, 30))
        XCTAssertEqual(first.body, "Due in 30 min")
        let second = try XCTUnwrap(planned.first { $0.taskID == "t3" })
        XCTAssertEqual(second.fireDate, at(1, 10))
        XCTAssertEqual(second.body, "Due tomorrow at \(DayText.time(at(2, 10)))", "as it is on the day of the alert")
        let weekday = at(5, 10).formatted(.dateTime.weekday(.wide))
        XCTAssertEqual(planned.first { $0.taskID == "t4" }?.body, "Due \(weekday) at \(DayText.time(at(5, 10)))")
        // An alert whose moment has passed is not given, even though the task itself is still ahead.
        var late = task("Soon", due: at(0, 7, 20), hasTime: true)
        late.alertBefore = 60
        XCTAssertTrue(plan(tasks: [late]).isEmpty)
    }

    func testAlertChoicesReadNaturally() {
        XCTAssertEqual(PlannerTask.alertLabel(nil), "At the time")
        XCTAssertEqual(PlannerTask.alertLabel(0), "At the time")
        XCTAssertEqual(PlannerTask.alertLabel(5), "5 minutes before")
        XCTAssertEqual(PlannerTask.alertLabel(60), "1 hour before")
        XCTAssertEqual(PlannerTask.alertLabel(120), "2 hours before")
        XCTAssertEqual(PlannerTask.alertLabel(1_440), "1 day before")
        var untimed = task("Someday", due: at(1))
        untimed.alertBefore = 15
        XCTAssertNil(untimed.alertDate, "only a task with a time alerts at a time")
    }

    func testPastDoneFarOffAndUndatedTasksGetNoAlert() {
        let planned = plan(tasks: [
            task("earlier today", due: at(0, 6), hasTime: true),
            task("exactly now", due: now, hasTime: true),
            task("done", due: at(0, 17), hasTime: true, isDone: true),
            task("beyond the horizon", due: at(8, 9), hasTime: true),
            task("someday", due: nil),
        ])
        XCTAssertTrue(planned.isEmpty)
    }

    func testUntimedTaskAlertsAtTheChosenHour() {
        let tasks = [task("today", due: at(0)), task("tomorrow", due: at(1))]
        let planned = plan(tasks: tasks, settings: enabled { $0.untimedTaskMinutes = 9 * 60 + 30 })
        XCTAssertEqual(planned.map(\.id), ["dayfold.task.today", "dayfold.task.tomorrow"])
        XCTAssertEqual(planned.map(\.fireDate), [at(0, 9, 30), at(1, 9, 30)])
        XCTAssertEqual(planned.map(\.body), ["Due today", "Due today"])

        // Once that hour has passed, today's untimed tasks stay quiet.
        let later = plan(tasks: tasks, settings: enabled { $0.untimedTaskMinutes = 9 * 60 + 30 }, now: at(0, 10))
        XCTAssertEqual(later.map(\.id), ["dayfold.task.tomorrow"])
    }

    func testManyUntimedTasksOnOneDayBecomeOneAlert() throws {
        let tasks = ["Delta", "Alpha", "Charlie", "Bravo"].map { task($0, due: at(0)) }
        let planned = plan(tasks: tasks)
        XCTAssertEqual(planned.count, 1)
        let digest = try XCTUnwrap(planned.first)
        XCTAssertEqual(digest.id, "dayfold.tasks.2026-12-01")
        XCTAssertEqual(digest.kind, .taskDigest)
        XCTAssertEqual(digest.title, "4 tasks due today")
        XCTAssertEqual(digest.body, "Alpha, Bravo, Charlie and 1 more")
        XCTAssertFalse(digest.hasTaskActions)
        XCTAssertNil(digest.taskID)

        // Three or fewer keep their own alerts, each with Complete and Snooze.
        XCTAssertEqual(plan(tasks: Array(tasks.prefix(3))).map(\.kind), [.taskDue, .taskDue, .taskDue])
    }

    func testTaskAlertsCanBeSwitchedOff() {
        let tasks = [task("a", due: at(0, 17), hasTime: true), task("b", due: at(0))]
        XCTAssertTrue(plan(tasks: tasks, settings: enabled { $0.taskAlerts = false }).isEmpty)
    }

    // MARK: Snooze

    func testSnoozeReAlertsWithoutMovingTheTask() throws {
        let due = at(0, 6)
        let tasks = [task("Call Sam", id: "t1", due: due, hasTime: true)]
        let planned = plan(tasks: tasks, snoozes: ["t1": at(0, 8)])
        XCTAssertEqual(planned.count, 1)
        let alert = try XCTUnwrap(planned.first)
        XCTAssertEqual(alert.id, "dayfold.snooze.t1")
        XCTAssertEqual(alert.kind, .taskSnooze)
        XCTAssertEqual(alert.fireDate, at(0, 8))
        XCTAssertEqual(alert.body, "Snoozed reminder")
        XCTAssertTrue(alert.hasTaskActions)
        XCTAssertEqual(tasks[0].due, due)

        // Finished tasks, snoozes that have already fired and unknown tasks produce nothing.
        XCTAssertTrue(plan(tasks: [task("Call Sam", id: "t1", due: due, hasTime: true, isDone: true)], snoozes: ["t1": at(0, 8)]).isEmpty)
        XCTAssertTrue(plan(tasks: tasks, snoozes: ["t1": at(0, 6, 30)]).isEmpty)
        XCTAssertTrue(plan(tasks: tasks, snoozes: ["gone": at(0, 8)]).isEmpty)
        // A snooze still comes back if task alerts were switched off afterwards.
        XCTAssertEqual(plan(tasks: tasks, settings: enabled { $0.taskAlerts = false }, snoozes: ["t1": at(0, 8)]).count, 1)
    }

    func testSnoozesArePruned() {
        let tasks = [task("open", due: nil), task("done", due: nil, isDone: true)]
        let snoozes = ["open": at(0, 8), "done": at(0, 8), "gone": at(0, 8)]
        XCTAssertEqual(NotificationPlanner.prunedSnoozes(snoozes, tasks: tasks, now: now, missingMeansGone: true), ["open": at(0, 8)])
        XCTAssertTrue(NotificationPlanner.prunedSnoozes(snoozes, tasks: tasks, now: at(0, 8), missingMeansGone: true).isEmpty)
    }

    /// In Apple mode the task list is empty, or still the one stored on this Mac, until Reminders answers.
    func testSnoozesSurviveWhileTasksHaveNotLoaded() {
        let snoozes = ["reminder": at(0, 8), "done": at(0, 8), "fired": at(0, 6)]
        XCTAssertEqual(NotificationPlanner.prunedSnoozes(snoozes, tasks: [], now: now, missingMeansGone: false), ["reminder": at(0, 8), "done": at(0, 8)])
        let loaded = [task("reminder", due: nil), task("done", due: nil, isDone: true), task("local leftover", due: nil)]
        XCTAssertEqual(NotificationPlanner.prunedSnoozes(snoozes, tasks: loaded, now: now, missingMeansGone: false), ["reminder": at(0, 8)])
    }

    // MARK: Events

    func testEventAlertComesBeforeTheStart() {
        let events = [
            event("Design review", start: at(0, 11), location: "Room 4B"),
            event("Offsite", start: at(0), minutes: 24 * 60 - 1, allDay: true),
            event("Hidden", start: at(0, 12), calendarID: "hidden"),
            event("Too soon", start: at(0, 7, 5)),
            event("Under way", start: at(0, 6, 30)),
        ]
        let planned = plan(events: events, hidden: ["hidden"])
        XCTAssertEqual(planned.map(\.id), ["dayfold.event.Design review"])
        XCTAssertEqual(planned.first?.fireDate, at(0, 10, 50))
        XCTAssertEqual(planned.first?.body, "Starts in 10 min · Room 4B")
        XCTAssertEqual(planned.first?.eventID, "Design review")
        XCTAssertEqual(planned.first?.hasTaskActions, false)

        let atStart = plan(events: [event("Stand-up", start: at(0, 9, 30))], settings: enabled { $0.eventLeadMinutes = 0 })
        XCTAssertEqual(atStart.first?.fireDate, at(0, 9, 30))
        XCTAssertEqual(atStart.first?.body, "Starting now")
        XCTAssertEqual(plan(events: [event("Long lead", start: at(0, 9))], settings: enabled { $0.eventLeadMinutes = 60 }).first?.body, "Starts in 1 hr")
        XCTAssertTrue(plan(events: events, settings: enabled { $0.eventAlerts = false }).isEmpty)
    }

    // MARK: Morning brief

    func testMorningBriefCountsTheDay() throws {
        let events = [
            event("a", start: at(0, 9)), event("b", start: at(0, 13)),
            event("all day", start: at(0), minutes: 24 * 60 - 1, allDay: true),
            event("hidden", start: at(0, 10), calendarID: "hidden"),
            event("tomorrow", start: at(1, 9)),
        ]
        var tasks = (1...5).map { task("today \($0)", due: at(0)) }
        tasks.append(task("late", due: at(-1)))
        tasks.append(task("late but done", due: at(-1), isDone: true))
        tasks.append(task("done today", due: at(0), isDone: true))
        tasks.append(task("someday", due: nil))
        let settings = enabled {
            $0.morningBrief = true
            $0.taskAlerts = false
            $0.eventAlerts = false
        }
        let planned = plan(tasks: tasks, events: events, hidden: ["hidden"], settings: settings)
        let today = try XCTUnwrap(planned.first)
        XCTAssertEqual(today.id, "dayfold.brief.2026-12-01")
        XCTAssertEqual(today.kind, .morningBrief)
        XCTAssertEqual(today.fireDate, at(0, 8))
        XCTAssertEqual(today.title, "Your day")
        XCTAssertEqual(today.body, "3 events, 5 tasks today, 1 overdue")

        // Tomorrow's brief already assumes today's open tasks will have slipped; it is re-planned as they get done.
        XCTAssertEqual(planned.first { $0.id == "dayfold.brief.2026-12-02" }?.body, "1 event, 6 overdue")
        XCTAssertEqual(planned.count, NotificationPlanner.horizonDays)
    }

    func testMorningBriefSkipsEmptyDaysAndTimesAlreadyPast() {
        let settings = enabled { $0.morningBrief = true }
        XCTAssertTrue(plan(settings: settings).isEmpty)
        let late = plan(tasks: [task("late", due: at(-1))], settings: settings, now: at(0, 8, 1))
        XCTAssertEqual(late.first?.id, "dayfold.brief.2026-12-02")
        XCTAssertEqual(late.count, NotificationPlanner.horizonDays - 1)
    }

    func testBriefWording() {
        XCTAssertEqual(NotificationPlanner.briefBody(events: 3, tasks: 5, overdue: 1), "3 events, 5 tasks today, 1 overdue")
        XCTAssertEqual(NotificationPlanner.briefBody(events: 1, tasks: 1, overdue: 0), "1 event, 1 task today")
        XCTAssertEqual(NotificationPlanner.briefBody(events: 0, tasks: 0, overdue: 2), "2 overdue")
        XCTAssertNil(NotificationPlanner.briefBody(events: 0, tasks: 0, overdue: 0))
    }

    // MARK: Habits

    func testHabitNudgeOnlyWhileHabitsAreStillOpen() {
        let todayKey = NotificationPlanner.dayKey(at(0), calendar: calendar)
        XCTAssertEqual(todayKey, "2026-12-01")
        let read = Habit(name: "Read", completions: [todayKey])
        let stretch = Habit(name: "Stretch")
        let settings = enabled { $0.habitNudge = true }

        let planned = plan(habits: [read, stretch], settings: settings)
        XCTAssertEqual(planned.count, NotificationPlanner.horizonDays)
        XCTAssertEqual(planned[0].id, "dayfold.habits.2026-12-01")
        XCTAssertEqual(planned[0].fireDate, at(0, 20))
        XCTAssertEqual(planned[0].title, "1 habit still open")
        XCTAssertEqual(planned[0].body, "Stretch")
        XCTAssertEqual(planned[1].title, "2 habits still open")
        XCTAssertEqual(planned[1].body, "Read, Stretch")

        // Everything done today: tonight stays quiet, tomorrow's nudge is still planned.
        let allDone = plan(habits: [read, Habit(name: "Stretch", completions: [todayKey])], settings: settings)
        XCTAssertEqual(allDone.first?.id, "dayfold.habits.2026-12-02")
        XCTAssertTrue(plan(habits: [], settings: settings).isEmpty)
        XCTAssertEqual(NotificationPlanner.habitBody(["a", "b", "c", "d", "e"]), "a, b, c and 2 more")
    }

    // MARK: Apple Calendar and Reminders

    func testAppleModeLeavesTaskAndEventAlertsToApple() {
        let tasks = [task("a", due: at(0, 17), hasTime: true)]
        let events = [event("b", start: at(0, 11))]
        let habits = [Habit(name: "Read")]
        let defaults = enabled {
            $0.morningBrief = true
            $0.habitNudge = true
        }
        let apple = plan(tasks: tasks, events: events, habits: habits, settings: defaults, mode: .apple)
        XCTAssertEqual(Set(apple.map(\.kind)), [.morningBrief, .habitNudge])
        let local = plan(tasks: tasks, events: events, habits: habits, settings: defaults, mode: .local)
        XCTAssertEqual(Set(local.map(\.kind)), [.taskDue, .event, .morningBrief, .habitNudge])

        // An explicit choice wins over the default in either mode.
        let optedIn = enabled {
            $0.taskAlerts = true
            $0.eventAlerts = true
        }
        XCTAssertEqual(Set(plan(tasks: tasks, events: events, settings: optedIn, mode: .apple).map(\.kind)), [.taskDue, .event])
        XCTAssertTrue(NotificationSettings().alertsForTasks(in: nil))
        XCTAssertFalse(NotificationSettings().alertsForEvents(in: .apple))
    }

    // MARK: Limits and bookkeeping

    func testPlanIsSoonestFirstAndCapped() {
        let tasks = (0..<100).map { task("t\($0)", due: at(0, 8).addingTimeInterval(Double(100 - $0) * 60), hasTime: true) }
        let planned = plan(tasks: tasks)
        XCTAssertEqual(planned.count, NotificationPlanner.maxPending)
        XCTAssertEqual(planned.map(\.fireDate), planned.map(\.fireDate).sorted())
        XCTAssertEqual(planned.first?.id, "dayfold.task.t99")
        XCTAssertEqual(plan(tasks: tasks), planned)
    }

    func testBadgeCountsOpenTasksDueTodayOrEarlier() {
        let tasks = [
            task("overdue", due: at(-3)), task("today", due: at(0)), task("tonight", due: at(0, 23), hasTime: true),
            task("done", due: at(0), isDone: true), task("tomorrow", due: at(1)), task("someday", due: nil),
        ]
        XCTAssertEqual(NotificationPlanner.badgeCount(tasks: tasks, now: now, calendar: calendar), 3)
        XCTAssertEqual(NotificationPlanner.badgeCount(tasks: [], now: now, calendar: calendar), 0)
    }

    func testChangesLeaveOtherRequestsAloneAndSkipWhatIsAlreadyThere() {
        func alert(_ id: String, body: String = "Due now") -> PlannedNotification {
            PlannedNotification(id: id, kind: .taskDue, fireDate: at(0, 9), title: id, body: body)
        }
        let keep = alert("dayfold.task.keep"), edited = alert("dayfold.task.edited", body: "new"), fresh = alert("dayfold.task.fresh")
        let change = NotificationPlanner.changes(
            pendingIDs: ["someone.else", "dayfold.task.old", "dayfold.task.keep", "dayfold.task.edited"],
            synced: ["dayfold.task.keep": keep, "dayfold.task.edited": alert("dayfold.task.edited", body: "old")],
            plan: [keep, edited, fresh]
        )
        XCTAssertEqual(change.remove, ["dayfold.task.old"])
        XCTAssertEqual(change.add.map(\.id), ["dayfold.task.edited", "dayfold.task.fresh"])

        // After a relaunch nothing is remembered, so everything is added again; same identifiers simply replace.
        XCTAssertEqual(NotificationPlanner.changes(pendingIDs: ["dayfold.task.keep"], synced: [:], plan: [keep]).add, [keep])
        // An empty plan withdraws everything of ours.
        XCTAssertEqual(NotificationPlanner.changes(pendingIDs: ["a", "dayfold.brief.x"], synced: [:], plan: []).remove, ["dayfold.brief.x"])
    }

    func testDeliveredAlertsForFinishedTasksAreCleared() {
        let tasks = [task("open", due: nil), task("done", due: nil, isDone: true)]
        let delivered = ["dayfold.task.open", "dayfold.task.done", "dayfold.snooze.done", "dayfold.task.deleted", "dayfold.brief.2026-12-01", "other"]
        XCTAssertEqual(
            NotificationPlanner.staleDelivered(delivered, tasks: tasks, missingMeansGone: true),
            ["dayfold.task.done", "dayfold.snooze.done", "dayfold.task.deleted"]
        )
        // Apple mode: a task that is not in the list may simply not have loaded yet, so its alert stays.
        XCTAssertEqual(
            NotificationPlanner.staleDelivered(delivered, tasks: tasks, missingMeansGone: false),
            ["dayfold.task.done", "dayfold.snooze.done"]
        )
        XCTAssertTrue(NotificationPlanner.staleDelivered(delivered, tasks: [], missingMeansGone: false).isEmpty)
    }

    func testResponsesMapToIntents() {
        typealias P = NotificationPlanner
        XCTAssertEqual(P.intent(action: P.completeAction, userInfo: ["kind": "taskDue", "taskID": "t1"]), .complete(taskID: "t1"))
        XCTAssertEqual(P.intent(action: P.snoozeAction, userInfo: ["kind": "taskSnooze", "taskID": "t1"]), .snooze(taskID: "t1"))
        XCTAssertEqual(P.intent(action: P.openAction, userInfo: ["kind": "taskDue", "taskID": "t1"]), .open(.task("t1")))
        XCTAssertEqual(P.intent(action: P.openAction, userInfo: ["kind": "event", "eventID": "e1"]), .open(.event("e1")))
        XCTAssertEqual(P.intent(action: P.openAction, userInfo: ["kind": "habitNudge"]), .open(.habits))
        XCTAssertEqual(P.intent(action: P.openAction, userInfo: ["kind": "morningBrief"]), .open(.today))
        XCTAssertEqual(P.intent(action: P.openAction, userInfo: ["kind": "taskDigest"]), .open(.today))
        XCTAssertEqual(P.intent(action: P.openAction, userInfo: [:]), .open(.today))
        XCTAssertEqual(P.intent(action: P.completeAction, userInfo: [:]), NotificationIntent.none)
        XCTAssertEqual(P.intent(action: "something.else", userInfo: ["taskID": "t1"]), NotificationIntent.none)
    }

    // MARK: Settings

    func testSettingsLoadWithMissingOrUnknownKeys() throws {
        let empty = try JSONDecoder().decode(NotificationSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, NotificationSettings())
        XCTAssertFalse(empty.isEnabled)
        XCTAssertEqual(empty.untimedTaskMinutes, 540)
        XCTAssertEqual(empty.snoozeMinutes, 60)

        let partial = try JSONDecoder().decode(NotificationSettings.self, from: Data(#"{"isEnabled":true,"eventAlerts":false,"addedLater":42}"#.utf8))
        XCTAssertTrue(partial.isEnabled)
        XCTAssertEqual(partial.eventAlerts, false)
        XCTAssertNil(partial.taskAlerts)
        XCTAssertTrue(partial.morningBrief)

        var custom = NotificationSettings()
        custom.isEnabled = true
        custom.taskAlerts = false
        custom.habitNudgeMinutes = 21 * 60 + 15
        custom.dockBadge = true
        XCTAssertEqual(try JSONDecoder().decode(NotificationSettings.self, from: JSONEncoder().encode(custom)), custom)
    }

    func testStatusShownInSettings() {
        typealias S = NotificationStatus
        XCTAssertEqual(S.resolve(isEnabled: false, permission: .authorized, isLive: true), .off)
        XCTAssertEqual(S.resolve(isEnabled: true, permission: .authorized, isLive: false), .demo)
        XCTAssertEqual(S.resolve(isEnabled: true, permission: .notDetermined, isLive: true), .waiting)
        XCTAssertEqual(S.resolve(isEnabled: true, permission: .denied, isLive: true), .denied)
        XCTAssertEqual(S.resolve(isEnabled: true, permission: .authorized, isLive: true), .active)
    }

    func testClockTimeHelpers() {
        XCTAssertEqual(NotificationPlanner.time(8 * 60 + 5, on: at(0, 15), calendar: calendar), at(0, 8, 5))
        XCTAssertEqual(NotificationPlanner.time(99_999, on: at(0), calendar: calendar), at(0, 23, 59))
        XCTAssertEqual(NotificationPlanner.time(-5, on: at(0), calendar: calendar), at(0))
        XCTAssertEqual(NotificationPlanner.minutes(of: at(0, 20, 30), calendar: calendar), 20 * 60 + 30)
    }
}

/// The translation into a system request needs no permission and no running notification centre.
final class NotificationRequestTests: XCTestCase {
    func testRequestCarriesTheAlertAndItsButtons() throws {
        let fire = Date().addingTimeInterval(2 * 3600)
        let alert = PlannedNotification(id: "dayfold.task.t1", kind: .taskDue, fireDate: fire, title: "Book train tickets", body: "Due now", taskID: "t1")
        let request = LiveNotificationClient.request(for: alert)
        XCTAssertEqual(request.identifier, "dayfold.task.t1")
        XCTAssertEqual(request.content.title, "Book train tickets")
        XCTAssertEqual(request.content.body, "Due now")
        XCTAssertEqual(request.content.categoryIdentifier, NotificationPlanner.taskCategory)
        XCTAssertEqual(request.content.userInfo as? [String: String], ["kind": "taskDue", "taskID": "t1"])
        XCTAssertNotNil(request.content.sound)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        let next = try XCTUnwrap(trigger.nextTriggerDate())
        XCTAssertEqual(next.timeIntervalSince(fire), 0, accuracy: 1)

        let brief = PlannedNotification(id: "dayfold.brief.2026-12-01", kind: .morningBrief, fireDate: fire, title: "Your day", body: "1 event")
        XCTAssertEqual(LiveNotificationClient.request(for: brief).content.categoryIdentifier, NotificationPlanner.infoCategory)
    }
}

/// Stands in for UserDefaults without ever touching a preferences file.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    override func removeObject(forKey defaultName: String) { values[defaultName] = nil }
    override func object(forKey defaultName: String) -> Any? { values[defaultName] }
    override func data(forKey defaultName: String) -> Data? { values[defaultName] as? Data }
    override func dictionary(forKey defaultName: String) -> [String: Any]? { values[defaultName] as? [String: Any] }
}

/// Records what the coordinator asks of macOS.
@MainActor
final class FakeNotificationClient: NotificationClient {
    var onResponse: ((String, [String: String]) async -> Void)?
    var currentPermission: NotificationPermission = .authorized
    var grantsWhenAsked = true
    var requestCount = 0
    var pending: [String: PlannedNotification] = [:]
    var otherPending = ["someone.else"]
    var delivered: [String] = []
    var addCount = 0
    var snoozeTitle: String?
    var badges: [Int?] = []

    func permission() async -> NotificationPermission { currentPermission }

    func requestPermission() async -> Bool {
        requestCount += 1
        currentPermission = grantsWhenAsked ? .authorized : .denied
        return grantsWhenAsked
    }

    func registerActions(snoozeTitle: String) { self.snoozeTitle = snoozeTitle }
    func pendingIDs() async -> [String] { otherPending + pending.keys.sorted() }
    func deliveredIDs() async -> [String] { delivered }

    func add(_ notification: PlannedNotification) async throws {
        guard currentPermission == .authorized else { throw CocoaError(.featureUnsupported) }
        addCount += 1
        pending[notification.id] = notification
    }

    func removePending(_ ids: [String]) {
        for id in ids {
            pending[id] = nil
            otherPending.removeAll { $0 == id }
        }
    }

    func removeDelivered(_ ids: [String]) { delivered.removeAll { ids.contains($0) } }
    func setDockBadge(_ count: Int?) { badges.append(count) }
}

@MainActor
final class NotificationCoordinatorTests: XCTestCase {
    /// 07:00 today, so alerts later today are still ahead.
    private let now = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date())!

    private func make(enabled: Bool = true, live: Bool = true) -> (PlannerStore, NotificationCoordinator, FakeNotificationClient?) {
        let client = live ? FakeNotificationClient() : nil
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let now = now
        let coordinator = NotificationCoordinator(store: store, client: client, defaults: nil, now: { now })
        coordinator.settings.isEnabled = enabled
        coordinator.settings.morningBrief = false
        coordinator.settings.habitNudge = false
        return (store, coordinator, client)
    }

    private func addTask(_ title: String, to store: PlannerStore, hoursFromNow: Double) throws -> PlannerTask {
        try XCTUnwrap(store.saveTask(PlannerTask(title: title, due: now.addingTimeInterval(hoursFromNow * 3600), hasTime: true, folderID: store.defaultFolderID)))
    }

    func testSyncSchedulesThePlanAndWithdrawsWhatNoLongerApplies() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let first = try addTask("First", to: store, hoursFromNow: 2)
        let second = try addTask("Second", to: store, hoursFromNow: 3)
        await coordinator.sync()
        XCTAssertEqual(Set(fake.pending.keys), ["dayfold.task.\(first.id)", "dayfold.task.\(second.id)"])
        XCTAssertEqual(coordinator.scheduled.map(\.title), ["First", "Second"])
        XCTAssertEqual(fake.snoozeTitle, "Snooze 1 hr")
        XCTAssertEqual(coordinator.status, .active)

        // Nothing changed, so nothing is added again.
        let adds = fake.addCount
        await coordinator.sync()
        XCTAssertEqual(fake.addCount, adds)

        store.deleteTask(first.id)
        await coordinator.sync()
        XCTAssertEqual(Set(fake.pending.keys), ["dayfold.task.\(second.id)"])
        XCTAssertEqual(fake.otherPending, ["someone.else"])

        coordinator.settings.isEnabled = false
        await coordinator.sync()
        XCTAssertTrue(fake.pending.isEmpty)
        XCTAssertEqual(coordinator.status, .off)
    }

    func testStoreChangesRescheduleByThemselves() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let task = try addTask("Added later", to: store, hoursFromNow: 2)
        // No explicit sync: the coordinator watches the store and re-plans after a short pause.
        for _ in 0..<40 where fake.pending.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(Array(fake.pending.keys), ["dayfold.task.\(task.id)"])
        store.toggleTask(task.id)
        for _ in 0..<40 where !fake.pending.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(fake.pending.isEmpty)
        _ = coordinator
    }

    func testNothingIsScheduledWithoutPermission() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let task = try addTask("First", to: store, hoursFromNow: 2)
        await coordinator.sync()
        XCTAssertEqual(fake.pending.count, 1)

        fake.currentPermission = .denied
        await coordinator.sync()
        XCTAssertTrue(fake.pending.isEmpty)
        XCTAssertTrue(coordinator.scheduled.isEmpty)
        XCTAssertEqual(coordinator.status, .denied)
        // The plan itself is unaffected, so Settings can still preview it.
        XCTAssertEqual(coordinator.plan().map(\.taskID), [task.id])

        // Allowed again in System Settings: the next pass puts everything back.
        fake.currentPermission = .authorized
        await coordinator.sync()
        XCTAssertEqual(fake.pending.count, 1)
    }

    func testPermissionIsAskedOnlyWhenTurnedOn() async throws {
        let (_, coordinator, client) = make(enabled: false)
        let fake = try XCTUnwrap(client)
        fake.currentPermission = .notDetermined
        await coordinator.sync()
        XCTAssertEqual(fake.requestCount, 0)

        await coordinator.setEnabled(true)
        XCTAssertEqual(fake.requestCount, 1)
        XCTAssertEqual(coordinator.status, .active)

        await coordinator.setEnabled(false)
        await coordinator.setEnabled(true)
        XCTAssertEqual(fake.requestCount, 1)
    }

    func testRefusedPermissionShowsAsDenied() async throws {
        let (_, coordinator, client) = make(enabled: false)
        let fake = try XCTUnwrap(client)
        fake.currentPermission = .notDetermined
        fake.grantsWhenAsked = false
        await coordinator.setEnabled(true)
        XCTAssertTrue(coordinator.settings.isEnabled)
        XCTAssertEqual(coordinator.status, .denied)
        XCTAssertTrue(fake.pending.isEmpty)
    }

    func testCompleteActionFinishesTheTask() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let task = try addTask("Book train tickets", to: store, hoursFromNow: 2)
        await coordinator.sync()
        fake.delivered = ["dayfold.task.\(task.id)"]

        await fake.onResponse?(NotificationPlanner.completeAction, ["kind": "taskDue", "taskID": task.id])
        XCTAssertEqual(store.task(task.id)?.isDone, true)
        XCTAssertEqual(store.toast?.canUndo, true)
        XCTAssertTrue(fake.pending.isEmpty)
        XCTAssertTrue(fake.delivered.isEmpty)

        // Acting twice, or on a task that no longer exists, changes nothing.
        await coordinator.handle(action: NotificationPlanner.completeAction, userInfo: ["taskID": task.id])
        XCTAssertEqual(store.task(task.id)?.isDone, true)
        await coordinator.handle(action: NotificationPlanner.completeAction, userInfo: ["taskID": "missing"])
    }

    func testAlertsAreLeftAloneUntilRemindersHasAnswered() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let task = try addTask("Book train tickets", to: store, hoursFromNow: 2)
        await coordinator.sync()
        XCTAssertEqual(Array(fake.pending.keys), ["dayfold.task.\(task.id)"])

        // Dayfold was just opened: the list is empty only because nothing has arrived yet.
        store.isAwaitingTasks = true
        store.tasks = []
        await coordinator.sync()
        XCTAssertEqual(Array(fake.pending.keys), ["dayfold.task.\(task.id)"])

        // The answer is that there are no tasks, and that alone sets off the next pass.
        store.isAwaitingTasks = false
        for _ in 0..<40 where !fake.pending.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(fake.pending.isEmpty)
    }

    func testCompleteWaitsForRemindersToAnswer() async throws {
        let (store, coordinator, client) = make()
        let task = try addTask("Book train tickets", to: store, hoursFromNow: 2)
        let tasks = store.tasks
        store.mode = .apple
        store.isAwaitingTasks = true
        store.tasks = []
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            store.tasks = tasks
            store.isAwaitingTasks = false
        }
        await client?.onResponse?(NotificationPlanner.completeAction, ["kind": "taskDue", "taskID": task.id])
        XCTAssertEqual(store.task(task.id)?.isDone, true)
        _ = coordinator
    }

    func testAnActionThatOpenedDayfoldWaitsForThePlans() async {
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let isThere = await store.finishLoading()
        XCTAssertTrue(isThere)

        store.isAwaitingTasks = true
        #if os(macOS)
        XCTAssertFalse(store.showsLoading)
        #else
        XCTAssertTrue(store.showsLoading)
        #endif
        let isThereAtOnce = await store.finishLoading(within: 0.2)
        XCTAssertFalse(isThereAtOnce)

        Task {
            try? await Task.sleep(for: .milliseconds(200))
            store.isAwaitingTasks = false
        }
        let isThereSoon = await store.finishLoading()
        XCTAssertTrue(isThereSoon)

        // Plans kept on the device itself are there from the start.
        store.isAwaitingTasks = true
        store.useLocal()
        XCTAssertFalse(store.isAwaitingTasks)
    }

    func testSnoozeActionReAlertsLaterAndLeavesTheTaskAlone() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let task = try addTask("Call Sam", to: store, hoursFromNow: -0.5)
        coordinator.settings.snoozeMinutes = 30
        await coordinator.handle(action: NotificationPlanner.snoozeAction, userInfo: ["kind": "taskDue", "taskID": task.id])

        let snoozed = try XCTUnwrap(fake.pending["dayfold.snooze.\(task.id)"])
        XCTAssertEqual(snoozed.fireDate, now.addingTimeInterval(30 * 60))
        XCTAssertEqual(snoozed.kind, .taskSnooze)
        XCTAssertEqual(store.task(task.id)?.due, task.due)
        XCTAssertEqual(store.task(task.id)?.isDone, false)
        XCTAssertEqual(fake.snoozeTitle, "Snooze 30 min")

        // Finishing the task in the app withdraws the snoozed alert.
        store.toggleTask(task.id)
        await coordinator.sync()
        XCTAssertNil(fake.pending["dayfold.snooze.\(task.id)"])
    }

    func testASnoozeForADeletedTaskIsForgotten() async throws {
        let (store, coordinator, client) = make()
        let fake = try XCTUnwrap(client)
        let task = try addTask("Call Sam", to: store, hoursFromNow: -0.5)
        await coordinator.handle(action: NotificationPlanner.snoozeAction, userInfo: ["kind": "taskDue", "taskID": task.id])
        XCTAssertNotNil(fake.pending["dayfold.snooze.\(task.id)"])
        fake.delivered = ["dayfold.task.\(task.id)"]

        store.deleteTask(task.id)
        await coordinator.sync()
        XCTAssertNil(fake.pending["dayfold.snooze.\(task.id)"])
        XCTAssertTrue(fake.delivered.isEmpty)
        // Undo brings the task back, but not the snooze.
        store.undoLast()
        await coordinator.sync()
        XCTAssertNil(fake.pending["dayfold.snooze.\(task.id)"])
    }

    func testClickingAnAlertAsksForARoute() async throws {
        let (store, coordinator, _) = make()
        let task = try addTask("Call Sam", to: store, hoursFromNow: 2)
        await coordinator.handle(action: NotificationPlanner.openAction, userInfo: ["kind": "taskDue", "taskID": task.id])
        XCTAssertEqual(coordinator.pendingRoute, .task(task.id))
        await coordinator.handle(action: NotificationPlanner.openAction, userInfo: ["kind": "habitNudge"])
        XCTAssertEqual(coordinator.pendingRoute, .habits)
    }

    func testDockBadgeFollowsItsOwnSwitch() async throws {
        let (store, coordinator, client) = make(enabled: false)
        let fake = try XCTUnwrap(client)
        _ = try addTask("Overdue", to: store, hoursFromNow: -30)
        _ = try addTask("Today", to: store, hoursFromNow: 2)
        _ = try addTask("Next week", to: store, hoursFromNow: 24 * 5)
        await coordinator.sync()
        XCTAssertEqual(fake.badges.last, .some(nil))

        // The badge needs neither the master switch nor notification permission.
        fake.currentPermission = .denied
        coordinator.settings.dockBadge = true
        await coordinator.sync()
        XCTAssertEqual(fake.badges.last, .some(2))
        XCTAssertEqual(coordinator.badgeCount, 2)
    }

    func testCoordinatorWithoutAClientTouchesNothing() async throws {
        let (store, coordinator, _) = make(enabled: false, live: false)
        let task = try addTask("Demo", to: store, hoursFromNow: 2)
        XCTAssertFalse(coordinator.isLive)
        await coordinator.setEnabled(true)
        await coordinator.sync()
        XCTAssertEqual(coordinator.status, .demo)
        XCTAssertTrue(coordinator.scheduled.isEmpty)
        XCTAssertEqual(coordinator.plan().map(\.taskID), [task.id])

        // Actions still work on the in-memory store, which is what the debug scenes rely on.
        await coordinator.handle(action: NotificationPlanner.completeAction, userInfo: ["taskID": task.id])
        XCTAssertEqual(store.task(task.id)?.isDone, true)
    }

    func testSettingsAndSnoozesSurviveARelaunch() async throws {
        let defaults = try XCTUnwrap(MemoryDefaults(suiteName: "dayfold-tests-in-memory"))
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let task = try addTask("Call Sam", to: store, hoursFromNow: -1)
        let now = now

        let first = NotificationCoordinator(store: store, client: FakeNotificationClient(), defaults: defaults, now: { now })
        XCTAssertEqual(first.settings, NotificationSettings())
        first.settings.isEnabled = true
        first.settings.morningBriefMinutes = 7 * 60 + 30
        await first.handle(action: NotificationPlanner.snoozeAction, userInfo: ["taskID": task.id])

        let fake = FakeNotificationClient()
        let second = NotificationCoordinator(store: store, client: fake, defaults: defaults, now: { now })
        XCTAssertTrue(second.settings.isEnabled)
        XCTAssertEqual(second.settings.morningBriefMinutes, 7 * 60 + 30)
        await second.sync()
        XCTAssertEqual(fake.pending["dayfold.snooze.\(task.id)"]?.fireDate, now.addingTimeInterval(3600))
    }
}
