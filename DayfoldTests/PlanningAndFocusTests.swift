import XCTest
@testable import Dayfold

/// Time estimates, "Plan my day", the focus timer, and the days the sidebar month marks as planned.
@MainActor
final class PlanningAndFocusTests: XCTestCase {
    private let calendar = Calendar.current

    private func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    /// A day far enough ahead that "now" never cuts into its working hours.
    private var planDay: Date { calendar.startOfDay(for: Date()).addingDays(3) }

    private func makeStore(_ seed: SavedState = SavedState(mode: .local)) -> PlannerStore {
        PlannerStore(fileURL: nil, seed: seed)
    }

    private func task(_ title: String, due: Date? = nil, priority: Priority = .none, estimate: Int? = nil) -> PlannerTask {
        PlannerTask(title: title, due: due, priority: priority, folderID: "folder-inbox", estimate: estimate)
    }

    private func span(_ day: Date, _ from: (Int, Int), _ to: (Int, Int)) -> DateInterval {
        DateInterval(start: at(day, from.0, from.1), end: at(day, to.0, to.1))
    }

    // MARK: Planner

    func testPlannerFillsTheGapsAroundWhatIsAlreadyThere() {
        let day = planDay
        let tasks = [task("a", estimate: 60), task("b", estimate: 30), task("c", estimate: 90)]
        let busy = [span(day, (9, 30), (10, 0)), span(day, (11, 0), (12, 0))]
        let plan = DayPlanner.plan(tasks: tasks, busy: busy, window: span(day, (9, 0), (17, 0)))

        // "a" needs an hour: 9:00–9:30 is too short, so it takes 10:00–11:00. "b" then fits the first gap.
        XCTAssertEqual(plan.unplaced, [])
        let starts = Dictionary(uniqueKeysWithValues: plan.placements.map { ($0.taskID, $0.start) })
        XCTAssertEqual(starts[tasks[0].id], at(day, 10))
        XCTAssertEqual(starts[tasks[1].id], at(day, 9))
        XCTAssertEqual(starts[tasks[2].id], at(day, 12))
        XCTAssertEqual(plan.placements.map(\.start), plan.placements.map(\.start).sorted(), "earliest first")
    }

    func testPlannerNeverOverlapsAndReportsWhatDidNotFit() {
        let day = planDay
        let tasks = (0..<6).map { task("t\($0)", estimate: 45) }
        let busy = [span(day, (13, 0), (14, 0))]
        let window = span(day, (12, 0), (16, 0))
        let plan = DayPlanner.plan(tasks: tasks, busy: busy, window: window)

        // 12–1 has room for one 45-minute task and 2–4 for two; the other three are left over.
        XCTAssertEqual(plan.placements.count, 3)
        XCTAssertEqual(plan.unplaced.count, 3)
        let taken = (plan.placements.map { DateInterval(start: $0.start, end: $0.end) } + busy).sorted { $0.start < $1.start }
        for (earlier, later) in zip(taken, taken.dropFirst()) {
            XCTAssertLessThanOrEqual(earlier.end, later.start)
        }
        for placement in plan.placements {
            XCTAssertGreaterThanOrEqual(placement.start, window.start)
            XCTAssertLessThanOrEqual(placement.end, window.end)
            XCTAssertEqual(placement.start.minutesIntoDay % 15, 0, "starts on a quarter hour")
        }
    }

    func testPlannerGivesATaskWithoutAnEstimateHalfAnHour() {
        let day = planDay
        let plan = DayPlanner.plan(tasks: [task("a"), task("b")], busy: [], window: span(day, (9, 0), (10, 0)))
        XCTAssertEqual(plan.placements.map(\.minutes), [30, 30])
        XCTAssertEqual(plan.placements.map(\.start), [at(day, 9), at(day, 9, 30)])
    }

    func testPlanningWindowStartsNowForTodayAndIsNilOnceTheDayIsOver() {
        let today = calendar.startOfDay(for: Date())
        let midMorning = at(today, 10, 7)
        let window = DayPlanner.window(on: today, from: 9 * 60, to: 18 * 60, now: midMorning, calendar: calendar)
        XCTAssertEqual(window?.start, at(today, 10, 15), "rounded up to the next quarter hour")
        XCTAssertEqual(window?.end, at(today, 18))
        XCTAssertNil(DayPlanner.window(on: today, from: 9 * 60, to: 18 * 60, now: at(today, 19), calendar: calendar))
        // Another day is planned from its first hour, whatever the time is now.
        let tomorrow = today.addingDays(1)
        XCTAssertEqual(
            DayPlanner.window(on: tomorrow, from: 9 * 60, to: 18 * 60, now: midMorning, calendar: calendar)?.start, at(tomorrow, 9)
        )
    }

