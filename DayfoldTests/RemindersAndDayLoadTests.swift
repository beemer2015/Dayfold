import XCTest
@testable import Dayfold

/// The bell in the menu bar panel: the moments it offers, what it does to the line being typed, and
/// what is said once a reminder is added.
@MainActor
final class RemindersTests: XCTestCase {
    private let calendar = Calendar.current

    /// 2027-03-09 is a Tuesday.
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute))!
    }

    /// A line as the panel's field reads it: without a day of its own it is for the day on show.
    private func typed(_ text: String, on day: Date, now: Date) -> ParsedEntry {
        var entry = QuickParser().parse(text, now: now)
        if entry.day == nil { entry.day = calendar.startOfDay(for: day) }
        return entry
    }

    // MARK: Moments

    func testMomentsOfferedOnAnOrdinaryAfternoon() {
        let moments = ReminderMoment.choices(now: date(9, 14, 8), calendar: calendar)
        XCTAssertEqual(moments.map(\.label), ["In 1 hour", "This evening", "Tomorrow", "Monday"])
        XCTAssertEqual(moments.map(\.date), [date(9, 15, 10), date(9, 18), date(10, 9), date(15, 9)])
    }

    func testMomentsInTheEveningOfferTomorrowTwice() {
        // Six o'clock is no later than an hour from now, so it is not worth a button any more.
        for now in [date(9, 17, 0), date(9, 17, 3), date(9, 20, 15)] {
            let moments = ReminderMoment.choices(now: now, calendar: calendar)
            XCTAssertEqual(moments.map(\.label), ["In 1 hour", "Tomorrow", "Tomorrow", "Monday"])
            XCTAssertEqual(moments[1].date, date(10, 9))
            XCTAssertEqual(moments[2].date, date(10, 18))
        }
        XCTAssertEqual(ReminderMoment.choices(now: date(9, 23, 30), calendar: calendar)[0].date, date(10, 0, 30), "an hour on may be tomorrow")
    }

    func testMondayIsNextWeekWhenItIsTodayOrTomorrow() {
        func last(_ day: Int) -> ReminderMoment { ReminderMoment.choices(now: date(day, 10), calendar: calendar)[3] }
        XCTAssertEqual(last(13), ReminderMoment(label: "Monday", date: date(15, 9)), "Saturday")
        XCTAssertEqual(last(14), ReminderMoment(label: "Next week", date: date(21, 9)), "Sunday")
        XCTAssertEqual(last(15), ReminderMoment(label: "Next week", date: date(22, 9)), "Monday")
    }

    func testMomentsAreAlwaysFourDifferentOnesStillToCome() {
        for hour in 0..<(24 * 8) {
            let now = date(8, 0, 25).addingTimeInterval(Double(hour) * 3_600)
            let moments = ReminderMoment.choices(now: now, calendar: calendar)
            XCTAssertEqual(moments.count, 4)
            XCTAssertEqual(Set(moments.map(\.id)).count, 4, "\(now)")
            XCTAssertEqual(Set(moments.map(\.date)).count, 4, "\(now)")
            XCTAssertTrue(moments.allSatisfy { $0.date > now }, "\(now)")
        }
    }

    // MARK: Setting one

    func testAReminderStartsAtTheNextHalfHourOrInTheMorning() {
        let now = date(9, 14, 10)
        func start(_ text: String, on day: Date, now: Date) -> Date? {
            let entry = typed(text, on: day, now: now)
            var picks = EntryChoices()
            picks.startReminder(for: entry, now: now, calendar: calendar)
            let result = picks.applied(to: entry, now: now)
            XCTAssertTrue(result.isReminder, text)
            return result.start(calendar: calendar)
        }
        XCTAssertEqual(start("Call mum", on: now, now: now), date(9, 14, 30))
        XCTAssertEqual(start("Call mum", on: date(11), now: now), date(11, 9), "another day: in the morning")
        XCTAssertEqual(start("Call mum", on: date(4), now: now), date(9, 14, 30), "a day gone by has nothing left to remind of")
        XCTAssertEqual(start("Call mum", on: date(9), now: date(9, 23, 40)), date(10, 9), "nothing is left of today")
        XCTAssertEqual(start("Dentist 3pm", on: now, now: now), date(9, 15), "a typed time is kept")
    }

    func testTheBellMakesATaskOfAnEventAndTakingItAwayPutsItBack() {
        let now = date(9, 14, 10)
        let entry = typed("Dentist 3pm", on: now, now: now)
        XCTAssertEqual(entry.kind, .event)
        XCTAssertFalse(entry.isReminder, "an event is no reminder")

        var picks = EntryChoices()
        picks.startReminder(for: entry, now: now, calendar: calendar)
        picks.alertBefore = .some(15)
        let reminder = picks.applied(to: entry, now: now)
        XCTAssertEqual(reminder.kind, .task)
        XCTAssertEqual(reminder.start(calendar: calendar), date(9, 15))
        XCTAssertEqual(reminder.alertDate(calendar: calendar), date(9, 14, 45))

        picks.clearReminder(typed: entry)
        XCTAssertEqual(picks.applied(to: entry, now: now), entry)
        XCTAssertTrue(picks.isEmpty)
    }

    func testTakingAReminderAwayLeavesTheTaskWithoutATime() {
        let now = date(9, 14, 10)
        // Picked on the bell.
        let plain = typed("Call mum", on: now, now: now)
        var picks = EntryChoices()
        picks.setReminder(date(10, 9), calendar: calendar)
        XCTAssertEqual(picks.applied(to: plain, now: now).start(calendar: calendar), date(10, 9))
        picks.clearReminder(typed: plain)
        XCTAssertEqual(picks.applied(to: plain, now: now), plain)

        // Typed: the time would alert all the same, so it goes.
        let withTime = typed("task: call mum tomorrow 9am", on: now, now: now)
        XCTAssertTrue(withTime.isReminder)
        var none = EntryChoices()
        none.clearReminder(typed: withTime)
        let cleared = none.applied(to: withTime, now: now)
        XCTAssertFalse(cleared.isReminder)
        XCTAssertEqual(cleared.day, date(10))
        XCTAssertNil(cleared.minutes)
    }

    func testAReminderIsAddedWithItsAlert() throws {
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let day = Date().startOfDay.addingDays(1)
        var entry = ParsedEntry(title: "Call mum")
        entry.day = day
        entry.minutes = 9 * 60
        entry.alertBefore = 15
        guard case .task(let id) = try XCTUnwrap(store.add(entry)) else { return XCTFail("a task") }
        let task = try XCTUnwrap(store.task(id))
        XCTAssertTrue(task.hasTime)
        XCTAssertEqual(task.due, day.addingMinutes(9 * 60))
        XCTAssertEqual(task.alertBefore, 15)
        XCTAssertEqual(task.alertDate, day.addingMinutes(9 * 60 - 15))

        // Without a time there is nothing for an alert to be early for.
        entry.minutes = nil
        guard case .task(let other) = try XCTUnwrap(store.add(entry)) else { return XCTFail("a task") }
        XCTAssertNil(try XCTUnwrap(store.task(other)).alertBefore)
    }

    // MARK: What is said

    func testWhatIsSaidOnceAReminderIsAdded() {
        let now = date(9, 14, 10)
        func said(_ day: Int, _ hour: Int, early: Int? = nil, repeats: RepeatRule? = nil, isHeard: Bool = true) -> String? {
            var entry = ParsedEntry(title: "Call mum")
            entry.day = date(day)
            entry.minutes = hour * 60
            entry.alertBefore = early
            entry.repeatRule = repeats
            return entry.reminderConfirmation(isHeard: isHeard, now: now, calendar: calendar)
        }
        func time(_ hour: Int, _ minute: Int = 0) -> String { DayText.time(date(9, hour, minute)) }

        XCTAssertEqual(said(9, 18), "You'll be reminded today at \(time(18))")
        XCTAssertEqual(said(10, 9), "You'll be reminded tomorrow at \(time(9))")
        XCTAssertEqual(said(10, 9, early: 30), "You'll be reminded tomorrow at \(time(8, 30))", "says when the alert comes")
        XCTAssertEqual(said(12, 9), "You'll be reminded on \(DayText.relative(date(12), now: now)) at \(time(9))")
        XCTAssertEqual(said(9, 13), "Added. That moment has passed, so no alert will come")
        XCTAssertEqual(said(9, 15, early: 60), "Added. That moment has passed, so no alert will come", "the task is still ahead, its alert is not")
        XCTAssertEqual(said(9, 13, repeats: .daily), "Added. You'll be reminded the next time it's due")
        XCTAssertEqual(said(10, 9, isHeard: false), "Added, but Dayfold's alerts are off")

        XCTAssertNil(typed("Call mum", on: now, now: now).reminderConfirmation(now: now, calendar: calendar), "no time, no reminder")
        XCTAssertNil(typed("Lunch 12:30", on: date(10), now: now).reminderConfirmation(now: now, calendar: calendar), "an event")
    }

    func testAlertsForTasksCanBeSwitchedOnFromTheBell() async {
        let client = FakeNotificationClient()
        client.currentPermission = .notDetermined
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let coordinator = NotificationCoordinator(store: store, client: client, defaults: nil)
        coordinator.settings.isEnabled = false
        await coordinator.sync()
        XCTAssertFalse(coordinator.speaksUpForTasks(in: .local))
        XCTAssertTrue(coordinator.speaksUpForTasks(in: .apple), "Reminders alerts by itself")

        await coordinator.turnOnTaskAlerts()
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertTrue(coordinator.speaksUpForTasks(in: .local))

        coordinator.settings.taskAlerts = false
        XCTAssertFalse(coordinator.speaksUpForTasks(in: .local))
        await coordinator.turnOnTaskAlerts()
        XCTAssertTrue(coordinator.speaksUpForTasks(in: .local))
        XCTAssertEqual(client.requestCount, 1, "permission is asked for once")
    }
}

