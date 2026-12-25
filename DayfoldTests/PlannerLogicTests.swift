import XCTest
@testable import Dayfold

final class CalendarLayoutTests: XCTestCase {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func span(_ id: String, _ startMinute: Int, _ endMinute: Int) -> CalendarLayout.Span {
        .init(id: id, start: base.addingTimeInterval(Double(startMinute) * 60), end: base.addingTimeInterval(Double(endMinute) * 60))
    }

    func testOverlappingSpansShareTheWidth() {
        let placed = CalendarLayout.place([span("a", 0, 60), span("b", 30, 90), span("c", 120, 180)])
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0) })
        XCTAssertEqual(byID["a"]?.column, 0)
        XCTAssertEqual(byID["b"]?.column, 1)
        XCTAssertEqual(byID["a"]?.columns, 2)
        XCTAssertEqual(byID["b"]?.columns, 2)
        XCTAssertEqual(byID["c"]?.column, 0)
        XCTAssertEqual(byID["c"]?.columns, 1)
    }

    func testFreedColumnIsReused() {
        // b ends before c starts, so c can sit under b while a still runs alongside both.
        let placed = CalendarLayout.place([span("a", 0, 180), span("b", 0, 60), span("c", 60, 120)])
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0) })
        XCTAssertEqual(byID["a"]?.column, 0)
        XCTAssertEqual(byID["b"]?.column, 1)
        XCTAssertEqual(byID["c"]?.column, 1)
        XCTAssertEqual(Set(placed.map(\.columns)), [2])
    }

    func testBackToBackSpansDoNotOverlap() {
        let placed = CalendarLayout.place([span("a", 0, 60), span("b", 60, 120)])
        XCTAssertEqual(placed.map(\.columns), [1, 1])
    }
}

final class MarkdownParserTests: XCTestCase {
    func testBlocks() {
        let source = """
        # Title
        Some **bold** text
        continues here

        - [ ] Open item
        - [x] Done item
        - Bullet
        1. First
        > Quote
        ---
        ```
        code line
        ```
        """
        XCTAssertEqual(MarkdownParser.blocks(source), [
            .heading(level: 1, text: "Title"),
            .paragraph("Some **bold** text continues here"),
            .check(done: false, text: "Open item", line: 4),
            .check(done: true, text: "Done item", line: 5),
            .bullet("Bullet"),
            .numbered(number: 1, text: "First"),
            .quote("Quote"),
            .divider,
            .code("code line"),
        ])
    }

    func testToggleCheck() {
        let source = "- [ ] One\n- [x] Two"
        XCTAssertEqual(MarkdownParser.toggleCheck(in: source, line: 0), "- [x] One\n- [x] Two")
        XCTAssertEqual(MarkdownParser.toggleCheck(in: source, line: 1), "- [ ] One\n- [ ] Two")
        XCTAssertEqual(MarkdownParser.toggleCheck(in: source, line: 9), source)
    }
}

final class TaskLogicTests: XCTestCase {
    func testGroupingByDueDate() {
        let now = Date()
        let today = now.startOfDay
        let tasks = [
            PlannerTask(title: "late", due: today.addingDays(-2), folderID: "f"),
            PlannerTask(title: "now", due: today, folderID: "f"),
            PlannerTask(title: "soon", due: today.addingDays(3), folderID: "f"),
            PlannerTask(title: "far", due: today.addingDays(30), folderID: "f"),
            PlannerTask(title: "someday", folderID: "f"),
            PlannerTask(title: "finished", due: today, isDone: true, completedAt: now, folderID: "f"),
        ]
        let groups = TaskGrouping.groups(tasks, now: now)
        XCTAssertEqual(groups.map(\.kind), [.overdue, .today, .week, .later, .undated, .completed])
        XCTAssertEqual(groups.map { $0.tasks.map(\.title) }, [["late"], ["now"], ["soon"], ["far"], ["someday"], ["finished"]])
    }

