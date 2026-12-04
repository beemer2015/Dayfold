import EventKit
import XCTest
@testable import Dayfold

/// Repeating events and tasks: the date arithmetic, how a series is stored and changed, and the
/// translation to and from Apple's repeat rules.
@MainActor
final class RecurrenceTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func starts(_ rule: RepeatRule, first: Date, until: Date? = nil, from: Date, to: Date) -> [Date] {
        Recurrence.starts(rule: rule, first: first, until: until, in: DateInterval(start: from, end: to), calendar: calendar)
    }

    private func makeStore() -> PlannerStore { PlannerStore(fileURL: nil, seed: SavedState(mode: .local)) }

    // MARK: Date arithmetic

    func testDailyWeeklyAndFortnightlyStarts() {
        let first = date(2026, 12, 1, 9, 30) // a Tuesday
        XCTAssertEqual(
            starts(.daily, first: first, from: date(2026, 12, 3), to: date(2026, 12, 6)),
            [date(2026, 12, 3, 9, 30), date(2026, 12, 4, 9, 30), date(2026, 12, 5, 9, 30)]
        )
        XCTAssertEqual(
            starts(.weekly, first: first, from: date(2026, 12, 1), to: date(2026, 12, 20)),
            [date(2026, 12, 1, 9, 30), date(2026, 12, 8, 9, 30), date(2026, 12, 15, 9, 30)]
        )
        XCTAssertEqual(
            starts(.biweekly, first: first, from: date(2026, 12, 2), to: date(2027, 1, 1)),
            [date(2026, 12, 15, 9, 30), date(2026, 12, 29, 9, 30)]
        )
        // Nothing before the series begins, and nothing after it was cut short.
        XCTAssertEqual(starts(.daily, first: first, from: date(2026, 11, 20), to: date(2026, 12, 2)), [first])
        XCTAssertEqual(
            starts(.daily, first: first, until: date(2026, 12, 2, 23, 59), from: date(2026, 12, 1), to: date(2026, 12, 10)),
            [first, date(2026, 12, 2, 9, 30)]
        )
    }

    func testWeekdaysSkipTheWeekend() {
        let first = date(2026, 12, 3, 8) // a Thursday
        XCTAssertEqual(
            starts(.weekdays, first: first, from: date(2026, 12, 3), to: date(2026, 12, 9)),
            [date(2026, 12, 3, 8), date(2026, 12, 4, 8), date(2026, 12, 7, 8), date(2026, 12, 8, 8)]
        )
    }

    func testMonthlyReturnsToTheSameDayAfterAShortMonth() {
        let first = date(2026, 1, 31, 10)
        XCTAssertEqual(
            starts(.monthly, first: first, from: date(2026, 2, 1), to: date(2026, 4, 1)),
            [date(2026, 2, 28, 10), date(2026, 3, 31, 10)]
        )
        XCTAssertEqual(
            starts(.yearly, first: date(2024, 2, 29), from: date(2025, 1, 1), to: date(2028, 12, 31)),
            [date(2025, 2, 28), date(2026, 2, 28), date(2027, 2, 28), date(2028, 2, 29)]
        )
    }

    func testOccurrencesKeepTheirClockTimeAcrossAClockChange() {
        // Clocks in London go forward on 28 March 2027.
        let first = date(2027, 3, 26, 9)
        let found = starts(.daily, first: first, from: date(2027, 3, 27), to: date(2027, 3, 30))
        XCTAssertEqual(found, [date(2027, 3, 27, 9), date(2027, 3, 28, 9), date(2027, 3, 29, 9)])
    }

    func testASeriesBegunYearsAgoIsFoundWithoutWalkingFromItsStart() {
        let first = date(2015, 6, 1, 7)
        XCTAssertEqual(starts(.daily, first: first, from: date(2026, 12, 3), to: date(2026, 12, 4)), [date(2026, 12, 3, 7)])
        XCTAssertEqual(starts(.weekly, first: first, from: date(2026, 12, 1), to: date(2026, 12, 8)), [date(2026, 12, 7, 7)])
        XCTAssertEqual(starts(.monthly, first: first, from: date(2026, 12, 1), to: date(2027, 1, 1)), [date(2026, 12, 1, 7)])
    }

    func testNextComesAfterBothTheDueDateAndNow() {
        let due = date(2026, 12, 1)
        // Ticked off on the day: tomorrow.
        XCTAssertEqual(Recurrence.next(after: due, rule: .daily, now: date(2026, 12, 1, 10), calendar: calendar), date(2026, 12, 2))
        // Ticked off five days late: tomorrow, not four days ago.
        XCTAssertEqual(Recurrence.next(after: due, rule: .daily, now: date(2026, 12, 6, 10), calendar: calendar), date(2026, 12, 7))
        // Ticked off early: the one after the due date.
        XCTAssertEqual(Recurrence.next(after: due, rule: .weekly, now: date(2026, 11, 28), calendar: calendar), date(2026, 12, 8))
        XCTAssertEqual(Recurrence.next(after: due, rule: .weekly, now: date(2026, 12, 20, 9), calendar: calendar), date(2026, 12, 22))
        XCTAssertNil(Recurrence.next(after: due, rule: .custom, now: due, calendar: calendar))
    }

    func testExpandMakesOneCopyPerOccurrenceAndLeavesOneOffEventsAlone() {
        let series = PlannerEvent(
            id: "s", title: "Stand-up", start: date(2026, 12, 1, 9), end: date(2026, 12, 1, 9, 15), calendarID: "c",
            repeatRule: .daily, skipped: [date(2026, 12, 3, 9)]
        )
        let single = PlannerEvent(id: "x", title: "Dentist", start: date(2026, 12, 2, 11), end: date(2026, 12, 2, 12), calendarID: "c")
        let shown = Recurrence.expand([series, single], in: DateInterval(start: date(2026, 12, 1), end: date(2026, 12, 5)), calendar: calendar)
        XCTAssertEqual(shown.map(\.start), [date(2026, 12, 1, 9), date(2026, 12, 2, 9), date(2026, 12, 4, 9), date(2026, 12, 2, 11)])
        XCTAssertEqual(shown[1].end, date(2026, 12, 2, 9, 15))
        XCTAssertEqual(shown[1].sourceID, "s")
        XCTAssertEqual(shown[1].occurrenceStart, date(2026, 12, 2, 9))
        XCTAssertEqual(Set(shown.map(\.id)).count, 4)
        XCTAssertEqual(shown[3], single)
    }

    func testExpandIncludesAnOccurrenceThatBeganBeforeTheRangeButRunsIntoIt() {
        let series = PlannerEvent(
            id: "s", title: "Night shift", start: date(2026, 12, 1, 22), end: date(2026, 12, 2, 6), calendarID: "c", repeatRule: .daily
        )
        let shown = Recurrence.expand([series], in: DateInterval(start: date(2026, 12, 3), end: date(2026, 12, 4)), calendar: calendar)
        XCTAssertEqual(shown.map(\.start), [date(2026, 12, 2, 22), date(2026, 12, 3, 22)])
    }

    // MARK: The store, with plans kept on this Mac

    private func repeatingEvent(in store: PlannerStore, rule: RepeatRule = .daily) -> PlannerEvent {
        var event = store.draftEvent(start: Date().startOfDay.addingMinutes(9 * 60))
        event.title = "Stand-up"
        event.repeatRule = rule
        return store.saveEvent(event)!
    }

    private func titles(_ store: PlannerStore, day offset: Int) -> [String] {
        store.events(on: Date().startOfDay.addingDays(offset)).map(\.title)
    }

    func testARepeatingEventShowsOnEveryDayAndIsStoredOnce() {
        let store = makeStore()
        let saved = repeatingEvent(in: store)
        XCTAssertEqual(saved.occurrenceStart, saved.start)
        XCTAssertNotNil(store.event(saved.id))
        for offset in [0, 1, 30, 200] { XCTAssertEqual(titles(store, day: offset), ["Stand-up"], "day \(offset)") }
        XCTAssertEqual(titles(store, day: -1), [])
        XCTAssertEqual(store.savedState.local.events.count, 1)
        XCTAssertEqual(store.savedState.local.events.first?.repeatRule, .daily)
        XCTAssertNil(store.savedState.local.events.first?.sourceID)
    }

    func testMovingOneOccurrenceLeavesTheRestOfTheSeriesAlone() throws {
        let store = makeStore()
        _ = repeatingEvent(in: store)
        var third = try XCTUnwrap(store.events(on: Date().startOfDay.addingDays(2)).first)
        third.start = third.start.addingMinutes(120)
        third.end = third.end.addingMinutes(120)
        third.title = "Late stand-up"
        let moved = try XCTUnwrap(store.saveEvent(third))
        XCTAssertNil(moved.repeatRule)
        XCTAssertEqual(titles(store, day: 2), ["Late stand-up"])
        XCTAssertEqual(titles(store, day: 1), ["Stand-up"])
        XCTAssertEqual(titles(store, day: 3), ["Stand-up"])
        XCTAssertEqual(store.savedState.local.events.count, 2)
        // Saving an occurrence without changing it does not pull it out of the series.
        let fourth = try XCTUnwrap(store.events(on: Date().startOfDay.addingDays(3)).first)
        store.saveEvent(fourth)
        XCTAssertEqual(store.savedState.local.events.count, 2)
    }

    func testChangingThisAndFutureSplitsTheSeries() throws {
        let store = makeStore()
        _ = repeatingEvent(in: store)
        var third = try XCTUnwrap(store.events(on: Date().startOfDay.addingDays(2)).first)
        third.title = "Sync"
        store.saveEvent(third, scope: .future)
        XCTAssertEqual((0...4).map { titles(store, day: $0) }, [["Stand-up"], ["Stand-up"], ["Sync"], ["Sync"], ["Sync"]])
        // From the first occurrence, it is the whole series, changed in place.
        var first = try XCTUnwrap(store.events(on: Date()).first)
        first.title = "Morning"
        store.saveEvent(first, scope: .future)
        XCTAssertEqual((0...2).map { titles(store, day: $0) }, [["Morning"], ["Morning"], ["Sync"]])
        XCTAssertEqual(store.savedState.local.events.count, 2)
    }

    func testChangingTheRuleAppliesFromThatOccurrenceOn() throws {
        let store = makeStore()
        _ = repeatingEvent(in: store)
        var second = try XCTUnwrap(store.events(on: Date().startOfDay.addingDays(1)).first)
        second.repeatRule = nil
        store.saveEvent(second)
        XCTAssertEqual((0...3).map { titles(store, day: $0) }, [["Stand-up"], ["Stand-up"], [], []])
    }

    func testDeletingOneOccurrenceOrTheRestAndUndoingIt() throws {
        let store = makeStore()
        _ = repeatingEvent(in: store)
        let second = try XCTUnwrap(store.events(on: Date().startOfDay.addingDays(1)).first)
        store.deleteEvent(second.id)
        XCTAssertEqual((0...2).map { titles(store, day: $0) }, [["Stand-up"], [], ["Stand-up"]])
        store.undoLast()
        XCTAssertEqual(titles(store, day: 1), ["Stand-up"])

        let fourth = try XCTUnwrap(store.events(on: Date().startOfDay.addingDays(3)).first)
        store.deleteEvent(fourth.id, scope: .future)
        XCTAssertEqual((2...5).map { titles(store, day: $0) }, [["Stand-up"], [], [], []])
        store.undoLast()
        XCTAssertEqual(titles(store, day: 5), ["Stand-up"])

        let first = try XCTUnwrap(store.events(on: Date()).first)
        store.deleteEvent(first.id, scope: .future)
        XCTAssertTrue(store.events.isEmpty)
        XCTAssertTrue(store.savedState.local.events.isEmpty)
    }

    func testOneOffEventsStillSaveMoveAndDelete() throws {
        let store = makeStore()
        var event = store.draftEvent(start: Date().startOfDay.addingMinutes(600))
        event.title = "Dentist"
        let saved = try XCTUnwrap(store.saveEvent(event))
        XCTAssertEqual(saved.id, event.id)
        store.move(payload: "event:\(saved.id)", to: Date().startOfDay.addingDays(2))
        XCTAssertEqual(titles(store, day: 2), ["Dentist"])
        XCTAssertEqual(store.savedState.local.events.count, 1)
        store.deleteEvent(saved.id)
        XCTAssertTrue(store.savedState.local.events.isEmpty)
        store.undoLast()
        XCTAssertEqual(titles(store, day: 2), ["Dentist"])
    }

    func testARepeatingEventFarInTheFutureIsShownOnceTheCalendarGetsThere() {
        let store = makeStore()
        var event = store.draftEvent(start: Date().startOfDay.addingDays(500).addingMinutes(600))
        event.title = "Renewal"
        event.repeatRule = .yearly
        let saved = store.saveEvent(event)
        XCTAssertNotNil(saved.flatMap { store.event($0.id) })
        XCTAssertEqual(titles(store, day: 500), ["Renewal"])
        store.ensureEventsLoaded(around: Date().startOfDay.addingDays(865))
        XCTAssertEqual(store.events.filter { $0.title == "Renewal" }.count, 2)
    }

    func testCompletingARepeatingTaskBringsItRoundAgain() throws {
        let store = makeStore()
        var task = PlannerTask(title: "Water the plants", folderID: store.defaultFolderID)
        task.due = Date().startOfDay
        task.repeatRule = .weekly
        task.subtasks = [Subtask(title: "Balcony", isDone: true)]
        store.saveTask(task)

        store.toggleTask(task.id)
        XCTAssertEqual(store.tasks.count, 2)
        let done = try XCTUnwrap(store.task(task.id))
        XCTAssertTrue(done.isDone)
        XCTAssertNil(done.repeatRule)
        let next = try XCTUnwrap(store.tasks.first { !$0.isDone })
        XCTAssertEqual(next.due, Date().startOfDay.addingDays(7))
        XCTAssertEqual(next.repeatRule, .weekly)
        XCTAssertEqual(next.subtasks.map(\.isDone), [false])

        // Undo puts back the one task, still repeating.
        store.undoLast()
        XCTAssertEqual(store.tasks.count, 1)
        XCTAssertEqual(store.task(task.id)?.isDone, false)
        XCTAssertEqual(store.task(task.id)?.repeatRule, .weekly)
    }

    func testQuickAddUnderstandsRepeats() {
        let parser = QuickParser(calendar: calendar)
        let now = date(2026, 12, 1, 8) // a Tuesday
        XCTAssertEqual(parser.parse("Water the plants every week", now: now).repeatRule, .weekly)
        XCTAssertEqual(parser.parse("Water the plants every week", now: now).title, "Water the plants")
        XCTAssertEqual(parser.parse("Stand-up every weekday 9:30", now: now).repeatRule, .weekdays)
        XCTAssertEqual(parser.parse("Pay rent every month", now: now).repeatRule, .monthly)
        XCTAssertEqual(parser.parse("Review every other week", now: now).repeatRule, .biweekly)
        XCTAssertEqual(parser.parse("Review every 2 weeks", now: now).title, "Review")
        XCTAssertEqual(parser.parse("Vitamins daily", now: now).repeatRule, .daily)
        let friday = parser.parse("Gym every fri 6pm", now: now)
        XCTAssertEqual(friday.repeatRule, .weekly)
        XCTAssertEqual(friday.day, date(2026, 12, 4))
        // A repeat word in the middle of a title is just a word.
        let report = parser.parse("Send weekly report fri", now: now)
        XCTAssertNil(report.repeatRule)
        XCTAssertEqual(report.title, "Send weekly report")
        XCTAssertEqual(parser.parse("Thank every volunteer", now: now).title, "Thank every volunteer")
    }

    func testQuickAddGivesARepeatingTaskADayToRepeatFrom() throws {
        let store = makeStore()
        guard case .task(let id) = store.add(QuickParser().parse("Vitamins every day")) else { return XCTFail("expected a task") }
        let task = try XCTUnwrap(store.task(id))
        XCTAssertEqual(task.repeatRule, .daily)
        XCTAssertEqual(task.due, Date().startOfDay)
    }

    // MARK: Apple's repeat rules

    func testRulesTranslateToAppleAndBack() {
        for rule in RepeatRule.choices {
            let apple = EventKitSource.ekRule(rule)
            XCTAssertNotNil(apple, rule.rawValue)
            XCTAssertEqual(EventKitSource.repeatRule(apple.map { [$0] }), rule, rule.rawValue)
        }
        XCTAssertNil(EventKitSource.ekRule(.custom))
        XCTAssertNil(EventKitSource.repeatRule(nil))
        XCTAssertNil(EventKitSource.repeatRule([]))
    }

    func testAppleRulesWithoutADayfoldNameAreCustom() {
        let everyThreeDays = EKRecurrenceRule(recurrenceWith: .daily, interval: 3, end: nil)
        let lastFriday = EKRecurrenceRule(
            recurrenceWith: .monthly, interval: 1, daysOfTheWeek: [EKRecurrenceDayOfWeek(.friday, weekNumber: -1)],
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil
        )
        let mondayAndThursday = EKRecurrenceRule(
            recurrenceWith: .weekly, interval: 1, daysOfTheWeek: [EKRecurrenceDayOfWeek(.monday), EKRecurrenceDayOfWeek(.thursday)],
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil
        )
        let onTuesdays = EKRecurrenceRule(
            recurrenceWith: .weekly, interval: 1, daysOfTheWeek: [EKRecurrenceDayOfWeek(.tuesday)],
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil
        )
        XCTAssertEqual(EventKitSource.repeatRule([everyThreeDays]), .custom)
        XCTAssertEqual(EventKitSource.repeatRule([lastFriday]), .custom)
        XCTAssertEqual(EventKitSource.repeatRule([mondayAndThursday]), .custom)
        XCTAssertEqual(EventKitSource.repeatRule([onTuesdays]), .weekly)
    }

    func testOlderSavedFilesWithoutRepeatFieldsStillLoad() throws {
        let json = """
        {"local":{"events":[{"id":"e","title":"Old","start":0,"end":3600,"isAllDay":false,"calendarID":"c","location":"","notes":""}],
        "tasks":[{"id":"t","title":"Old task","notes":"","hasTime":false,"isDone":false,"priority":0,"folderID":"f","tags":[],"subtasks":[]}],
        "folders":[],"calendars":[]},"notes":[],"habits":[],"taskMeta":{}}
        """
        let state = try JSONDecoder().decode(SavedState.self, from: Data(json.utf8))
        XCTAssertNil(state.local.events.first?.repeatRule)
        XCTAssertNil(state.local.tasks.first?.repeatRule)
    }
}