/// How full a day is, the free time in it, and giving a task one of those times.
@MainActor
final class DayLoadTests: XCTestCase {
    private let calendar = Calendar.current
    private let hours = PlanningHours(start: 9, end: 18)
    private var today: Date { Date().startOfDay }
    /// A day whose hours are all still to come.
    private var later: Date { today.addingDays(3) }

    private func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func event(_ title: String, _ day: Date, _ from: (Int, Int), _ to: (Int, Int)) -> PlannerEvent {
        PlannerEvent(title: title, start: at(day, from.0, from.1), end: at(day, to.0, to.1), calendarID: "cal")
    }

    private func task(_ title: String, due: Date?, hasTime: Bool = false, estimate: Int? = nil, isDone: Bool = false) -> PlannerTask {
        var task = PlannerTask(title: title, due: due, hasTime: hasTime, folderID: "folder-inbox", estimate: estimate)
        task.isDone = isDone
        return task
    }

    private func makeStore(events: [PlannerEvent] = [], tasks: [PlannerTask] = []) -> PlannerStore {
        var seed = SavedState(mode: .local)
        seed.local.events = events
        seed.local.tasks = tasks
        return PlannerStore(fileURL: nil, seed: seed)
    }

    // MARK: Load

    func testLoadCountsOverlappingEventsOnceAndOnlyWithinTheHours() {
        var holiday = event("Holiday", later, (0, 0), (23, 59))
        holiday.isAllDay = true
        let store = makeStore(events: [
            holiday,
            event("Early", later, (8, 0), (9, 30)),
            event("Review", later, (11, 0), (12, 0)),
            event("Dentist", later, (11, 30), (12, 15)),
            event("Inside the review", later, (11, 10), (11, 20)),
            event("Late", later, (17, 30), (20, 0)),
        ])
        let load = store.load(on: later, hours: hours, now: Date())
        XCTAssertEqual(load.events, 30 + 75 + 30)
        XCTAssertEqual(load.hours, 540)
        XCTAssertEqual(load.free, 540 - 135)
        XCTAssertEqual(load.over, 0)
    }

