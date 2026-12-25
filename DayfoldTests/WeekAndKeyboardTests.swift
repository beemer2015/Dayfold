import XCTest
@testable import Dayfold

/// The weekly review's numbers, keyboard movement through task lists, dropping tasks onto the
/// calendar, and ticking tasks off from the widget.
@MainActor
final class WeekAndKeyboardTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 2 // Monday
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private func makeStore() -> PlannerStore { PlannerStore(fileURL: nil, seed: SavedState(mode: .local)) }

    // MARK: Weekly review

    private func done(_ title: String, at completed: Date) -> PlannerTask {
        PlannerTask(title: title, isDone: true, completedAt: completed, folderID: "f")
    }

    func testReviewCountsCompletedTasksByDayAndComparesWithTheWeekBefore() {
        // Monday 30 November to Sunday 6 December 2026; "now" is Thursday.
        let now = date(2026, 12, 3, 12)
        let tasks = [
            done("a", at: date(2026, 11, 30, 9)), done("b", at: date(2026, 12, 2, 8)), done("c", at: date(2026, 12, 2, 23, 59)),
            done("before", at: date(2026, 11, 27, 9)), done("long ago", at: date(2026, 10, 1, 9)),
            PlannerTask(title: "open", folderID: "f"),
        ]
        let review = WeekReview.make(weekOf: now, tasks: tasks, events: [], habits: [], now: now, calendar: calendar)
        XCTAssertEqual(review.start, date(2026, 11, 30))
        XCTAssertEqual(review.days.map(\.completed), [1, 0, 2, 0, 0, 0, 0])
        XCTAssertEqual(review.completed.map(\.title), ["c", "b", "a"])
        XCTAssertEqual(review.completedWeekBefore, 1)
        XCTAssertEqual(review.daysElapsed, 4)
        XCTAssertEqual(review.days.map(\.isFuture), [false, false, false, false, true, true, true])
    }

    func testReviewFindsWhatSlipped() {
        let now = date(2026, 12, 3, 12)
        let tasks = [
            PlannerTask(id: "late", title: "Late", due: date(2026, 12, 1), folderID: "f"),
            PlannerTask(id: "today", title: "Due today", due: date(2026, 12, 3), folderID: "f"),
            PlannerTask(id: "lastweek", title: "From last week", due: date(2026, 11, 25), folderID: "f"),
            PlannerTask(id: "done", title: "Done late", due: date(2026, 12, 1), isDone: true, completedAt: now, folderID: "f"),
            PlannerTask(id: "undated", title: "No date", folderID: "f"),
        ]
        let review = WeekReview.make(weekOf: now, tasks: tasks, events: [], habits: [], now: now, calendar: calendar)
        XCTAssertEqual(review.slipped.map(\.id), ["late"])
    }

    func testReviewAddsUpEventTimePerCalendarWithoutCountingOverlapsTwice() {
        let now = date(2026, 12, 3, 12)
        func event(_ start: Date, _ end: Date, _ calendarID: String, allDay: Bool = false) -> PlannerEvent {
            PlannerEvent(title: "e", start: start, end: end, isAllDay: allDay, calendarID: calendarID)
        }
        let events = [
            event(date(2026, 12, 1, 9), date(2026, 12, 1, 10), "work"),
            event(date(2026, 12, 1, 9, 30), date(2026, 12, 1, 11), "work"), // overlaps the first: 9–11 is 2 hours
            event(date(2026, 12, 1, 9), date(2026, 12, 1, 9, 30), "home"),
            event(date(2026, 12, 2, 23), date(2026, 12, 3, 1), "home"), // crosses midnight: an hour each day
            event(date(2026, 12, 4), date(2026, 12, 4, 23, 59), "home", allDay: true),
            event(date(2026, 12, 1, 12), date(2026, 12, 1, 13), "hidden"),
            event(date(2026, 12, 8, 9), date(2026, 12, 8, 10), "work"), // next week
        ]
        let review = WeekReview.make(
            weekOf: now, tasks: [], events: events, habits: [], hiddenCalendarIDs: ["hidden"], now: now, calendar: calendar
        )
        XCTAssertEqual(review.days.map(\.scheduledMinutes), [0, 150, 60, 60, 0, 0, 0])
        XCTAssertEqual(review.scheduledMinutes, 270)
        XCTAssertEqual(review.busiestDay?.date, date(2026, 12, 1))
        XCTAssertEqual(
            review.slices.map { "\($0.calendarID) \($0.minutes)" },
            ["home 30", "work 120", "home 60", "home 60"]
        )
    }

    func testReviewHabitRateCountsOnlyDaysThatHaveBegun() {
        let now = date(2026, 12, 3, 12) // the fourth day of the week
        var read = Habit(name: "Read")
        read.completions = [key(date(2026, 11, 30)), key(date(2026, 12, 1)), key(date(2026, 12, 3)), key(date(2026, 11, 20))]
        let stretch = Habit(name: "Stretch")
        let review = WeekReview.make(weekOf: now, tasks: [], events: [], habits: [read, stretch], now: now, calendar: calendar)
        XCTAssertEqual(review.habits.map(\.days), [[true, true, false, true, false, false, false], Array(repeating: false, count: 7)])
        XCTAssertEqual(review.habits.map(\.count), [3, 0])
        XCTAssertEqual(review.habitRate ?? -1, 3.0 / 8.0, accuracy: 0.0001)
        XCTAssertNil(WeekReview.make(weekOf: now, tasks: [], events: [], habits: [], now: now, calendar: calendar).habitRate)
    }

    func testAnEarlierWeekIsCountedInFull() {
        let now = date(2026, 12, 3, 12)
        let review = WeekReview.make(weekOf: date(2026, 11, 25), tasks: [], events: [], habits: [Habit(name: "Read")], now: now, calendar: calendar)
        XCTAssertEqual(review.start, date(2026, 11, 23))
        XCTAssertEqual(review.daysElapsed, 7)
        XCTAssertFalse(review.days.contains(where: \.isFuture))
    }

    // MARK: Keyboard

    func testArrowKeysMoveThroughTheListAndStopAtItsEnds() {
        let order = ["a", "b", "c"]
        XCTAssertEqual(TaskKeys.move(from: nil, by: 1, in: order), "a")
        XCTAssertEqual(TaskKeys.move(from: nil, by: -1, in: order), "c")
        XCTAssertEqual(TaskKeys.move(from: "a", by: 1, in: order), "b")
        XCTAssertEqual(TaskKeys.move(from: "c", by: 1, in: order), "c")
        XCTAssertEqual(TaskKeys.move(from: "a", by: -1, in: order), "a")
        // A selection that is no longer on screen starts again from the top or bottom.
        XCTAssertEqual(TaskKeys.move(from: "gone", by: 1, in: order), "a")
        XCTAssertNil(TaskKeys.move(from: "a", by: 1, in: []))
    }

    // MARK: Dropping onto the calendar

    func testDroppingATaskOnATimeGivesItThatTime() throws {
        let store = makeStore()
        let task = try XCTUnwrap(store.saveTask(PlannerTask(title: "Call the bank", folderID: store.defaultFolderID)))
        let slot = Date().startOfDay.addingDays(1).addingMinutes(14 * 60 + 15)
        store.schedule(payload: "task:\(task.id)", at: slot)
        XCTAssertEqual(store.task(task.id)?.due, slot)
        XCTAssertEqual(store.task(task.id)?.hasTime, true)

        // Dropped on a day's heading it keeps the day and loses the time.
        store.unschedule(payload: "task:\(task.id)", on: Date().startOfDay.addingDays(3).addingMinutes(600))
        XCTAssertEqual(store.task(task.id)?.due, Date().startOfDay.addingDays(3))
        XCTAssertEqual(store.task(task.id)?.hasTime, false)
    }

    func testDroppingAnEventOnATimeMovesItAndKeepsItsLength() throws {
        let store = makeStore()
        var event = store.draftEvent(start: Date().startOfDay.addingMinutes(9 * 60), minutes: 45)
        event.title = "Review"
        let saved = try XCTUnwrap(store.saveEvent(event))
        let slot = Date().startOfDay.addingDays(2).addingMinutes(16 * 60)
        store.schedule(payload: "event:\(saved.id)", at: slot)
        XCTAssertEqual(store.event(saved.id)?.start, slot)
        XCTAssertEqual(store.event(saved.id)?.end, slot.addingMinutes(45))
        // Something that isn't one of Dayfold's own items is ignored.
        store.schedule(payload: "some text from another app", at: slot)
        XCTAssertEqual(store.events.count, 1)
    }

    // MARK: Widget tick-off

    func testAWidgetRequestIsQueuedReplacedAndCleared() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("pending.json")
        XCTAssertEqual(WidgetToggle.pending(at: url), [])
        try WidgetToggle.queue(WidgetToggle(taskID: "a", isDone: true), at: url)
        try WidgetToggle.queue(WidgetToggle(taskID: "b", isDone: true), at: url)
        try WidgetToggle.queue(WidgetToggle(taskID: "a", isDone: false), at: url)
        XCTAssertEqual(WidgetToggle.pending(at: url), [WidgetToggle(taskID: "b", isDone: true), WidgetToggle(taskID: "a", isDone: false)])
        WidgetToggle.clear(at: url)
        XCTAssertEqual(WidgetToggle.pending(at: url), [])
    }

    func testTheSnapshotShowsATickStraightAway() {
        var snapshot = WidgetSnapshot(day: Date().startOfDay, tasks: [
            .init(id: "a", title: "A", due: nil, hasTime: false, isOverdue: false, isDone: false, isImportant: false, colorHex: "#000000"),
        ])
        XCTAssertTrue(snapshot.setDone(true, taskID: "a"))
        XCTAssertEqual(snapshot.openTasks.count, 0)
        XCTAssertFalse(snapshot.setDone(true, taskID: "a"))
        XCTAssertFalse(snapshot.setDone(true, taskID: "missing"))
    }

    #if os(macOS) // The widgets are only on the Mac so far.
    func testWidgetRequestsAreAppliedOnceAndIgnoreMissingTasks() throws {
        let store = makeStore()
        let task = try XCTUnwrap(store.saveTask(PlannerTask(title: "Reply to landlord", due: Date().startOfDay, folderID: store.defaultFolderID)))
        let requests = [WidgetToggle(taskID: task.id, isDone: true), WidgetToggle(taskID: "missing", isDone: true)]
        WidgetFeed.apply(requests, to: store)
        XCTAssertEqual(store.task(task.id)?.isDone, true)
        // The same request again changes nothing: it says what the task should be, not "flip it".
        WidgetFeed.apply(requests, to: store)
        XCTAssertEqual(store.task(task.id)?.isDone, true)
        XCTAssertNil(store.toast)
    }
    #endif
}
