import FoundationModels
import XCTest
@testable import Dayfold

/// Fixed calendar and clock shared by the pure-logic tests: Tuesday 1 December 2026, 10:00, London.
private enum Fixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 2
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static let now = date(2026, 12, 1, 10, 0)

    static func snapshot() -> PlannerSnapshot {
        let work = PlannerCalendar(id: "cal-work", name: "Work", colorHex: "#0091FF")
        let hidden = PlannerCalendar(id: "cal-hidden", name: "Hidden", colorHex: "#8D8D8D")
        let inbox = Folder(id: "f-inbox", name: "Inbox", colorHex: "#8D8D8D")
        let home = Folder(id: "f-home", name: "Home", colorHex: "#30A46C")
        return PlannerSnapshot(
            events: [
                PlannerEvent(id: "e1", title: "Stand-up", start: date(2026, 12, 1, 9, 30), end: date(2026, 12, 1, 9, 45), calendarID: work.id),
                PlannerEvent(id: "e2", title: "Design review", start: date(2026, 12, 1, 11), end: date(2026, 12, 1, 12), calendarID: work.id, location: "Room 4B"),
                PlannerEvent(id: "e3", title: "Secret", start: date(2026, 12, 1, 13), end: date(2026, 12, 1, 14), calendarID: hidden.id),
                PlannerEvent(id: "e4", title: "Mum's birthday", start: date(2026, 12, 3), end: date(2026, 12, 3).addingTimeInterval(86_399), isAllDay: true, calendarID: work.id),
            ],
            tasks: [
                PlannerTask(id: "t1", title: "Renew car insurance", due: date(2026, 11, 30), priority: .high, folderID: home.id),
                PlannerTask(id: "t2", title: "Reply to landlord", due: date(2026, 12, 1), folderID: home.id),
                PlannerTask(id: "t3", title: "Book train tickets", due: date(2026, 12, 1, 17), hasTime: true, priority: .medium, folderID: inbox.id),
                PlannerTask(id: "t4", title: "Water the plants", due: date(2026, 12, 1), isDone: true, folderID: home.id),
                PlannerTask(id: "t5", title: "Prepare sprint planning slides", due: date(2026, 12, 2), folderID: inbox.id),
                PlannerTask(id: "t6", title: "Renew passport", due: date(2026, 12, 22), folderID: inbox.id),
                PlannerTask(id: "t7", title: "Read a book", folderID: inbox.id),
            ],
            folders: [inbox, home],
            calendars: [work, hidden],
            notes: [
                Note(title: "Kitchen refresh", body: "# Kitchen refresh\n\nBudget is **£2,400**, aiming to finish before the holidays.\n- [ ] Get two quotes", tags: ["home"], updatedAt: date(2026, 12, 1, 9)),
                Note(title: "Reading list", body: "- Four Thousand Weeks", updatedAt: date(2026, 11, 27)),
            ],
            habits: [],
            hiddenCalendarIDs: [hidden.id],
            defaultFolderID: inbox.id,
            defaultCalendarID: work.id
        )
    }
}

final class AssistantDatesTests: XCTestCase {
    private let calendar = Fixture.calendar
    private let now = Fixture.now

    func testISODays() {
        XCTAssertEqual(AssistantDates.day("2026-12-04", now: now, calendar: calendar), Fixture.date(2026, 12, 4))
        XCTAssertEqual(AssistantDates.day(" 2026-12-04T13:00 ", now: now, calendar: calendar), Fixture.date(2026, 12, 4))
        XCTAssertNil(AssistantDates.day("2026-02-31", now: now, calendar: calendar), "impossible dates must not roll forward")
        XCTAssertNil(AssistantDates.day("2026-13-01", now: now, calendar: calendar))
    }

    func testSpokenDays() {
        XCTAssertEqual(AssistantDates.day("today", now: now, calendar: calendar), Fixture.date(2026, 12, 1))
        XCTAssertEqual(AssistantDates.day("Tomorrow", now: now, calendar: calendar), Fixture.date(2026, 12, 2))
        XCTAssertEqual(AssistantDates.day("yesterday", now: now, calendar: calendar), Fixture.date(2026, 11, 30))
        XCTAssertEqual(AssistantDates.day("Thursday", now: now, calendar: calendar), Fixture.date(2026, 12, 3))
        XCTAssertEqual(AssistantDates.day("friday", now: now, calendar: calendar), Fixture.date(2026, 12, 4))
        XCTAssertEqual(AssistantDates.day("Sat", now: now, calendar: calendar), Fixture.date(2026, 12, 5))
        XCTAssertEqual(AssistantDates.day("next monday", now: now, calendar: calendar), Fixture.date(2026, 12, 7))
        XCTAssertNil(AssistantDates.day("soon", now: now, calendar: calendar))
        XCTAssertNil(AssistantDates.day("  ", now: now, calendar: calendar))
    }