    func testLoadCountsTheTasksThatNeedTheseHours() {
        let store = makeStore(tasks: [
            task("Estimated", due: later, estimate: 90),
            task("The usual length", due: later),
            task("In the hours", due: at(later, 10), hasTime: true, estimate: 60),
            task("Before them", due: at(later, 7), hasTime: true, estimate: 60),
            task("In the evening", due: at(later, 20), hasTime: true, estimate: 60),
            task("Done", due: later, estimate: 45, isDone: true),
            task("Another day", due: later.addingDays(1), estimate: 45),
        ])
        let load = store.load(on: later, hours: hours, now: Date())
        XCTAssertEqual(load.tasks, 90 + PlannerTask.defaultMinutes + 60)
        XCTAssertEqual(load.planned, load.tasks)
    }

    func testTodayCountsWhatIsLeftOfItAndWhatIsOverdue() {
        let now = at(today, 13, 20)
        let store = makeStore(
            events: [event("Over", today, (10, 0), (11, 0)), event("Now", today, (13, 0), (14, 0)), event("Later", today, (15, 0), (16, 30))],
            tasks: [
                task("Overdue", due: today.addingDays(-1), estimate: 30),
                task("Its time has passed", due: at(today, 10), hasTime: true, estimate: 30),
                task("Today", due: today, estimate: 90),
            ]
        )
        let load = store.load(on: today, hours: hours, now: now)
        XCTAssertEqual(load.hours, 280, "13:20 to 18:00")
        XCTAssertEqual(load.events, 40 + 90)
        XCTAssertEqual(load.tasks, 150, "a task whose time has gone by still has to be done")
        XCTAssertEqual(load.free, 0)
        XCTAssertEqual(load.over, 0)
        XCTAssertEqual(store.load(on: today, hours: hours, now: at(today, 14)).over, 0)

        // Overdue tasks weigh on today alone.
        XCTAssertEqual(store.load(on: today.addingDays(1), hours: hours, now: now).tasks, 0)
        XCTAssertEqual(store.load(on: today, hours: PlanningHours(start: 9, end: 17), now: now).over, 60)
    }