    func testATaskKeepsItsTimeOnAnotherDay() {
        let today = Date().startOfDay
        func halfPastFive(_ day: Date) -> Date? { Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: day) }
        var task = PlannerTask(title: "t", due: halfPastFive(today), hasTime: true, folderID: "f", alertBefore: 15)
        for days in [1, 7, 0, -1] {
            let day = today.addingDays(days)
            task.move(to: day)
            XCTAssertEqual(task.due, halfPastFive(day))
            XCTAssertTrue(task.hasTime)
            XCTAssertEqual(task.alertDate, halfPastFive(day)?.addingMinutes(-15))
        }

        // Without a day there is no time either, and a task that has no time isn't given one.
        task.move(to: nil)
        XCTAssertNil(task.due)
        XCTAssertFalse(task.hasTime)
        task.move(to: today.addingDays(1).addingMinutes(600))
        XCTAssertEqual(task.due, today.addingDays(1))
        XCTAssertFalse(task.hasTime)
    }

    func testSubtaskProgress() {
        var task = PlannerTask(title: "t", folderID: "f")
        XCTAssertNil(task.subtaskProgress)
        task.subtasks = [Subtask(title: "a", isDone: true), Subtask(title: "b"), Subtask(title: "c"), Subtask(title: "d")]
        XCTAssertEqual(task.subtaskProgress, 0.25)
    }

    func testHabitStreak() {
        let now = Date()
        func keys(_ offsets: [Int]) -> Set<String> { Set(offsets.map { now.startOfDay.addingDays($0).dayKey }) }
        XCTAssertEqual(Habit(name: "h", completions: keys([0, -1, -2])).streak(asOf: now), 3)
        // Today still open: the streak up to yesterday counts.
        XCTAssertEqual(Habit(name: "h", completions: keys([-1, -2])).streak(asOf: now), 2)
        XCTAssertEqual(Habit(name: "h", completions: keys([-2, -3])).streak(asOf: now), 0)
        XCTAssertEqual(Habit(name: "h").streak(asOf: now), 0)
    }
}

@MainActor
final class PlannerStoreTests: XCTestCase {
    private func makeStore() -> PlannerStore {
        PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
    }

    func testDeletingARepeatingTaskTakesItsTickedOffCopiesWithIt() throws {
        let store = makeStore()
        let inbox = store.defaultFolderID
        func add(_ title: String, repeats: RepeatRule? = nil, done: Bool = false, folder: String? = nil) -> PlannerTask {
            var task = PlannerTask(title: title, folderID: folder ?? inbox)
            task.due = Date().startOfDay
            task.repeatRule = repeats
            task.isDone = done
            return store.saveTask(task)!
        }
        let weekly = add("Call the bank", repeats: .weekly)
        // Ticking it twice leaves two records behind and one live task.
        store.toggleTask(weekly.id)
        let second = try XCTUnwrap(store.tasks.first { $0.title == "Call the bank" && !$0.isDone })
        store.toggleTask(second.id)
        let live = try XCTUnwrap(store.tasks.first { $0.title == "Call the bank" && !$0.isDone })
        XCTAssertEqual(store.tickedCopies(of: live).count, 2)

        // Things that only look alike are not its copies.
        let other = add("Call the bank", done: true, folder: "elsewhere")
        let openOneOff = add("Call the bank")
        let different = add("Call the bank back", done: true)
        XCTAssertEqual(store.tickedCopies(of: live).count, 2)
        XCTAssertTrue(store.tickedCopies(of: openOneOff).isEmpty, "only a repeating task has copies")

        store.deleteTask(live.id)
        XCTAssertEqual(store.toast?.message, "Deleted “Call the bank” and its 2 ticked-off copies")
        XCTAssertEqual(Set(store.tasks.map(\.id)), [other.id, openOneOff.id, different.id])

        store.undoLast()
        XCTAssertEqual(store.tasks.filter { $0.title == "Call the bank" && $0.isDone && $0.folderID == inbox }.count, 2)
        XCTAssertNotNil(store.task(live.id))

        // Deleting something that does not repeat touches nothing else.
        store.deleteTask(openOneOff.id)
        XCTAssertEqual(store.toast?.message, "Deleted “Call the bank”")
        XCTAssertEqual(store.tasks.filter { $0.title == "Call the bank" && $0.isDone }.count, 3)

        // While the task is still around, one of its records can be deleted on its own.
        func records() -> [PlannerTask] { store.tasks.filter { $0.title == "Call the bank" && $0.isDone && $0.folderID == inbox } }
        store.deleteTask(try XCTUnwrap(records().first).id)
        XCTAssertEqual(store.toast?.message, "Deleted “Call the bank”")
        XCTAssertEqual(records().count, 1)
        store.undoLast()
        XCTAssertEqual(records().count, 2)

        // Once the task is gone (deleted on the phone, say) its records are left behind, and deleting
        // any one of them clears them all.
        store.deleteTask(live.id, includingCopies: false)
        XCTAssertEqual(records().count, 2)
        store.deleteTask(try XCTUnwrap(records().first).id)
        XCTAssertEqual(store.toast?.message, "Deleted 2 ticked-off copies of “Call the bank”")
        XCTAssertTrue(records().isEmpty)
        XCTAssertEqual(Set(store.tasks.map(\.id)), [other.id, different.id])
        store.undoLast()
        XCTAssertEqual(records().count, 2)
    }