    func testCandidatesAreOpenUntimedTasksWithThePressingOnesFirst() {
        let day = planDay
        let tasks = [
            task("undated"),
            task("due that day", due: day),
            task("urgent", due: day, priority: .high),
            task("overdue", due: day.addingDays(-2)),
            task("later", due: day.addingDays(1)),
            PlannerTask(title: "timed", due: at(day, 15), hasTime: true, folderID: "f"),
            PlannerTask(title: "done", due: day, isDone: true, folderID: "f"),
        ]
        XCTAssertEqual(
            DayPlanner.candidates(tasks, for: day, calendar: calendar).map(\.title),
            ["urgent", "overdue", "due that day", "undated"]
        )
    }

    // MARK: Planning through the store

    func testApplyingAPlanGivesTasksTimesAndUndoPutsThemBack() throws {
        let day = planDay
        let store = makeStore()
        var event = store.draftEvent(start: at(day, 9), minutes: 60)
        event.title = "Stand-up"
        store.saveEvent(event)
        let first = try XCTUnwrap(store.saveTask(task("Write report", due: day, priority: .high, estimate: 60)))
        let second = try XCTUnwrap(store.saveTask(task("Call bank", due: day.addingDays(-1), estimate: 15)))
        let undated = try XCTUnwrap(store.saveTask(task("Someday")))
        // A task that already has a time is in the way, like an event.
        store.saveTask(PlannerTask(title: "Dentist call", due: at(day, 10), hasTime: true, folderID: "folder-inbox", estimate: 30))

        let plan = store.proposePlan(for: day, taskIDs: [first.id, second.id], from: 9 * 60, to: 18 * 60)
        XCTAssertEqual(plan.unplaced, [])
        XCTAssertEqual(plan.placements.first { $0.taskID == first.id }?.start, at(day, 10, 30), "after the event and the timed task")
        XCTAssertEqual(plan.placements.first { $0.taskID == second.id }?.start, at(day, 11, 30))
        XCTAssertEqual(store.task(first.id)?.hasTime, false, "proposing changes nothing")

        store.apply(plan)
        XCTAssertEqual(store.task(first.id)?.due, at(day, 10, 30))
        XCTAssertEqual(store.task(first.id)?.hasTime, true)
        XCTAssertEqual(store.task(second.id)?.due, at(day, 11, 30))
        XCTAssertNil(store.task(undated.id)?.due, "a task that was not chosen is left alone")
        XCTAssertEqual(store.toast?.canUndo, true)

        store.undoLast()
        XCTAssertEqual(store.task(first.id), first)
        XCTAssertEqual(store.task(second.id), second)
    }

    func testThePlanningMessageKeepsTheDaysCapital() throws {
        let store = makeStore()
        func message(daysAhead days: Int) throws -> String? {
            let day = Date().startOfDay.addingDays(days)
            let planned = try XCTUnwrap(store.saveTask(task("Write report", due: day, estimate: 60)))
            store.apply(store.proposePlan(for: day, taskIDs: [planned.id], from: 9 * 60, to: 18 * 60))
            return store.toast?.message
        }
        XCTAssertEqual(try message(daysAhead: 1), "Planned 1 task for tomorrow")
        let weekday = Date().addingDays(3).formatted(.dateTime.weekday(.wide))
        XCTAssertEqual(try message(daysAhead: 3), "Planned 1 task for \(weekday)")
    }

    func testAPlanForHoursThatHavePassedPlacesNothing() throws {
        let today = calendar.startOfDay(for: Date())
        let store = makeStore()
        let saved = try XCTUnwrap(store.saveTask(task("Late", due: today)))
        let plan = store.proposePlan(for: today, taskIDs: [saved.id], from: 9 * 60, to: 18 * 60, now: at(today, 20))
        XCTAssertEqual(plan.placements, [])
        XCTAssertEqual(plan.unplaced, [saved.id])
    }

    // MARK: Estimates

    func testEstimateIsSavedAndSurvivesABackup() throws {
        let store = makeStore()
        let saved = try XCTUnwrap(store.saveTask(task("Draft", estimate: 45)))
        let data = try JSONEncoder().encode(store.savedState)
        let restored = makeStore(try JSONDecoder().decode(SavedState.self, from: data))
        XCTAssertEqual(restored.task(saved.id)?.estimate, 45)
    }