    func testClockTimes() {
        XCTAssertEqual(AssistantDates.minutes("13:00"), 13 * 60)
        XCTAssertEqual(AssistantDates.minutes("9:30"), 9 * 60 + 30)
        XCTAssertEqual(AssistantDates.minutes("1pm"), 13 * 60)
        XCTAssertEqual(AssistantDates.minutes("1:30 PM"), 13 * 60 + 30)
        XCTAssertEqual(AssistantDates.minutes("12am"), 0)
        XCTAssertEqual(AssistantDates.minutes("noon"), 12 * 60)
        XCTAssertEqual(AssistantDates.minutes("13"), 13 * 60)
        XCTAssertEqual(AssistantDates.minutes("2026-12-04T13:15"), 13 * 60 + 15)
        XCTAssertNil(AssistantDates.minutes("25:00"))
        XCTAssertNil(AssistantDates.minutes("10:75"))
        XCTAssertNil(AssistantDates.minutes("lunchtime"))
        XCTAssertNil(AssistantDates.minutes(""))
    }

    func testLabels() {
        XCTAssertEqual(AssistantDates.iso(Fixture.date(2026, 12, 4, 23, 30), calendar: calendar), "2026-12-04")
        XCTAssertEqual(AssistantDates.label(Fixture.date(2026, 12, 4), calendar: calendar), "Fri 2026-12-04")
        XCTAssertEqual(AssistantDates.clock(Fixture.date(2026, 12, 4, 9, 5), calendar: calendar), "09:05")
        XCTAssertTrue(AssistantDates.isISODay("2026-12-04"))
        XCTAssertFalse(AssistantDates.isISODay("friday"))
    }
}

final class TaskMatcherTests: XCTestCase {
    private let tasks = Fixture.snapshot().tasks

    func testFindsByExactTitleSubstringAndWords() {
        XCTAssertEqual(TaskMatcher.find("reply to LANDLORD", in: tasks), .one(tasks[1]))
        XCTAssertEqual(TaskMatcher.find("landlord", in: tasks), .one(tasks[1]))
        XCTAssertEqual(TaskMatcher.find("“Book train tickets”", in: tasks), .one(tasks[2]))
        XCTAssertEqual(TaskMatcher.find("the sprint slides task", in: tasks), .one(tasks[4]))
    }

    func testAmbiguousAndMissing() {
        XCTAssertEqual(TaskMatcher.find("renew", in: tasks), .ambiguous([tasks[0], tasks[5]]))
        XCTAssertEqual(TaskMatcher.find("dry cleaning", in: tasks), TaskMatcher.Match.none)
        XCTAssertEqual(TaskMatcher.find("", in: tasks), TaskMatcher.Match.none)
    }

    func testIgnoresCompletedTasks() {
        XCTAssertEqual(TaskMatcher.find("Water the plants", in: tasks), TaskMatcher.Match.none)
    }
}

final class AssistantSummariesTests: XCTestCase {
    private let calendar = Fixture.calendar
    private let now = Fixture.now

    func testAgendaForToday() {
        let text = AssistantSummaries.agenda(from: now, days: 1, snapshot: Fixture.snapshot(), now: now, calendar: calendar)
        XCTAssertEqual(text, """
        Tue 2026-12-01 (today)
        Events:
        - 09:30-09:45 Stand-up
        - 11:00-12:00 Design review (Room 4B)
        Tasks due:
        - Reply to landlord
        - Book train tickets, 17:00 (medium priority)
        Overdue tasks:
        - Renew car insurance (due Mon 2026-11-30, high priority, Home)
        """)
    }

    func testAgendaLeavesOutHiddenCalendarsAndDoneTasks() {
        let text = AssistantSummaries.agenda(from: now, days: 1, snapshot: Fixture.snapshot(), now: now, calendar: calendar)
        XCTAssertFalse(text.contains("Secret"))
        XCTAssertFalse(text.contains("Water the plants"))
    }

    func testAgendaAcrossDaysListsOverdueOnlyUnderToday() {
        let text = AssistantSummaries.agenda(from: now, days: 3, snapshot: Fixture.snapshot(), now: now, calendar: calendar)
        XCTAssertEqual(text.components(separatedBy: "Renew car insurance").count - 1, 1)
        XCTAssertTrue(text.contains("Wed 2026-12-02 (tomorrow)\nTasks due:\n- Prepare sprint planning slides"))
        XCTAssertTrue(text.contains("Thu 2026-12-03\nEvents:\n- all day Mum's birthday"))
    }

    func testAgendaEmptyDayAndDayCountLimits() {
        let empty = AssistantSummaries.agenda(from: Fixture.date(2026, 12, 9), days: 1, snapshot: Fixture.snapshot(), now: now, calendar: calendar)
        XCTAssertEqual(empty, "Wed 2026-12-09\nNothing scheduled.")
        let zero = AssistantSummaries.agenda(from: Fixture.date(2026, 12, 9), days: 0, snapshot: PlannerSnapshot(), now: now, calendar: calendar)
        XCTAssertEqual(zero.components(separatedBy: "\n\n").count, 1)
        let many = AssistantSummaries.agenda(from: Fixture.date(2026, 12, 9), days: 99, snapshot: PlannerSnapshot(), now: now, calendar: calendar)
        XCTAssertEqual(many.components(separatedBy: "\n\n").count, 14)
    }

