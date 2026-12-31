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

    func testEveryFewDaysWeeksMonthsAndYears() {
        let first = date(2026, 12, 1, 9) // a Tuesday
        XCTAssertEqual(
            starts(RepeatRule(unit: .day, interval: 3), first: first, from: date(2026, 12, 2), to: date(2026, 12, 11)),
            [date(2026, 12, 4, 9), date(2026, 12, 7, 9), date(2026, 12, 10, 9)]
        )
        XCTAssertEqual(
            starts(RepeatRule(unit: .month, interval: 3), first: first, from: date(2026, 12, 2), to: date(2027, 7, 1)),
            [date(2027, 3, 1, 9), date(2027, 6, 1, 9)]
        )
        XCTAssertEqual(
            starts(RepeatRule(unit: .year, interval: 2), first: first, from: date(2027, 1, 1), to: date(2031, 1, 1)),
            [date(2028, 12, 1, 9), date(2030, 12, 1, 9)]
        )
        // Begun long ago, still found without walking from the start.
        XCTAssertEqual(
            starts(RepeatRule(unit: .day, interval: 10), first: date(2016, 1, 1, 9), from: date(2026, 12, 1), to: date(2026, 12, 11)),
            [date(2026, 12, 4, 9)]
        )
    }

    func testChosenDaysOfTheWeek() {
        let first = date(2026, 12, 1, 7) // a Tuesday
        let monWedFri = RepeatRule(unit: .week, weekdays: [2, 4, 6])
        // The first one counts even though it's a Tuesday; after that only the chosen days.
        XCTAssertEqual(
            starts(monWedFri, first: first, from: date(2026, 12, 1), to: date(2026, 12, 8)),
            [first, date(2026, 12, 2, 7), date(2026, 12, 4, 7), date(2026, 12, 7, 7)]
        )
        // Every other week, on Tuesday and Thursday.
        let fortnightly = RepeatRule(unit: .week, interval: 2, weekdays: [3, 5])
        XCTAssertEqual(
            starts(fortnightly, first: first, from: date(2026, 12, 1), to: date(2026, 12, 25)),
            [first, date(2026, 12, 3, 7), date(2026, 12, 15, 7), date(2026, 12, 17, 7)]
        )
        XCTAssertEqual(Recurrence.next(after: first, rule: monWedFri, now: first, calendar: calendar), date(2026, 12, 2, 7))
    }

    func testADayOfTheWeekInTheMonth() {
        let lastFriday = RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1)
        let first = date(2026, 12, 25, 18) // the last Friday of December
        XCTAssertEqual(
            starts(lastFriday, first: first, from: date(2026, 12, 1), to: date(2027, 4, 1)),
            [first, date(2027, 1, 29, 18), date(2027, 2, 26, 18), date(2027, 3, 26, 18)]
        )
        // Set up early in a month, the same month's one comes next.
        XCTAssertEqual(Recurrence.next(after: date(2027, 1, 5, 18), rule: lastFriday, now: date(2027, 1, 5), calendar: calendar), date(2027, 1, 29, 18))
        let secondTuesday = RepeatRule(unit: .month, interval: 2, weekdays: [3], weekOfMonth: 2)
        XCTAssertEqual(
            starts(secondTuesday, first: date(2026, 12, 8, 9), from: date(2026, 12, 9), to: date(2027, 6, 1)),
            [date(2027, 2, 9, 9), date(2027, 4, 13, 9)]
        )
        XCTAssertTrue(Recurrence.isInSeries(date(2027, 1, 29), rule: lastFriday, calendar: calendar))
        XCTAssertFalse(Recurrence.isInSeries(date(2027, 1, 22), rule: lastFriday, calendar: calendar))
    }

    func testRulesReadNaturally() {
        XCTAssertEqual(RepeatRule.weekly.label, "Every week")
        XCTAssertEqual(RepeatRule.biweekly.label, "Every 2 weeks")
        XCTAssertEqual(RepeatRule.weekdays.label, "Every weekday")
        XCTAssertEqual(RepeatRule(unit: .day, interval: 3).label, "Every 3 days")
        XCTAssertEqual(RepeatRule(unit: .week, weekdays: [2, 5]).label, "Every week on Monday and Thursday")
        XCTAssertEqual(RepeatRule(unit: .week, weekdays: [2, 4, 6]).label, "Every week on Mon, Wed, Fri")
        XCTAssertEqual(RepeatRule(unit: .week, weekdays: [2, 4, 6]).shortLabel, "Mon, Wed, Fri")
        XCTAssertEqual(RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1).label, "Every month on the last Friday")
        XCTAssertEqual(RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1).shortLabel, "Last Friday")
        XCTAssertEqual(RepeatRule(unit: .month, interval: 2, weekdays: [3], weekOfMonth: 2).label, "Every 2 months on the second Tuesday")
        XCTAssertEqual(RepeatRule.custom.label, "Custom")
        // One day, the day it begins on, is plain "every week".
        XCTAssertEqual(RepeatRule(unit: .week, weekdays: [3]).normalized(start: date(2026, 12, 1), calendar: calendar), .weekly)
        XCTAssertEqual(RepeatRule(unit: .week, weekdays: [4]).normalized(start: date(2026, 12, 1), calendar: calendar).weekdays, [4])
    }

    func testRulesSaveAsBeforeAndNewOnesRoundTrip() throws {
        let encoder = JSONEncoder()
        XCTAssertEqual(String(data: try encoder.encode(RepeatRule.weekly), encoding: .utf8), "\"weekly\"")
        XCTAssertEqual(String(data: try encoder.encode(RepeatRule.biweekly), encoding: .utf8), "\"biweekly\"")
        for name in ["daily", "weekdays", "weekly", "biweekly", "monthly", "yearly", "custom"] {
            XCTAssertNoThrow(try JSONDecoder().decode(RepeatRule.self, from: Data("\"\(name)\"".utf8)), name)
        }
        for rule in [RepeatRule(unit: .day, interval: 3), RepeatRule(unit: .week, weekdays: [2, 4, 6]),
                     RepeatRule(unit: .month, interval: 2, weekdays: [3], weekOfMonth: 2)] {
            let back = try JSONDecoder().decode(RepeatRule.self, from: encoder.encode(rule))
            XCTAssertEqual(back, rule)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(RepeatRule.self, from: Data("\"hourly\"".utf8)))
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
        XCTAssertEqual(store.toast?.message, "Completed “Water the plants” · next \(DayText.relative(Date().addingDays(7)))")

        // Undo puts back the one task, still repeating.
        store.undoLast()
        XCTAssertEqual(store.tasks.count, 1)
        XCTAssertEqual(store.task(task.id)?.isDone, false)
        XCTAssertEqual(store.task(task.id)?.repeatRule, .weekly)
        XCTAssertEqual(store.task(task.id)?.subtasks.map(\.isDone), [true])
    }

    /// Dayfold keeps a reminder's steps itself, so a tick on the phone doesn't untick them. The day they
    /// were kept for tells that the reminder has come round again since.
    func testTickedStepsBelongToTheirRound() throws {
        let day = try XCTUnwrap(Date(dayKey: "2026-12-29"))
        var task = PlannerTask(title: "Water the plants", due: day.addingMinutes(17 * 60), hasTime: true, folderID: "home", repeatRule: .weekly)
        task.subtasks = [Subtask(title: "Balcony", isDone: true)]
        let kept = try XCTUnwrap(TaskMeta(task))
        func hasComeRound(_ days: Int, _ rule: RepeatRule? = .weekly, minutes: Int = 0) -> Bool {
            var later = task
            later.due = day.addingDays(days).addingMinutes(minutes)
            later.repeatRule = rule
            return kept.isFromEarlierRound(than: later)
        }
        XCTAssertFalse(hasComeRound(0, minutes: 20 * 60), "another time on the same day")
        XCTAssertEqual([-3, 1, 6].map { hasComeRound($0) }, [false, false, false], "only moved")
        XCTAssertEqual([7, 8, 21].map { hasComeRound($0) }, [true, true, true])
        XCTAssertTrue(hasComeRound(1, .daily))
        XCTAssertTrue(hasComeRound(1, RepeatRule(unit: .week, interval: 1, weekdays: [3, 4])), "Tuesdays and Wednesdays")
        XCTAssertFalse(hasComeRound(30, nil), "a task that does not repeat")
        XCTAssertFalse(hasComeRound(30, .custom), "a repeat Dayfold can't work out")

        // Finished for good, or without a date, there is no new round.
        var last = task
        last.due = day.addingDays(7)
        last.isDone = true
        XCTAssertFalse(kept.isFromEarlierRound(than: last))
        var undated = task
        undated.due = nil
        XCTAssertFalse(kept.isFromEarlierRound(than: undated))

        // What an older version kept doesn't say which round it is from.
        let old = try JSONDecoder().decode(TaskMeta.self, from: Data(#"{"tags":["home"],"subtasks":[]}"#.utf8))
        XCTAssertNil(old.dueDay)
        var later = task
        later.due = day.addingDays(7)
        XCTAssertFalse(old.isFromEarlierRound(than: later))
        XCTAssertEqual(try JSONDecoder().decode(TaskMeta.self, from: JSONEncoder().encode(kept)), kept)
    }

    func testDayNamesKeepTheirCapitalInASentence() {
        let now = date(2026, 12, 29, 12)
        XCTAssertEqual((-1...1).map { DayText.inSentence(now.addingDays($0), now: now) }, ["yesterday", "today", "tomorrow"])
        for days in [2, 6, 7, 40] {
            XCTAssertEqual(DayText.inSentence(now.addingDays(days), now: now), DayText.relative(now.addingDays(days), now: now))
        }
        XCTAssertEqual(["Tomorrow", "Fri, Jan 8"].map { DayText.inSentence($0) }, ["tomorrow", "Fri, Jan 8"])
    }

    /// Reminders leaves a finished copy each time a repeating one is ticked off. Undo deletes that copy,
    /// so it must never take another for it.
    func testTheFinishedCopyOfATickedReminderIsToldApart() {
        let due = date(2026, 12, 29, 17), ticked = date(2026, 12, 29, 18)
        func reminder(
            _ id: String, _ title: String = "Water the plants", list: String = "home", due: Date, hasTime: Bool = true, finished: TimeInterval?
        ) -> PlannerTask {
            var task = PlannerTask(id: id, title: title, due: due, hasTime: hasTime, folderID: list)
            task.isDone = finished != nil
            task.completedAt = finished.map { ticked.addingTimeInterval($0) }
            return task
        }
        let task = reminder("task", due: due, finished: nil)
        let copy = reminder("copy", due: due, finished: 0.7)
        let others = [
            task,
            reminder("the round before", due: due.addingDays(-7), finished: -2),
            reminder("another list", list: "work", due: due, finished: 0.7),
            reminder("another name", "Water the garden", due: due, finished: 0.7),
            reminder("the same day without a time", due: due, hasTime: false, finished: 0.7),
            reminder("finished earlier", due: due, finished: -60),
            reminder("still open", due: due, finished: nil),
        ]
        func found(_ tasks: [PlannerTask]) -> String? {
            EventKitSource.finishedCopy(of: task, tickedAt: ticked, among: tasks)?.id
        }
        XCTAssertEqual(found(others + [copy]), "copy")
        XCTAssertNil(found(others))
        XCTAssertEqual(found([reminder("its double", due: due, finished: -3), copy]), "copy", "the one finished closest to the tick")
        XCTAssertNil(found([reminder("task", due: due, finished: 0)]), "never the task itself, when that was its last round")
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
        XCTAssertEqual(parser.parse("Review every 2 weeks", now: now).repeatRule, .biweekly)
        let backup = parser.parse("Back up the laptop every 3 days", now: now)
        XCTAssertEqual(backup.repeatRule, RepeatRule(unit: .day, interval: 3))
        XCTAssertEqual(backup.title, "Back up the laptop")
        XCTAssertEqual(parser.parse("Dentist check every six months", now: now).repeatRule, RepeatRule(unit: .month, interval: 6))
        let gym = parser.parse("Gym every mon and thu 7am", now: now)
        XCTAssertEqual(gym.repeatRule, RepeatRule(unit: .week, weekdays: [2, 5]))
        XCTAssertEqual(gym.day, date(2026, 12, 3), "the first of those days still to come")
        XCTAssertEqual(gym.title, "Gym")
        XCTAssertEqual(parser.parse("Swim every mon, wed, fri", now: now).repeatRule, RepeatRule(unit: .week, weekdays: [2, 4, 6]))
        let card = parser.parse("Pay the card every last fri", now: now)
        XCTAssertEqual(card.repeatRule, RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1))
        XCTAssertEqual(card.day, date(2026, 12, 25))
        XCTAssertEqual(card.title, "Pay the card")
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
        let more = [
            RepeatRule(unit: .day, interval: 3), RepeatRule(unit: .week, weekdays: [2, 5]),
            RepeatRule(unit: .week, interval: 2, weekdays: [3, 5]), RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1),
            RepeatRule(unit: .month, interval: 2, weekdays: [3], weekOfMonth: 2), RepeatRule(unit: .year, interval: 2),
        ]
        for rule in RepeatRule.choices + more {
            let apple = EventKitSource.ekRule(rule)
            XCTAssertNotNil(apple, rule.label)
            XCTAssertEqual(EventKitSource.repeatRule(apple.map { [$0] }), rule, rule.label)
        }
        XCTAssertNil(EventKitSource.ekRule(.custom))
        XCTAssertNil(EventKitSource.repeatRule(nil))
        XCTAssertNil(EventKitSource.repeatRule([]))
    }

    func testApplesOwnPatternsAreReadAndTheRestAreCustom() {
        func rule(_ frequency: EKRecurrenceFrequency, interval: Int = 1, days: [EKRecurrenceDayOfWeek]? = nil,
                  monthDays: [NSNumber]? = nil, positions: [NSNumber]? = nil) -> EKRecurrenceRule {
            EKRecurrenceRule(
                recurrenceWith: frequency, interval: interval, daysOfTheWeek: days, daysOfTheMonth: monthDays,
                monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: positions, end: nil
            )
        }
        XCTAssertEqual(EventKitSource.repeatRule([rule(.daily, interval: 3)]), RepeatRule(unit: .day, interval: 3))
        XCTAssertEqual(
            EventKitSource.repeatRule([rule(.monthly, days: [EKRecurrenceDayOfWeek(.friday, weekNumber: -1)])]),
            RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1)
        )
        // Reminders writes "the last Friday" this way too.
        XCTAssertEqual(
            EventKitSource.repeatRule([rule(.monthly, days: [EKRecurrenceDayOfWeek(.friday)], positions: [-1])]),
            RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1)
        )
        XCTAssertEqual(
            EventKitSource.repeatRule([rule(.weekly, days: [EKRecurrenceDayOfWeek(.monday), EKRecurrenceDayOfWeek(.thursday)])]),
            RepeatRule(unit: .week, weekdays: [2, 5])
        )
        // One day of the week: plain weekly when it is the day the series begins on.
        let onTuesdays = rule(.weekly, days: [EKRecurrenceDayOfWeek(.tuesday)])
        XCTAssertEqual(EventKitSource.repeatRule([onTuesdays]), .weekly)
        XCTAssertEqual(EventKitSource.repeatRule([onTuesdays], start: date(2026, 12, 1, 12)), .weekly)
        XCTAssertEqual(EventKitSource.repeatRule([onTuesdays], start: date(2026, 12, 2, 12)), RepeatRule(unit: .week, weekdays: [3]))
        // What Dayfold can't show stays custom, untouched.
        XCTAssertEqual(EventKitSource.repeatRule([rule(.monthly, monthDays: [1, 15])]), .custom)
        XCTAssertEqual(EventKitSource.repeatRule([rule(.monthly, days: [EKRecurrenceDayOfWeek(.friday, weekNumber: 5)])]), .custom)
        XCTAssertEqual(EventKitSource.repeatRule([rule(.daily), rule(.weekly)]), .custom)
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