    func testAFileSavedBeforeEstimatesAndFocusExistedStillLoads() throws {
        let json = """
        {"mode":"local","local":{"events":[],"folders":[],"calendars":[],"tasks":[
          {"id":"t1","title":"Old","notes":"","hasTime":false,"isDone":false,"priority":0,"folderID":"f","tags":[],"subtasks":[]}]},
         "notes":[],"habits":[],"taskMeta":{"r1":{"tags":["a"],"subtasks":[]}}}
        """
        let state = try JSONDecoder().decode(SavedState.self, from: Data(json.utf8))
        XCTAssertNil(state.local.tasks.first?.estimate)
        XCTAssertNil(state.taskMeta["r1"]?.estimate)
        XCTAssertEqual(makeStore(state).focusSessions, [])
    }

    func testQuickAddTurnsForHalfAnHourIntoATaskEstimate() throws {
        let store = makeStore()
        guard case .task(let id) = store.add(QuickParser().parse("Write the report tomorrow for 45 min")) else {
            return XCTFail("expected a task")
        }
        let added = try XCTUnwrap(store.task(id))
        XCTAssertEqual(added.estimate, 45)
        XCTAssertEqual(added.title, "Write the report")
        XCTAssertFalse(added.hasTime)
    }

    // MARK: Focus timer

    /// A clock the test moves by hand.
    private final class TestClock {
        var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func advance(minutes: Double) { now = now.addingTimeInterval(minutes * 60) }
    }

    func testAFocusSessionThatRunsItsCourseIsRecordedInFull() throws {
        let store = makeStore()
        let subject = try XCTUnwrap(store.saveTask(task("Deep work")))
        let clock = TestClock()
        let timer = FocusTimer(store: store, clock: { clock.now })
        var alerts: [String] = []
        timer.onFinish = { title, _ in alerts.append(title) }

        timer.start(task: subject, minutes: 25)
        XCTAssertTrue(timer.isFocusing(on: subject.id))
        XCTAssertEqual(timer.clockText, "25:00")
        clock.advance(minutes: 10)
        timer.refresh()
        XCTAssertEqual(timer.clockText, "15:00")
        XCTAssertEqual(timer.progress, 0.4, accuracy: 0.001)
        XCTAssertEqual(store.focusSessions, [], "nothing is recorded while it runs")

        clock.advance(minutes: 15)
        timer.refresh()
        XCTAssertNil(timer.run)
        XCTAssertEqual(store.focusSessions.map(\.minutes), [25])
        XCTAssertEqual(store.focusSessions.first?.taskID, subject.id)
        XCTAssertEqual(timer.finished?.minutes, 25)
        XCTAssertEqual(alerts, ["Focus session done"])
        XCTAssertEqual(store.focusMinutes(taskID: subject.id), 25)
    }

    func testPausedTimeDoesNotCountAndStoppingEarlyRecordsWhatWasSpent() throws {
        let store = makeStore()
        let subject = try XCTUnwrap(store.saveTask(task("Deep work")))
        let clock = TestClock()
        let timer = FocusTimer(store: store, clock: { clock.now })

        timer.start(task: subject, minutes: 50)
        clock.advance(minutes: 12)
        timer.pause()
        XCTAssertEqual(timer.run?.isPaused, true)
        clock.advance(minutes: 90) // a long lunch
        timer.refresh()
        XCTAssertEqual(timer.clockText, "38:00", "the countdown stands still while paused")
        timer.resume()
        clock.advance(minutes: 8)
        timer.stop()

        XCTAssertNil(timer.run)
        XCTAssertNil(timer.finished, "stopping by hand offers no break")
        XCTAssertEqual(store.focusSessions.map(\.minutes), [20])
    }

    func testStoppingWithinTheFirstMinuteRecordsNothing() throws {
        let store = makeStore()
        let subject = try XCTUnwrap(store.saveTask(task("Oops")))
        let clock = TestClock()
        let timer = FocusTimer(store: store, clock: { clock.now })
        timer.start(task: subject, minutes: 25)
        clock.advance(minutes: 0.5)
        timer.stop()
        XCTAssertEqual(store.focusSessions, [])
    }

    func testABreakIsNotRecordedAndStartingAnotherTaskClosesTheFirst() throws {
        let store = makeStore()
        let first = try XCTUnwrap(store.saveTask(task("First")))
        let second = try XCTUnwrap(store.saveTask(task("Second")))
        let clock = TestClock()
        let timer = FocusTimer(store: store, clock: { clock.now })

        timer.startBreak()
        XCTAssertEqual(timer.run?.kind, .rest)
        clock.advance(minutes: 5)
        timer.refresh()
        XCTAssertNil(timer.run)
        XCTAssertEqual(store.focusSessions, [])

        timer.start(task: first, minutes: 25)
        clock.advance(minutes: 7)
        timer.start(task: second, minutes: 25)
        XCTAssertTrue(timer.isFocusing(on: second.id))
        XCTAssertEqual(store.focusSessions.map(\.title), ["First"])
        XCTAssertEqual(store.focusSessions.map(\.minutes), [7])
    }