    func testQuickAddCreatesEvent() throws {
        let store = makeStore()
        let entry = QuickParser().parse("Coffee with Lena tomorrow 9:30 for 45m #work")
        guard case .event(let id)? = store.add(entry) else { return XCTFail("expected an event") }
        let event = try XCTUnwrap(store.event(id))
        XCTAssertEqual(event.title, "Coffee with Lena")
        XCTAssertEqual(event.end.timeIntervalSince(event.start), 45 * 60)
        XCTAssertEqual(store.calendar(event.calendarID)?.name, "Work")
        XCTAssertEqual(store.events(on: Date().addingDays(1)).map(\.id), [id])
    }

    func testQuickAddFilesTaskByTag() throws {
        let store = makeStore()
        guard case .task(let id)? = store.add(QuickParser().parse("Send invoice today !high #work #client")) else {
            return XCTFail("expected a task")
        }
        let task = try XCTUnwrap(store.task(id))
        XCTAssertEqual(store.folder(task.folderID)?.name, "Work")
        XCTAssertEqual(task.tags, ["client"])
        XCTAssertEqual(task.priority, .high)
        XCTAssertEqual(task.due, Date().startOfDay)
        XCTAssertFalse(task.hasTime)
    }

    func testEmptyTitleCreatesNothing() {
        let store = makeStore()
        XCTAssertNil(store.add(QuickParser().parse("tomorrow #work")))
        XCTAssertTrue(store.tasks.isEmpty)
    }

    func testToggleAndOverdue() throws {
        let store = makeStore()
        let saved = try XCTUnwrap(store.saveTask(PlannerTask(title: "Old", due: Date().startOfDay.addingDays(-1), folderID: store.defaultFolderID)))
        XCTAssertEqual(store.overdueTasks.map(\.id), [saved.id])
        store.toggleTask(saved.id)
        XCTAssertTrue(store.overdueTasks.isEmpty)
        XCTAssertNotNil(store.task(saved.id)?.completedAt)
    }

    func testMoveKeepsTimeOfDay() throws {
        let store = makeStore()
        let start = try XCTUnwrap(Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: Date()))
        var draft = store.draftEvent(start: start, minutes: 90)
        draft.title = "Review"
        let event = try XCTUnwrap(store.saveEvent(draft))
        let target = Date().addingDays(3)
        store.move(payload: "event:\(event.id)", to: target)

