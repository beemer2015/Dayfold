import XCTest
@testable import Dayfold

final class QuickParserTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Monday 30 November 2026, 10:00.
    private var now: Date { date(2026, 11, 30, 10, 0) }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func parse(_ text: String) -> ParsedEntry {
        QuickParser(calendar: calendar).parse(text, now: now)
    }

    func testEventWithWeekdayTimeDurationAndTag() {
        let entry = parse("Coffee with Lena fri 9:30 for 1h #work")
        XCTAssertEqual(entry.kind, .event)
        XCTAssertEqual(entry.title, "Coffee with Lena")
        XCTAssertEqual(entry.day, date(2026, 12, 4))
        XCTAssertEqual(entry.minutes, 9 * 60 + 30)
        XCTAssertEqual(entry.duration, 60)
        XCTAssertEqual(entry.tags, ["work"])
        XCTAssertEqual(entry.start(calendar: calendar), date(2026, 12, 4, 9, 30))
    }

    func testTaskWithTomorrowAndPriority() {
        let entry = parse("Call the bank tomorrow !high")
        XCTAssertEqual(entry.kind, .task)
        XCTAssertEqual(entry.title, "Call the bank")
        XCTAssertEqual(entry.day, date(2026, 12, 1))
        XCTAssertNil(entry.minutes)
        XCTAssertEqual(entry.priority, .high)
    }

    func testMonthDayAndTimeRange() {
        let entry = parse("Dentist 12 dec 2-3pm")
        XCTAssertEqual(entry.kind, .event)
        XCTAssertEqual(entry.title, "Dentist")
        XCTAssertEqual(entry.day, date(2026, 12, 12))
        XCTAssertEqual(entry.minutes, 14 * 60)
        XCTAssertEqual(entry.duration, 60)
    }

    func testTimeRangeBorrowsMeridiem() {
        XCTAssertEqual(parse("Workshop 9-10:30am").minutes, 9 * 60)
        XCTAssertEqual(parse("Workshop 9-10:30am").duration, 90)
        XCTAssertEqual(parse("Lunch 11-1pm").minutes, 11 * 60)
        XCTAssertEqual(parse("Lunch 11-1pm").duration, 120)
        XCTAssertEqual(parse("Sync 14:00-15:30").duration, 90)
    }

    func testScoreIsNotATimeRange() {
        let entry = parse("Watch the 9-5 replay")
        XCTAssertEqual(entry.title, "Watch the 9-5 replay")
        XCTAssertNil(entry.minutes)
    }

    func testByMakesItATask() {
        let entry = parse("Submit report by fri")
        XCTAssertEqual(entry.kind, .task)
        XCTAssertEqual(entry.title, "Submit report")
        XCTAssertEqual(entry.day, date(2026, 12, 4))
    }

    func testBareHourNeedsAt() {
        let withAt = parse("Lunch at 1")
        XCTAssertEqual(withAt.title, "Lunch")
        XCTAssertEqual(withAt.minutes, 13 * 60)
        XCTAssertEqual(withAt.day, date(2026, 11, 30))

        let plain = parse("Buy 2 apples")
        XCTAssertEqual(plain.kind, .task)
        XCTAssertEqual(plain.title, "Buy 2 apples")
        XCTAssertNil(plain.day)
        XCTAssertNil(plain.minutes)
    }

    func testTimeAlreadyPassedRollsToTomorrow() {
        XCTAssertEqual(parse("Stand-up 9am").day, date(2026, 12, 1))
        XCTAssertEqual(parse("Review 3pm").day, date(2026, 11, 30))
    }

    func testWeekdayTodayAndNextWeek() {
        XCTAssertEqual(parse("Review mon").day, date(2026, 11, 30))
        XCTAssertEqual(parse("Review next mon").day, date(2026, 12, 7))
        XCTAssertEqual(parse("Review next week").day, date(2026, 12, 7))
    }

    func testRelativeAndISODates() {
        XCTAssertEqual(parse("Trip in 3 days").day, date(2026, 12, 3))
        XCTAssertEqual(parse("Check in 2 weeks").day, date(2026, 12, 14))
        let flight = parse("Flight 2026-12-25 06:15")
        XCTAssertEqual(flight.day, date(2026, 12, 25))
        XCTAssertEqual(flight.minutes, 6 * 60 + 15)
        XCTAssertEqual(flight.title, "Flight")
    }

    func testMonthDayRollsIntoNextYear() {
        XCTAssertEqual(parse("Party dec 31st").day, date(2026, 12, 31))
        XCTAssertEqual(parse("Tax return 15 jan").day, date(2027, 1, 15))
    }

    func testTonightAndExplicitKinds() {
        let dinner = parse("Dinner tonight")
        XCTAssertEqual(dinner.kind, .event)
        XCTAssertEqual(dinner.minutes, 19 * 60)

        let gym = parse("task: Gym 6pm")
        XCTAssertEqual(gym.kind, .task)
        XCTAssertEqual(gym.title, "Gym")
        XCTAssertEqual(gym.minutes, 18 * 60)

        let note = parse("note: Gift ideas")
        XCTAssertEqual(note.kind, .note)
        XCTAssertEqual(note.title, "Gift ideas")
    }

    func testDurations() {
        XCTAssertEqual(QuickParser.durationMinutes("1h30m"), 90)
        XCTAssertEqual(QuickParser.durationMinutes("1h30"), 90)
        XCTAssertEqual(QuickParser.durationMinutes("1.5h"), 90)
        XCTAssertEqual(QuickParser.durationMinutes("90m"), 90)
        XCTAssertEqual(QuickParser.durationMinutes("45min"), 45)
        XCTAssertNil(QuickParser.durationMinutes("soon"))
        XCTAssertEqual(parse("Deep work 2pm for 2 hours").duration, 120)
    }

    func testClockTimes() {
        XCTAssertEqual(QuickParser.time("9:30", allowBare: false), 570)
        XCTAssertEqual(QuickParser.time("2:15", allowBare: false), 14 * 60 + 15)
        XCTAssertEqual(QuickParser.time("12am", allowBare: false), 0)
        XCTAssertEqual(QuickParser.time("12pm", allowBare: false), 720)
        XCTAssertEqual(QuickParser.time("17:00", allowBare: false), 1020)
        XCTAssertNil(QuickParser.time("9", allowBare: false))
        XCTAssertNil(QuickParser.time("25:00", allowBare: false))
        XCTAssertNil(QuickParser.time("9:75", allowBare: false))
    }

    func testMultipleTagsAndPriorityMarks() {
        let entry = parse("Plan offsite #work #travel !!")
        XCTAssertEqual(entry.title, "Plan offsite")
        XCTAssertEqual(entry.tags, ["work", "travel"])
        XCTAssertEqual(entry.priority, .medium)
        XCTAssertEqual(entry.kind, .task)
    }
}