    func testARunningSessionIsPickedUpAgainAfterARelaunch() throws {
        let suite = "dayfold-focus-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore()
        let subject = try XCTUnwrap(store.saveTask(task("Long haul")))
        let clock = TestClock()

        FocusTimer(store: store, defaults: defaults, clock: { clock.now }).start(task: subject, minutes: 25)
        clock.advance(minutes: 10)
        let relaunched = FocusTimer(store: store, defaults: defaults, clock: { clock.now })
        XCTAssertTrue(relaunched.isFocusing(on: subject.id))
        XCTAssertEqual(relaunched.clockText, "15:00")

        // Quit again, and come back after it would have ended: the session still counts, quietly.
        clock.advance(minutes: 60)
        let later = FocusTimer(store: store, defaults: defaults, clock: { clock.now })
        XCTAssertNil(later.run)
        XCTAssertNil(later.finished)
        XCTAssertEqual(store.focusSessions.map(\.minutes), [25])
        XCTAssertNil(FocusTimer(store: store, defaults: defaults, clock: { clock.now }).run, "and is not counted twice")
        XCTAssertEqual(store.focusSessions.count, 1)
    }

    func testClockTextCountsHoursAndRoundsUpToTheSecond() {
        XCTAssertEqual(FocusTimer.clockText(0), "0:00")
        XCTAssertEqual(FocusTimer.clockText(59.2), "1:00")
        XCTAssertEqual(FocusTimer.clockText(61), "1:01")
        XCTAssertEqual(FocusTimer.clockText(3_900), "1:05:00")
    }

    // MARK: Review and sidebar month

    func testReviewAddsUpFocusPerTaskWithinTheWeek() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "Europe/London")!
        utc.firstWeekday = 2
        func date(_ day: Int, _ hour: Int) -> Date { utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        let renamed = PlannerTask(id: "t1", title: "Budget (final)", folderID: "f")
        let sessions = [
            FocusSession(taskID: "t1", title: "Budget", start: date(1, 9), minutes: 50),
            FocusSession(taskID: "t1", title: "Budget", start: date(2, 9), minutes: 25),
            FocusSession(taskID: "gone", title: "Deleted task", start: date(3, 9), minutes: 25),
            FocusSession(taskID: "t1", title: "Budget", start: date(8, 9), minutes: 50), // the week after
        ]
        let review = WeekReview.make(
            weekOf: date(3, 12), tasks: [renamed], events: [], habits: [], focus: sessions, now: date(3, 12), calendar: utc
        )
        XCTAssertEqual(review.focus.map(\.title), ["Budget (final)", "Deleted task"])
        XCTAssertEqual(review.focus.map(\.minutes), [75, 25])
        XCTAssertEqual(review.focus.map(\.sessions), [2, 1])
        XCTAssertEqual(review.focusMinutes, 100)
        XCTAssertEqual(review.focusSessions, 3)
    }

    func testPlannedDaysMarkEventsOnShowingCalendarsAndOpenTasks() throws {
        let day = planDay
        let store = makeStore()
        var shown = store.draftEvent(start: at(day, 9), minutes: 60)
        shown.title = "Shown"
        store.saveEvent(shown)
        var hidden = store.draftEvent(start: at(day.addingDays(1), 9), minutes: 60)
        hidden.title = "Hidden"
        hidden.calendarID = "cal-work"
        store.saveEvent(hidden)
        store.toggleCalendarVisibility("cal-work")
        store.saveTask(task("Open", due: day.addingDays(2)))
        store.saveTask(PlannerTask(title: "Done", due: day.addingDays(3), isDone: true, folderID: "folder-inbox"))
        var long = store.draftEvent(start: at(day.addingDays(5), 22), minutes: 4 * 60) // runs past midnight
        long.title = "Night shift"
        store.saveEvent(long)

        let planned = store.plannedDays(in: DateInterval(start: day, end: day.addingDays(10)))
        XCTAssertEqual(planned, [day, day.addingDays(2), day.addingDays(5), day.addingDays(6)])
    }
}

extension PlanningAndFocusTests {
    func testTickingTheTaskOffEndsItsFocusSessionAndKeepsTheTime() throws {
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let subject = try XCTUnwrap(store.saveTask(PlannerTask(title: "Quick win", folderID: "folder-inbox")))
        var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let timer = FocusTimer(store: store, clock: { now })
        timer.start(task: subject, minutes: 25)
        now = now.addingTimeInterval(9 * 60)
        store.toggleTask(subject.id)
        timer.refresh()
        XCTAssertNil(timer.run)
        XCTAssertEqual(store.focusSessions.map(\.minutes), [9])
    }
}