        let moved = try XCTUnwrap(store.event(event.id))
        XCTAssertTrue(moved.start.isSameDay(as: target))
        XCTAssertEqual(moved.start.minutesIntoDay, 14 * 60 + 30)
        XCTAssertEqual(moved.end.timeIntervalSince(moved.start), 90 * 60)
    }

    func testAllDayEventCoversOnlyItsDay() throws {
        let store = makeStore()
        guard case .event(let id)? = store.add(QuickParser().parse("event: Offsite tomorrow")) else {
            return XCTFail("expected an event")
        }
        XCTAssertEqual(store.event(id)?.isAllDay, true)
        XCTAssertEqual(store.events(on: Date().addingDays(1)).count, 1)
        XCTAssertTrue(store.events(on: Date().addingDays(2)).isEmpty)
        XCTAssertTrue(store.events(on: Date()).isEmpty)
    }

    func testUndoRestoresADeletedTaskAndACompletion() throws {
        let store = makeStore()
        let task = try XCTUnwrap(store.saveTask(PlannerTask(title: "Call Sam", folderID: store.defaultFolderID)))

        store.toggleTask(task.id)
        XCTAssertEqual(store.task(task.id)?.isDone, true)
        XCTAssertEqual(store.toast?.canUndo, true)
        store.undoLast()
        XCTAssertEqual(store.task(task.id)?.isDone, false)
        XCTAssertNil(store.toast)

        store.deleteTask(task.id)
        XCTAssertNil(store.task(task.id))
        store.undoLast()
        XCTAssertEqual(store.task(task.id)?.title, "Call Sam")
    }

    func testHiddenCalendarsDropOutOfTheDay() throws {
        let store = makeStore()
        guard case .event(let id)? = store.add(QuickParser().parse("Review tomorrow 10am #work")) else {
            return XCTFail("expected an event")
        }
        let calendarID = try XCTUnwrap(store.event(id)?.calendarID)
        XCTAssertEqual(store.events(on: Date().addingDays(1)).count, 1)
        store.toggleCalendarVisibility(calendarID)
        XCTAssertTrue(store.events(on: Date().addingDays(1)).isEmpty)
        store.toggleCalendarVisibility(calendarID)
        XCTAssertEqual(store.events(on: Date().addingDays(1)).count, 1)
    }

    func testTaskTagsCountOnlyOpenTasks() {
        let store = makeStore()
        store.add(QuickParser().parse("One today #home #urgent"))
        store.add(QuickParser().parse("Two today #home"))
        guard case .task(let id)? = store.add(QuickParser().parse("Three today #done")) else { return XCTFail("expected a task") }
        store.toggleTask(id)
        XCTAssertEqual(store.taskTags, ["home", "urgent"])
    }

    func testUnreadableFileIsKeptNotOverwritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("planner.json")
        try Data("not json".utf8).write(to: url)

        let store = PlannerStore(fileURL: url)
        XCTAssertNotNil(store.errorMessage)
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("planner-unreadable-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(backups[0]), encoding: .utf8), "not json")
    }

    func testOlderSavedFilesStillLoad() throws {
        // A file written before hidden calendars existed has no such key.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = #"{"mode":"local","local":{"events":[],"tasks":[],"folders":[],"calendars":[]},"notes":[],"habits":[],"taskMeta":{}}"#
        try Data(old.utf8).write(to: url)
        let store = PlannerStore(fileURL: url)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.mode, .local)
        XCTAssertTrue(store.hiddenCalendarIDs.isEmpty)
    }

    func testStateRoundTripsThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let first = PlannerStore(fileURL: url)
        first.useLocal()
        first.add(QuickParser().parse("Water plants today"))
        first.addHabit(name: "Read", symbol: "book", colorHex: "#6E56CF")
        first.addNote(title: "Ideas")
        first.flush()

        let second = PlannerStore(fileURL: url)
        XCTAssertEqual(second.mode, .local)
        XCTAssertEqual(second.tasks.map(\.title), ["Water plants"])
        XCTAssertEqual(second.habits.map(\.name), ["Read"])
        XCTAssertEqual(second.notes.map(\.title), ["Ideas"])
    }
}