    func testOnceTheHoursAreOverTheNextDayIsTomorrow() {
        XCTAssertEqual(hours.nextDay(now: at(today, 7)), today)
        XCTAssertEqual(hours.nextDay(now: at(today, 17, 30)), today)
        XCTAssertEqual(hours.nextDay(now: at(today, 17, 31)), today.addingDays(1), "too little is left to plan into")
        XCTAssertEqual(hours.nextDay(now: at(today, 21)), today.addingDays(1))
        let load = makeStore(events: [event("Dinner", today, (19, 0), (21, 0))]).load(on: today, hours: hours, now: at(today, 19))
        XCTAssertEqual(load, DayLoad(day: today), "nothing left to fill")
    }

    // MARK: Free time

    func testFreeStretchesLieBetweenWhatIsPlanned() {
        let store = makeStore(
            events: [
                event("Review", later, (11, 0), (12, 0)), event("Dentist", later, (11, 30), (12, 10)),
                event("Lunch", later, (13, 0), (14, 0)), event("Focus", later, (15, 0), (16, 30)),
            ],
            tasks: [task("Tickets", due: at(later, 17), hasTime: true), task("No time", due: later, estimate: 60)]
        )
        func free(_ now: Date, on day: Date, atLeast minutes: Int = 15) -> [[Date]] {
            store.freeStretches(on: day, hours: hours, now: now, atLeast: minutes).map { [$0.start, $0.end] }
        }
        XCTAssertEqual(free(Date(), on: later), [
            [at(later, 9), at(later, 11)], [at(later, 12, 15), at(later, 13)], [at(later, 14), at(later, 15)],
            [at(later, 16, 30), at(later, 17)], [at(later, 17, 30), at(later, 18)],
        ])
        XCTAssertEqual(free(Date(), on: later, atLeast: 60).count, 2)
        XCTAssertEqual(free(at(today, 9, 50), on: today), [[at(today, 10), at(today, 18)]], "from now, on the quarter hour")
        XCTAssertEqual(free(at(today, 18, 5), on: today), [])
    }