    func testBusyDayIsCappedAndLongOutputIsClipped() {
        var snapshot = PlannerSnapshot()
        snapshot.events = (0..<15).map { index in
            PlannerEvent(title: "Meeting \(index)", start: Fixture.date(2026, 12, 1, 8, index), end: Fixture.date(2026, 12, 1, 9, index), calendarID: "c")
        }
        let text = AssistantSummaries.agenda(from: now, days: 1, snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertTrue(text.contains("- … and 3 more"))
        XCTAssertFalse(text.contains("Meeting 12"))

        let long = String(repeating: "x", count: 5_000)
        let clipped = AssistantSummaries.clip(long)
        XCTAssertLessThan(clipped.count, AssistantSummaries.maxCharacters + 60)
        XCTAssertTrue(clipped.hasSuffix("ask for a narrower range)"))
        XCTAssertEqual(AssistantSummaries.clip("short"), "short")
    }

    func testTaskFilters() {
        let snapshot = Fixture.snapshot()
        func titles(_ filter: AssistantSummaries.TaskFilter) -> [String] {
            AssistantSummaries.selectTasks(filter, in: snapshot.tasks, now: now, calendar: calendar).map(\.title)
        }
        XCTAssertEqual(titles(.overdue), ["Renew car insurance"])
        XCTAssertEqual(titles(.today), ["Reply to landlord", "Book train tickets"])
        XCTAssertEqual(titles(.upcoming), ["Prepare sprint planning slides"])
        XCTAssertEqual(titles(.undated), ["Read a book"])
        XCTAssertEqual(titles(.all).count, 6)

        XCTAssertEqual(
            AssistantSummaries.tasks(.overdue, snapshot: snapshot, now: now, calendar: calendar),
            "1 overdue task:\n- Renew car insurance (due Mon 2026-11-30, high priority, Home)"
        )
        XCTAssertEqual(AssistantSummaries.tasks(.overdue, snapshot: PlannerSnapshot(), now: now, calendar: calendar), "No overdue tasks.")
        XCTAssertEqual(AssistantSummaries.tasks(.all, snapshot: PlannerSnapshot(), now: now, calendar: calendar), "No open tasks.")
    }

    func testLongTaskListsAreCapped() {
        var snapshot = PlannerSnapshot()
        snapshot.tasks = (0..<30).map { PlannerTask(title: "Task \($0)", folderID: "f") }
        let text = AssistantSummaries.tasks(.all, snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertTrue(text.hasPrefix("30 open tasks:"))
        XCTAssertTrue(text.hasSuffix("- … and 10 more"))
    }

    func testHabits() {
        let today = Date()
        var snapshot = PlannerSnapshot()
        XCTAssertEqual(AssistantSummaries.habits(snapshot: snapshot, now: today), "No habits are being tracked.")
        snapshot.habits = [
            Habit(name: "Read", completions: [today.startOfDay.addingDays(-1).dayKey, today.startOfDay.addingDays(-2).dayKey]),
            Habit(name: "Stretch", completions: [today.dayKey]),
        ]
        XCTAssertEqual(
            AssistantSummaries.habits(snapshot: snapshot, now: today),
            "Habits:\n- Read: not done today, streak 2 days\n- Stretch: done today, streak 1 day"
        )
    }

    func testNoteSearch() {
        let snapshot = Fixture.snapshot()
        let hit = AssistantSummaries.notes(matching: "budget", snapshot: snapshot, calendar: calendar)
        XCTAssertTrue(hit.hasPrefix("- “Kitchen refresh” (updated 2026-12-01): "))
        XCTAssertTrue(hit.contains("£2,400"))
        // A phrase that appears nowhere falls back to its words.
        XCTAssertTrue(AssistantSummaries.notes(matching: "kitchen plans", snapshot: snapshot, calendar: calendar).contains("Kitchen refresh"))
        XCTAssertTrue(AssistantSummaries.notes(matching: "HOME", snapshot: snapshot, calendar: calendar).contains("Kitchen refresh"), "tags are searched")
        XCTAssertTrue(AssistantSummaries.notes(matching: "zebra", snapshot: snapshot, calendar: calendar).hasPrefix("No notes mention “zebra”."))
        XCTAssertEqual(AssistantSummaries.notes(matching: " ", snapshot: snapshot, calendar: calendar), "Most recent notes: “Kitchen refresh”, “Reading list”")
        XCTAssertEqual(AssistantSummaries.notes(matching: "x", snapshot: PlannerSnapshot(), calendar: calendar), "There are no notes.")
    }

    func testSampleNotesAreFoundWithoutFormattingMarks() {
        // The sample "Kitchen refresh" note is a rich note; its excerpt should read as plain text.
        var snapshot = PlannerSnapshot()
        snapshot.notes = SampleData.make().notes
        let text = AssistantSummaries.notes(matching: "budget", snapshot: snapshot, calendar: calendar)
        XCTAssertTrue(text.contains("Kitchen refresh"))
        XCTAssertTrue(text.contains("£2,400"))
        XCTAssertFalse(text.contains("<mark>"))
    }

    func testExcerptCentresOnTheMatch() {
        let body = String(repeating: "a ", count: 200) + "needle" + String(repeating: " b", count: 200)
        let excerpt = AssistantSummaries.excerpt(of: body, around: "needle", radius: 20)
        XCTAssertTrue(excerpt.hasPrefix("…") && excerpt.hasSuffix("…"))
        XCTAssertTrue(excerpt.contains("needle"))
        XCTAssertLessThan(excerpt.count, 60)
        XCTAssertEqual(AssistantSummaries.excerpt(of: "", around: "x"), "(empty)")
    }
}

final class ProposalBuilderTests: XCTestCase {
    private let calendar = Fixture.calendar
    private let now = Fixture.now
    private let snapshot = Fixture.snapshot()

    private func changes(_ outcome: ProposalBuilder.Outcome, file: StaticString = #filePath, line: UInt = #line) -> [ProposedChange] {
        guard case .proposal(let proposal) = outcome else {
            XCTFail("expected a proposal, got \(outcome)", file: file, line: line)
            return []
        }
        return proposal.changes
    }

    private func problem(_ outcome: ProposalBuilder.Outcome) -> String? {
        if case .problem(let text) = outcome { return text }
        return nil
    }

    func testCreateTask() {
        let plain = ProposalBuilder.createTask(title: " buy milk ", dueDate: nil, dueTime: nil, priority: nil, folder: nil, snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(plain), [.createTask(title: "Buy milk", due: nil, hasTime: false, priority: .none, folderID: "f-inbox")])

        let full = ProposalBuilder.createTask(title: "Call the bank", dueDate: "tomorrow", dueTime: "15:00", priority: "HIGH", folder: "home", snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(full), [.createTask(title: "Call the bank", due: Fixture.date(2026, 12, 2, 15), hasTime: true, priority: .high, folderID: "f-home")])

        // Models write "none" or "null" for fields they mean to leave out.
        let blanks = ProposalBuilder.createTask(title: "Tidy desk", dueDate: "none", dueTime: "null", priority: "none", folder: "", snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(blanks), [.createTask(title: "Tidy desk", due: nil, hasTime: false, priority: .none, folderID: "f-inbox")])
    }

    func testCreateTaskProblems() {
        XCTAssertNotNil(problem(ProposalBuilder.createTask(title: "  ", dueDate: nil, dueTime: nil, priority: nil, folder: nil, snapshot: snapshot, now: now, calendar: calendar)))
        XCTAssertNotNil(problem(ProposalBuilder.createTask(title: "X", dueDate: "someday", dueTime: nil, priority: nil, folder: nil, snapshot: snapshot, now: now, calendar: calendar)))
        // A wrong year is the classic small-model slip.
        let stale = problem(ProposalBuilder.createTask(title: "X", dueDate: "2023-12-04", dueTime: nil, priority: nil, folder: nil, snapshot: snapshot, now: now, calendar: calendar))
        XCTAssertEqual(stale?.contains("Today is 2026-12-01"), true)
    }

    func testCreateEvent() {
        let timed = ProposalBuilder.createEvent(title: "lunch with Maya", date: "friday", startTime: "13:00", durationMinutes: nil, location: nil, snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(timed), [.createEvent(
            title: "Lunch with Maya", start: Fixture.date(2026, 12, 4, 13), end: Fixture.date(2026, 12, 4, 14), isAllDay: false, calendarID: "cal-work", location: ""
        )])

        let short = ProposalBuilder.createEvent(title: "Dentist", date: "2026-12-07", startTime: "10:00", durationMinutes: 30, location: "Harbour Dental", snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(short), [.createEvent(
            title: "Dentist", start: Fixture.date(2026, 12, 7, 10), end: Fixture.date(2026, 12, 7, 10, 30), isAllDay: false, calendarID: "cal-work", location: "Harbour Dental"
        )])

        let allDay = ProposalBuilder.createEvent(title: "Offsite", date: "tomorrow", startTime: nil, durationMinutes: nil, location: nil, snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(allDay), [.createEvent(
            title: "Offsite", start: Fixture.date(2026, 12, 2), end: Fixture.date(2026, 12, 2).addingTimeInterval(86_399), isAllDay: true, calendarID: "cal-work", location: ""
        )])

        XCTAssertNotNil(problem(ProposalBuilder.createEvent(title: "X", date: "friday", startTime: "teatime", durationMinutes: nil, location: nil, snapshot: snapshot, now: now, calendar: calendar)))
        XCTAssertNotNil(problem(ProposalBuilder.createEvent(title: "X", date: "whenever", startTime: nil, durationMinutes: nil, location: nil, snapshot: snapshot, now: now, calendar: calendar)))
    }

    func testUsersOwnWordsCorrectAnHourSentAsMorning() {
        // "at 1" for lunch came back from the model as 01:00.
        let fixed = ProposalBuilder.createEvent(
            title: "Lunch with Maya", date: "2026-12-04", startTime: "01:00", durationMinutes: nil, location: nil,
            userText: "Add lunch with Maya on Friday at 1", snapshot: snapshot, now: now, calendar: calendar
        )
        guard case .createEvent(_, let start, _, _, _, _)? = changes(fixed).first else { return XCTFail("expected an event") }
        XCTAssertEqual(start, Fixture.date(2026, 12, 4, 13))

        let explicit = ProposalBuilder.createEvent(
            title: "Flight", date: "2026-12-04", startTime: "01:00", durationMinutes: nil, location: nil,
            userText: "Add my flight on Friday at 1am", snapshot: snapshot, now: now, calendar: calendar
        )
        guard case .createEvent(_, let early, _, _, _, _)? = changes(explicit).first else { return XCTFail("expected an event") }
        XCTAssertEqual(early, Fixture.date(2026, 12, 4, 1))
    }

    func testUsersOwnWordsCorrectAWrongWeekdayDate() {
        // "by Thursday" came back from the model as Friday's date.
        let fixed = ProposalBuilder.createTask(
            title: "Renew passport photo", dueDate: "2026-12-04", dueTime: nil, priority: "high", folder: nil,
            userText: "Add a high priority task to renew my passport photo by Thursday", snapshot: snapshot, now: now, calendar: calendar
        )
        XCTAssertEqual(changes(fixed), [.createTask(title: "Renew passport photo", due: Fixture.date(2026, 12, 3), hasTime: false, priority: .high, folderID: "f-inbox")])

        // Two days named: the user's words are ambiguous, so the model's date stands.
        XCTAssertNil(ProposalBuilder.spokenDay(in: "Move Thursday's prep to Friday", now: now, calendar: calendar))
        XCTAssertNil(ProposalBuilder.spokenDay(in: "Add a task to buy milk", now: now, calendar: calendar))
        XCTAssertNil(ProposalBuilder.spokenDay(in: nil, now: now, calendar: calendar))
        XCTAssertEqual(ProposalBuilder.spokenDay(in: "lunch tomorrow at 1", now: now, calendar: calendar), Fixture.date(2026, 12, 2))
    }

    func testRescheduleOverdueByKeyword() {
        let outcome = ProposalBuilder.reschedule(tasks: ["overdue"], to: "tomorrow", snapshot: snapshot, now: now, calendar: calendar)
        guard case .proposal(let proposal) = outcome else { return XCTFail("expected a proposal") }
        XCTAssertEqual(proposal.title, "Move task to tomorrow")
        XCTAssertEqual(proposal.changes, [.rescheduleTask(id: "t1", title: "Renew car insurance", from: Fixture.date(2026, 11, 30), to: Fixture.date(2026, 12, 2), hasTime: false)])
        XCTAssertEqual(proposal.status, .pending)
    }

    func testRescheduleByTitlesKeepsTimeOfDay() {
        let outcome = ProposalBuilder.reschedule(tasks: ["train tickets", "sprint slides"], to: "friday", snapshot: snapshot, now: now, calendar: calendar)
        guard case .proposal(let proposal) = outcome else { return XCTFail("expected a proposal") }
        XCTAssertEqual(proposal.title, "Move 2 tasks to Friday")
        XCTAssertEqual(proposal.changes, [
            .rescheduleTask(id: "t3", title: "Book train tickets", from: Fixture.date(2026, 12, 1, 17), to: Fixture.date(2026, 12, 4, 17), hasTime: true),
            .rescheduleTask(id: "t5", title: "Prepare sprint planning slides", from: Fixture.date(2026, 12, 2), to: Fixture.date(2026, 12, 4), hasTime: false),
        ])
    }

    func testRescheduleProblems() {
        let unknown = problem(ProposalBuilder.reschedule(tasks: ["dry cleaning"], to: "friday", snapshot: snapshot, now: now, calendar: calendar))
        XCTAssertEqual(unknown, "No open task matches “dry cleaning”. Call listTasks to see the exact titles, then try again.")
        let vague = problem(ProposalBuilder.reschedule(tasks: ["renew"], to: "friday", snapshot: snapshot, now: now, calendar: calendar))
        XCTAssertEqual(vague?.contains("matches several tasks"), true)
        XCTAssertNotNil(problem(ProposalBuilder.reschedule(tasks: ["landlord"], to: "blursday", snapshot: snapshot, now: now, calendar: calendar)))
        XCTAssertNotNil(problem(ProposalBuilder.reschedule(tasks: [], to: "friday", snapshot: snapshot, now: now, calendar: calendar)))
        XCTAssertNotNil(problem(ProposalBuilder.reschedule(tasks: ["overdue"], to: "friday", snapshot: PlannerSnapshot(), now: now, calendar: calendar)))
    }

    func testComplete() {
        let outcome = ProposalBuilder.complete(tasks: ["landlord", "Reply to landlord"], snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(changes(outcome), [.completeTask(id: "t2", title: "Reply to landlord")], "the same task named twice is proposed once")
        XCTAssertNotNil(problem(ProposalBuilder.complete(tasks: ["Water the plants"], snapshot: snapshot, now: now, calendar: calendar)))
    }

    func testWhatTheModelIsTold() {
        let proposed = ProposalBuilder.modelReply(ProposalBuilder.reschedule(tasks: ["overdue"], to: "tomorrow", snapshot: snapshot, now: now, calendar: calendar), calendar: calendar)
        XCTAssertTrue(proposed.hasPrefix("PROPOSED, awaiting the user's confirmation; nothing is saved yet."))
        XCTAssertTrue(proposed.contains("“Renew car insurance”"))
        let event = ProposalBuilder.modelReply(ProposalBuilder.createEvent(title: "Lunch", date: "friday", startTime: "13:00", durationMinutes: nil, location: nil, snapshot: snapshot, now: now, calendar: calendar), calendar: calendar)
        XCTAssertTrue(event.contains("“Lunch” Fri 2026-12-04 13:00-14:00"))
        XCTAssertTrue(ProposalBuilder.modelReply(.problem("Bad date.")).hasPrefix("NOT PROPOSED. Bad date."))
    }

    func testPriorityIsKeptOnlyWhenTheUserAskedForOne() {
        // "Add a task to water the plants" came back from the model with medium priority.
        let invented = ProposalBuilder.createTask(
            title: "Water the plants", dueDate: "today", dueTime: nil, priority: "medium", folder: nil,
            userText: "Add a task to water the plants", snapshot: snapshot, now: now, calendar: calendar
        )
        XCTAssertEqual(changes(invented), [.createTask(title: "Water the plants", due: Fixture.date(2026, 12, 1), hasTime: false, priority: .none, folderID: "f-inbox")])
        XCTAssertEqual(ProposalBuilder.statedPriority("high", userText: "Add an urgent task to call the bank"), .high)
        XCTAssertEqual(ProposalBuilder.statedPriority("high", userText: "Add a high priority task"), .high)
        XCTAssertEqual(ProposalBuilder.statedPriority("high", userText: nil), .high)
        XCTAssertEqual(ProposalBuilder.statedPriority(nil, userText: "this is urgent"), Priority.none)
    }

    func testPriorityWords() {
        XCTAssertEqual(ProposalBuilder.priority("urgent"), .high)
        XCTAssertEqual(ProposalBuilder.priority("Medium"), .medium)
        XCTAssertEqual(ProposalBuilder.priority("low"), .low)
        XCTAssertEqual(ProposalBuilder.priority("whatever"), Priority.none)
        XCTAssertEqual(ProposalBuilder.priority(nil), Priority.none)
    }
}

final class AssistantPromptTests: XCTestCase {
    func testInstructionsSpellOutTheDates() {
        let text = AssistantPrompt.instructions(now: Fixture.now, calendar: Fixture.calendar)
        XCTAssertTrue(text.contains("Today is Tuesday 2026-12-01, time 10:00."))
        XCTAssertTrue(text.contains("Wed 2026-12-02 (tomorrow), Thu 2026-12-03, Fri 2026-12-04"))
        XCTAssertTrue(text.contains("Tue 2026-12-08"))
        XCTAssertFalse(text.contains("Earlier in this conversation"))
        XCTAssertLessThan(text.count, 1_500, "instructions are paid for on every turn; keep them short")
    }

    func testRecapKeepsOnlyTheLatestExchangesAndClipsThem() {
        let long = String(repeating: "word ", count: 100)
        let recap = AssistantPrompt.recap(of: [
            (isUser: true, text: "first"), (isUser: false, text: "one"),
            (isUser: true, text: "second\nline"), (isUser: false, text: long),
            (isUser: true, text: "third"), (isUser: false, text: "three"),
        ])
        XCTAssertEqual(recap?.components(separatedBy: "\n").count, 4)
        XCTAssertEqual(recap?.contains("first"), false)
        XCTAssertEqual(recap?.hasPrefix("User: second line\nYou: word word"), true)
        XCTAssertEqual(recap?.hasSuffix("User: third\nYou: three"), true)
        XCTAssertNil(AssistantPrompt.recap(of: []))
        XCTAssertTrue(AssistantPrompt.instructions(now: Fixture.now, calendar: Fixture.calendar, recap: recap).contains("Earlier in this conversation:\nUser: second line"))
    }

    func testSessionBudget() {
        XCTAssertFalse(AssistantBudget.shouldStartFresh(turns: 0, transcriptTokens: nil, contextSize: 4_096))
        XCTAssertFalse(AssistantBudget.shouldStartFresh(turns: 3, transcriptTokens: 1_800, contextSize: 4_096))
        XCTAssertTrue(AssistantBudget.shouldStartFresh(turns: 3, transcriptTokens: 2_048, contextSize: 4_096))
        XCTAssertFalse(AssistantBudget.shouldStartFresh(turns: 3, transcriptTokens: 2_048, contextSize: 8_192))
        XCTAssertTrue(AssistantBudget.shouldStartFresh(turns: 6, transcriptTokens: nil, contextSize: 8_192))
    }
}

@MainActor
final class ProposalApplierTests: XCTestCase {
    private func makeStore() -> PlannerStore {
        PlannerStore(fileURL: nil, seed: SampleData.make())
    }

    private func proposal(_ outcome: ProposalBuilder.Outcome, file: StaticString = #filePath, line: UInt = #line) throws -> AssistantProposal {
        guard case .proposal(let proposal) = outcome else {
            XCTFail("expected a proposal, got \(outcome)", file: file, line: line)
            throw CancellationError()
        }
        return proposal
    }

    func testProposingChangesNothing() throws {
        let store = makeStore()
        let tasksBefore = store.tasks, eventsBefore = store.events
        let now = Date()
        _ = try proposal(ProposalBuilder.reschedule(tasks: ["overdue"], to: "tomorrow", snapshot: store.assistantSnapshot, now: now))
        _ = try proposal(ProposalBuilder.complete(tasks: ["landlord"], snapshot: store.assistantSnapshot, now: now))
        _ = try proposal(ProposalBuilder.createTask(title: "Buy milk", dueDate: nil, dueTime: nil, priority: nil, folder: nil, snapshot: store.assistantSnapshot, now: now))
        _ = try proposal(ProposalBuilder.createEvent(title: "Lunch", date: "tomorrow", startTime: "13:00", durationMinutes: nil, location: nil, snapshot: store.assistantSnapshot, now: now))
        XCTAssertEqual(store.tasks, tasksBefore)
        XCTAssertEqual(store.events, eventsBefore)
        XCTAssertNil(store.toast)
    }

    func testApplyingANewTaskAndUndoingIt() throws {
        let store = makeStore()
        let count = store.tasks.count
        let new = try proposal(ProposalBuilder.createTask(title: "Call the bank", dueDate: "tomorrow", dueTime: "15:00", priority: "high", folder: "Errands", snapshot: store.assistantSnapshot, now: Date()))
        let result = ProposalApplier.apply(new, to: store)
        XCTAssertEqual(result.applied, 1)
        let task = try XCTUnwrap(store.tasks.first { $0.title == "Call the bank" })
        XCTAssertEqual(task.priority, .high)
        XCTAssertTrue(task.hasTime)
        XCTAssertEqual(task.due?.minutesIntoDay, 15 * 60)
        XCTAssertTrue(task.due?.isSameDay(as: Date().addingDays(1)) ?? false)
        XCTAssertEqual(store.folder(task.folderID)?.name, "Errands")
        XCTAssertEqual(store.toast?.message, "Added “Call the bank”")
        XCTAssertEqual(store.toast?.canUndo, true)

        store.undoLast()
        XCTAssertEqual(store.tasks.count, count)
        XCTAssertNil(store.tasks.first { $0.title == "Call the bank" })
    }

    func testApplyingANewEventAndUndoingIt() throws {
        let store = makeStore()
        let count = store.events.count
        let new = try proposal(ProposalBuilder.createEvent(title: "Lunch with Sam", date: "tomorrow", startTime: "13:00", durationMinutes: 45, location: nil, snapshot: store.assistantSnapshot, now: Date()))
        XCTAssertEqual(ProposalApplier.apply(new, to: store).applied, 1)
        let event = try XCTUnwrap(store.events.first { $0.title == "Lunch with Sam" })
        XCTAssertEqual(event.end.timeIntervalSince(event.start), 45 * 60)
        XCTAssertEqual(store.calendar(event.calendarID)?.isWritable, true)
        XCTAssertEqual(store.events(on: Date().addingDays(1)).filter { $0.id == event.id }.count, 1)
        store.undoLast()
        XCTAssertEqual(store.events.count, count)
    }

    func testMovingOverdueTasksAndUndoing() throws {
        let store = makeStore()
        let overdue = store.overdueTasks
        XCTAssertFalse(overdue.isEmpty)
        let move = try proposal(ProposalBuilder.reschedule(tasks: ["overdue"], to: "tomorrow", snapshot: store.assistantSnapshot, now: Date()))
        let result = ProposalApplier.apply(move, to: store)
        XCTAssertEqual(result.applied, overdue.count)
        XCTAssertTrue(store.overdueTasks.isEmpty)
        XCTAssertTrue(store.task(overdue[0].id)?.due?.isSameDay(as: Date().addingDays(1)) ?? false)
        XCTAssertEqual(store.toast?.canUndo, true)
        store.undoLast()
        XCTAssertEqual(store.overdueTasks.map(\.id), overdue.map(\.id))
        XCTAssertEqual(store.task(overdue[0].id)?.due, overdue[0].due)
    }

    func testMovingSeveralTasksPostsOneToast() throws {
        let store = makeStore()
        let move = try proposal(ProposalBuilder.reschedule(tasks: ["dry cleaning", "sprint planning slides"], to: "2099-01-05", snapshot: store.assistantSnapshot, now: Date()))
        XCTAssertEqual(ProposalApplier.apply(move, to: store).applied, 2)
        XCTAssertEqual(store.toast?.message, "Moved 2 tasks")
        let before = SampleData.make().local.tasks.first { $0.title == "Pick up dry cleaning" }?.due
        store.undoLast()
        XCTAssertEqual(store.tasks.first { $0.title == "Pick up dry cleaning" }?.due, before)
    }

    func testCompletingAndUndoing() throws {
        let store = makeStore()
        let done = try proposal(ProposalBuilder.complete(tasks: ["landlord"], snapshot: store.assistantSnapshot, now: Date()))
        XCTAssertEqual(ProposalApplier.apply(done, to: store).applied, 1)
        let task = try XCTUnwrap(store.tasks.first { $0.title == "Reply to landlord" })
        XCTAssertTrue(task.isDone)
        XCTAssertEqual(store.toast?.message, "Completed “Reply to landlord”")
        store.undoLast()
        XCTAssertEqual(store.task(task.id)?.isDone, false)
    }

    func testCompletingARepeatingTaskAndUndoing() throws {
        let store = makeStore()
        var weekly = PlannerTask(title: "Water the ferns", folderID: store.defaultFolderID)
        weekly.due = Date().startOfDay
        weekly.repeatRule = .weekly
        weekly = try XCTUnwrap(store.saveTask(weekly))
        let before = store.tasks

        let done = try proposal(ProposalBuilder.complete(tasks: ["water the ferns"], snapshot: store.assistantSnapshot, now: Date()))
        XCTAssertEqual(ProposalApplier.apply(done, to: store).applied, 1)
        XCTAssertEqual(store.tasks.filter { $0.title == "Water the ferns" }.map(\.isDone).sorted { $0 && !$1 }, [true, false])
        // Undo leaves the one task, not the finished one opened again beside the next.
        store.undoLast()
        XCTAssertEqual(store.tasks, before)
    }

    func testAStaleProposalChangesNothing() throws {
        let store = makeStore()
        let done = try proposal(ProposalBuilder.complete(tasks: ["landlord"], snapshot: store.assistantSnapshot, now: Date()))
        let id = try XCTUnwrap(store.tasks.first { $0.title == "Reply to landlord" }?.id)
        store.deleteTask(id)
        store.dismissToast(try XCTUnwrap(store.toast?.id))
        let result = ProposalApplier.apply(done, to: store)
        XCTAssertEqual(result.applied, 0)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertFalse(result.message.isEmpty)
        XCTAssertNil(store.toast)
    }
}

/// The parts that touch FoundationModels types but never call the model.
@MainActor
final class AssistantStateTests: XCTestCase {
    func testAvailabilityStates() {
        XCTAssertEqual(AssistantAvailability(.available), .ready)
        XCTAssertEqual(AssistantAvailability(.unavailable(.appleIntelligenceNotEnabled)), .appleIntelligenceOff)
        XCTAssertEqual(AssistantAvailability(.unavailable(.modelNotReady)), .downloading)
        XCTAssertEqual(AssistantAvailability(.unavailable(.deviceNotEligible)), .unsupportedDevice)
    }

    func testFailuresFromBothErrorFamilies() {
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "test")
        XCTAssertEqual(AssistantFailure(LanguageModelSession.GenerationError.exceededContextWindowSize(context)), .contextFull)
        XCTAssertEqual(AssistantFailure(LanguageModelSession.GenerationError.guardrailViolation(context)), .blocked)
        XCTAssertEqual(AssistantFailure(LanguageModelSession.GenerationError.rateLimited(context)), .busy)
        XCTAssertEqual(AssistantFailure(LanguageModelSession.GenerationError.assetsUnavailable(context)), .modelUnavailable)
        if #available(macOS 27.0, iOS 27.0, *) {
            XCTAssertEqual(AssistantFailure(LanguageModelError.contextSizeExceeded(.init(contextSize: 8_192, tokenCount: 9_000, debugDescription: "test"))), .contextFull)
            XCTAssertEqual(AssistantFailure(LanguageModelError.guardrailViolation(.init(debugDescription: "test"))), .blocked)
            XCTAssertEqual(AssistantFailure(LanguageModelSession.Error.concurrentRequests), .busy)
        }
        XCTAssertEqual(AssistantFailure(CocoaError(.fileNoSuchFile)), .other)
        XCTAssertFalse(AssistantFailure.other.message.isEmpty)
    }

    func testProposalCardsApplyAndDismiss() throws {
        let store = PlannerStore(fileURL: nil, seed: SampleData.make())
        let assistant = AssistantController()
        assistant.availabilityOverride = .ready
        assistant.refreshAvailability()
        assistant.loadDebugConversation(store: store)
        XCTAssertEqual(assistant.messages.count, 6)
        XCTAssertEqual(assistant.pendingProposalCount, 1)
        let overdue = store.overdueTasks.count
        XCTAssertGreaterThan(overdue, 0)

        let pending = try XCTUnwrap(assistant.messages.flatMap(\.proposals).first { $0.status == .pending })
        assistant.apply(pending.id, store: store)
        XCTAssertEqual(assistant.messages.flatMap(\.proposals).first { $0.id == pending.id }?.status, .applied)
        XCTAssertTrue(store.overdueTasks.isEmpty)
        XCTAssertEqual(assistant.pendingProposalCount, 0)

        // Applying twice does nothing more.
        let toast = store.toast?.id
        assistant.apply(pending.id, store: store)
        XCTAssertEqual(store.toast?.id, toast)

        assistant.clear()
        XCTAssertTrue(assistant.messages.isEmpty)
    }

    func testDismissLeavesTheStoreAlone() throws {
        let store = PlannerStore(fileURL: nil, seed: SampleData.make())
        let assistant = AssistantController()
        assistant.loadDebugConversation(store: store)
        let before = store.tasks
        let pending = try XCTUnwrap(assistant.messages.flatMap(\.proposals).first { $0.status == .pending })
        assistant.dismiss(pending.id)
        XCTAssertEqual(assistant.messages.flatMap(\.proposals).first { $0.id == pending.id }?.status, .dismissed)
        XCTAssertEqual(store.tasks, before)
        // A dismissed card cannot be applied afterwards.
        assistant.apply(pending.id, store: store)
        XCTAssertEqual(store.tasks, before)
    }

    func testNothingIsSentWhileTheModelIsUnavailable() {
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let assistant = AssistantController()
        assistant.availabilityOverride = .appleIntelligenceOff
        assistant.send("What's on today?", store: store)
        XCTAssertTrue(assistant.messages.isEmpty)
        XCTAssertFalse(assistant.isResponding)
        XCTAssertEqual(assistant.availability, .appleIntelligenceOff)
    }
}