    func testATaskCanHaveRoomInTotalButNoGapLongEnough() throws {
        let store = makeStore(
            events: [event("One", later, (10, 0), (12, 0)), event("Two", later, (13, 0), (15, 0)), event("Three", later, (16, 0), (17, 0))],
            tasks: [task("Long", due: later, estimate: 90), task("Short", due: later, estimate: 30)]
        )
        XCTAssertEqual(store.load(on: later, hours: hours, now: Date()).free, 120)
        XCTAssertEqual(store.taskWithoutGap(on: later, hours: hours, now: Date())?.title, "Long")
        XCTAssertTrue(store.hasWaitingTasks(on: later, now: Date()))

        store.deleteEvent(try XCTUnwrap(store.events.first { $0.title == "Three" }).id)
        XCTAssertNil(store.taskWithoutGap(on: later, hours: hours, now: Date()))
        store.setTime(at(later, 15), for: store.tasks[0].id)
        store.setTime(at(later, 9), for: store.tasks[1].id)
        XCTAssertFalse(store.hasWaitingTasks(on: later, now: Date()), "both have their time")
    }

    // MARK: Giving a task a time

    func testSettingATimeCanBeUndone() throws {
        let original = task("Call mum", due: today.addingDays(-2), estimate: 45)
        let store = makeStore(tasks: [original])
        store.setTime(at(today, 17), for: original.id)
        let moved = try XCTUnwrap(store.task(original.id))
        XCTAssertEqual(moved.due, at(today, 17))
        XCTAssertTrue(moved.hasTime)
        XCTAssertEqual(moved.estimate, 45)
        XCTAssertEqual(store.toast?.message, "Set for \(DayText.time(at(today, 17))): “Call mum”")

        store.undoLast()
        let back = try XCTUnwrap(store.task(original.id))
        XCTAssertEqual(back.due, original.due)
        XCTAssertFalse(back.hasTime)

        store.setTime(at(today.addingDays(1), 9), for: original.id)
        XCTAssertEqual(store.toast?.message, "Set for tomorrow at \(DayText.time(at(today, 9))): “Call mum”")
        store.setTime(at(today, 9), for: "gone")
        XCTAssertEqual(store.tasks.count, 1)
    }

    func testANewTimeForARepeatingTaskSaysItGoesOn() {
        var water = task("Water plants", due: today)
        water.repeatRule = .daily
        let store = makeStore(tasks: [water])
        store.setTime(at(today, 17), for: water.id)
        XCTAssertEqual(store.toast?.message, "Set for \(DayText.time(at(today, 17))) from now on: “Water plants”")
    }

    func testMovingATaskToAnotherDayKeepsItsTime() throws {
        let timed = task("Call mum", due: at(today, 17), hasTime: true)
        let store = makeStore(tasks: [timed])
        store.moveTask(timed.id, to: today.addingDays(1))
        XCTAssertEqual(try XCTUnwrap(store.task(timed.id)).due, at(today.addingDays(1), 17))
        store.moveTask(timed.id, to: nil)
        XCTAssertNil(try XCTUnwrap(store.task(timed.id)).due)
    }
}
