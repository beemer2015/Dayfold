import XCTest
@testable import Dayfold

/// Projects: what is kept about them, the days and order of their tasks, and moving tasks in and out.
@MainActor
final class ProjectTests: XCTestCase {
    private let plan = Project.Phase(name: "Plan", colorHex: "#0091FF")
    private let order = Project.Phase(name: "Order", colorHex: "#6E56CF")
    private let fit = Project.Phase(name: "Fit", colorHex: "#F76B15")
    private var store: PlannerStore!
    private var kitchen: Project!

    override func setUp() async throws {
        store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        kitchen = store.saveProject(Project(name: "Kitchen", folderID: store.defaultFolderID, phases: [plan, order, fit]))
    }

    /// A day counted from today.
    private func day(_ offset: Int) -> Date { Date().startOfDay.addingDays(offset) }

    private func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day(offset))!
    }

    /// A task on its own, in no project.
    private func add(_ title: String) throws -> PlannerTask {
        try XCTUnwrap(store.saveTask(PlannerTask(title: title, folderID: store.defaultFolderID)))
    }

    /// A task in a phase of the kitchen, taking the given days from today.
    @discardableResult
    private func add(_ title: String, to phase: Project.Phase, _ days: ClosedRange<Int>? = nil, after: PlannerTask? = nil) throws -> PlannerTask {
        var task = PlannerTask(title: title, folderID: store.defaultFolderID)
        task.place = store.newPlace(in: kitchen, phase: phase.id)
        task.place?.after = after?.id
        if let days { task.setWorkDays(day(days.lowerBound)...day(days.upperBound)) }
        return try XCTUnwrap(store.saveTask(task))
    }

    private func latest(_ task: PlannerTask) throws -> PlannerTask { try XCTUnwrap(store.task(task.id)) }

    private func phaseName(_ task: PlannerTask) throws -> String? { store.placement(of: try latest(task))?.phase.name }

    private func temporaryURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-test-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: What is kept

    /// Written by the last version without projects: one of everything it could keep.
    private static let oldFile = """
    {"mode":"local","local":{
      "events":[{"id":"event-1","title":"Choir","start":820500000,"end":820503600,"isAllDay":false,"calendarID":"calendar-1",\
    "location":"Town hall","notes":"","repeatRule":"weekly"}],
      "tasks":[{"id":"task-1","title":"Water the plants","notes":"All of them","due":820500000,"hasTime":true,"isDone":false,"priority":3,\
    "folderID":"folder-1","tags":["home"],"subtasks":[{"id":"00000000-0000-0000-0000-000000000001","title":"Fern","isDone":true}],\
    "repeatRule":"weekly","estimate":30,"alertBefore":15},
        {"id":"task-2","title":"Buy soil","notes":"","hasTime":false,"isDone":true,"completedAt":820500000,"priority":0,\
    "folderID":"folder-1","tags":[],"subtasks":[]}],
      "folders":[{"id":"folder-1","name":"Home","colorHex":"#30A46C"}],
      "calendars":[{"id":"calendar-1","name":"Personal","colorHex":"#0091FF","isWritable":true}]},
     "notes":[{"id":"00000000-0000-0000-0000-000000000002","title":"Ideas","body":"One","icon":"📝","tags":["home"],"isFavorite":true,\
    "createdAt":820500000,"updatedAt":820500000}],
     "habits":[{"id":"00000000-0000-0000-0000-000000000003","name":"Read","symbol":"checkmark.seal","colorHex":"#0E9C8F",\
    "completions":["2026-12-28"]}],
     "taskMeta":{"reminder-1":{"tags":["garden"],"estimate":45,\
    "subtasks":[{"id":"00000000-0000-0000-0000-000000000004","title":"Seeds","isDone":false}]}},
     "hiddenCalendarIDs":["calendar-2"],
     "focusSessions":[{"id":"00000000-0000-0000-0000-000000000005","taskID":"task-1","title":"Water the plants","start":820500000,"minutes":25}],
     "templates":[{"id":"F0FAD073-6BEF-4FFF-A1A7-C2E6654526BC","name":"Plants","items":[{"id":"CA822468-DD7F-4458-9E19-F31C7F685751",\
    "title":"Water the plants","notes":"All of them","priority":3,"estimate":30,"tags":["home"],"steps":["Fern"]}]}]}
    """

    /// A state as text to compare, leaving out the list of projects.
    private func text(_ state: SavedState) throws -> String {
        var state = state
        state.projects = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(state), as: UTF8.self)
    }

    func testAFileFromBeforeProjectsOpensWithEverythingInIt() throws {
        let url = temporaryURL()
        try Data(Self.oldFile.utf8).write(to: url)
        let old = try JSONDecoder().decode(SavedState.self, from: Data(Self.oldFile.utf8))
        XCTAssertNil(old.projects)
        XCTAssertNil(old.taskMeta["reminder-1"]?.place)

        let opened = PlannerStore(fileURL: url)
        XCTAssertNil(opened.errorMessage)
        XCTAssertEqual(opened.projects, [])
        XCTAssertEqual(opened.tasks.map(\.title), ["Water the plants", "Buy soil"])
        XCTAssertTrue(opened.tasks.allSatisfy { $0.place == nil })
        XCTAssertEqual(try text(opened.savedState), try text(old))

        // With a project added, saved and taken out again, everything else is as it was.
        let garden = opened.saveProject(Project(name: "Garden", folderID: "folder-1", phases: [plan]))
        opened.place("task-1", in: garden.id)
        opened.flush()
        let again = PlannerStore(fileURL: url)
        XCTAssertEqual(again.projects, [garden])
        XCTAssertEqual(again.tasks(in: garden).map(\.title), ["Water the plants"])
        XCTAssertNotEqual(try text(again.savedState), try text(old))
        again.deleteProject(garden.id)
        XCTAssertEqual(try text(again.savedState), try text(old))
    }

    func testProjectsAreKeptOnDiskAndInABackup() throws {
        let url = temporaryURL()
        let first = PlannerStore(fileURL: url)
        first.useLocal()
        var draft = Project(name: "Kitchen", folderID: first.defaultFolderID, phases: [plan, order])
        draft.finish = day(17)
        let project = first.saveProject(draft)
        let agreed = try XCTUnwrap(first.saveTask(PlannerTask(title: "Quotes agreed", due: day(1), folderID: first.defaultFolderID)))
        var place = first.newPlace(in: project, phase: plan.id)
        place.isMilestone = true
        first.setPlaces([agreed.id: place])
        var cabinets = PlannerTask(title: "Order cabinets", due: at(4, 17), hasTime: true, folderID: first.defaultFolderID)
        cabinets.place = first.newPlace(in: project, phase: order.id)
        cabinets.place?.start = day(2)
        cabinets.place?.isStarted = true
        cabinets.place?.after = agreed.id
        XCTAssertNotNil(first.saveTask(cabinets))
        first.flush()

        let second = PlannerStore(fileURL: url)
        XCTAssertNil(second.errorMessage)
        XCTAssertEqual(second.projects, [project])
        XCTAssertEqual(second.projects.first?.finish, day(17))
        XCTAssertEqual(second.tasks, first.tasks)
        let saved = try XCTUnwrap(second.task(cabinets.id))
        XCTAssertEqual(saved.workDays, day(2)...day(4))
        XCTAssertTrue(saved.isInProgress)
        XCTAssertEqual(second.predecessor(of: saved)?.title, "Quotes agreed")

        let backup = try Backup.read(try Backup.write(first.savedState, recordings: nil, to: temporaryURL()).folder)
        store.restore(backup)
        XCTAssertEqual(store.projects, [project])
        XCTAssertEqual(store.outline(of: project), first.outline(of: project))
    }

    func testABackupFromBeforeProjectsLeavesThemAlone() throws {
        store.restore(try JSONDecoder().decode(SavedState.self, from: Data(Self.oldFile.utf8)))
        XCTAssertEqual(store.projects, [kitchen])
        XCTAssertEqual(store.tasks.map(\.title), ["Water the plants", "Buy soil"])
    }

    /// With Apple Reminders a task's place is kept beside its reminder, with its tags and steps.
    func testAPlaceIsKeptBesideAReminder() throws {
        let task = try add("Paint", to: fit, 1...3)
        let meta = try XCTUnwrap(TaskMeta(task))
        XCTAssertEqual(meta.place, task.place)
        XCTAssertEqual(try JSONDecoder().decode(TaskMeta.self, from: JSONEncoder().encode(meta)), meta)
        XCTAssertNil(TaskMeta(PlannerTask(title: "On its own", folderID: "f")), "a task without details leaves nothing behind")
    }

    // MARK: Days

    func testTheDaysATaskTakes() {
        var task = PlannerTask(title: "Paint", folderID: "f")
        task.place = ProjectPlace(projectID: kitchen.id, phaseID: fit.id)
        task.place?.start = day(1)
        XCTAssertNil(task.workDays, "without a due date it has no last day")

        task.due = at(3, 17)
        task.hasTime = true
        XCTAssertEqual(task.workDays, day(1)...day(3))
        task.place?.start = day(5)
        XCTAssertEqual(task.workDays, day(3)...day(3), "a start after the last day counts for nothing")
        task.place?.start = day(1)
        task.repeatRule = .weekly
        XCTAssertEqual(task.workDays, day(3)...day(3), "each round of a repeating task is one day")
        task.repeatRule = nil
        task.place?.isMilestone = true
        XCTAssertEqual(task.workDays, day(3)...day(3), "a milestone is one day")
        task.place = nil
        XCTAssertEqual(task.workDays, day(3)...day(3))
    }

    func testWorkNotBegunMovesWithItsDueDateAndWorkInProgressKeepsItsFirstDay() {
        var task = PlannerTask(title: "Paint", due: at(3, 17), hasTime: true, folderID: "f")
        task.place = ProjectPlace(projectID: kitchen.id, phaseID: fit.id)
        task.place?.start = day(1)
        task.move(to: day(10))
        XCTAssertEqual(task.due, at(10, 17), "still at five")
        XCTAssertEqual(task.workDays, day(8)...day(10))

        task.place?.isStarted = true
        task.move(to: day(12))
        XCTAssertEqual(task.workDays, day(8)...day(12))
        task.move(to: day(5))
        XCTAssertEqual(task.workDays, day(5)...day(5))
        task.move(to: day(9))
        XCTAssertEqual(task.workDays, day(8)...day(9), "the day it began is not forgotten on the way")
    }

    /// A date typed by hand passes through years such as 2 and 202 before it says 2027.
    func testADateTypedDigitByDigitLeavesTheLengthAsItWas() throws {
        var task = PlannerTask(title: "Paint", due: at(3, 17), hasTime: true, folderID: "f")
        task.place = ProjectPlace(projectID: kitchen.id, phaseID: fit.id)
        task.place?.start = day(1)
        let due = try XCTUnwrap(task.due)
        var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        for year in [2, 20, 202, parts.year!] {
            parts.year = year
            let typed = try XCTUnwrap(Calendar.current.date(from: parts))
            task.shiftStart(forDueOn: typed)
            task.due = typed
        }
        XCTAssertEqual(task.due, due)
        XCTAssertEqual(task.workDays, day(1)...day(3))
    }

    func testNewDaysKeepTheTimeOfDay() {
        var task = PlannerTask(title: "The fitter comes", due: at(2, 9, 30), hasTime: true, folderID: "f")
        task.place = ProjectPlace(projectID: kitchen.id, phaseID: fit.id)
        task.setWorkDays(day(4)...day(6))
        XCTAssertEqual(task.due, at(6, 9, 30))
        XCTAssertEqual(task.workDays, day(4)...day(6))
        task.setWorkDays(day(6)...day(6))
        XCTAssertEqual(task.due, at(6, 9, 30))
        XCTAssertNil(task.place?.startDay, "a single day needs no first one")
    }

    /// Wherever a task is given another day, one that takes several takes as many as before.
    func testEveryWayToMoveATaskKeepsItsLength() throws {
        let task = try add("Paint", to: fit, 1...3)
        let payload = "task:\(task.id)"
        store.schedule(payload: payload, at: at(6, 14))
        XCTAssertEqual(try latest(task).workDays, day(4)...day(6))
        XCTAssertEqual(try latest(task).due, at(6, 14))
        store.unschedule(payload: payload, on: day(8))
        XCTAssertEqual(try latest(task).workDays, day(6)...day(8))
        store.move(payload: payload, to: day(3))
        XCTAssertEqual(try latest(task).workDays, day(1)...day(3))

        store.setTime(at(5, 10), for: task.id)
        XCTAssertEqual(try latest(task).workDays, day(3)...day(5))
        store.undoLast()
        XCTAssertEqual(try latest(task).workDays, day(1)...day(3))

        let outcome = ProposalBuilder.reschedule(tasks: ["Paint"], to: day(7).dayKey, snapshot: store.assistantSnapshot, now: Date())
        guard case .proposal(let proposal) = outcome else { return XCTFail("expected a proposal, got \(outcome)") }
        XCTAssertEqual(ProposalApplier.apply(proposal, to: store).applied, 1)
        XCTAssertEqual(try latest(task).workDays, day(5)...day(7))
        store.undoLast()
        XCTAssertEqual(try latest(task).workDays, day(1)...day(3))

        store.setWorkDays(day(2)...day(9), of: task.id)
        XCTAssertEqual(try latest(task).workDays, day(2)...day(9))
    }

    func testWithoutADueDateTheStartDayGoesToo() throws {
        var task = try add("Paint", to: fit, 1...3)
        XCTAssertNotNil(task.place?.startDay)
        task.due = nil
        XCTAssertNil(try XCTUnwrap(store.saveTask(task)).place?.startDay)
        XCTAssertNotNil(try latest(task).place, "it stays in the project")
    }

    func testLateAndInProgress() throws {
        var task = try add("Paint", to: fit, -3 ... -1)
        XCTAssertTrue(task.isLate)
        XCTAssertFalse(task.isInProgress)
        task.place?.isStarted = true
        XCTAssertTrue(task.isInProgress)
        task.isDone = true
        XCTAssertFalse(task.isLate)
        XCTAssertFalse(task.isInProgress)
        XCTAssertFalse(try add("Tile", to: fit, -3...0).isLate, "its last day is today")
        XCTAssertFalse(try add("Some day", to: fit).isLate)
    }

    func testDayKeysReadBackAsTheSameDay() {
        for offset in -200..<400 { XCTAssertEqual(Date(dayKey: day(offset).dayKey), day(offset)) }
        for wrong in ["", "2027", "2027-01", "tomorrow"] { XCTAssertNil(Date(dayKey: wrong), wrong) }
    }

    func testDaysAsText() {
        XCTAssertEqual(DayText.days(day(1)...day(1)), DayText.short(day(1)))
        XCTAssertEqual(DayText.days(day(1)...day(3)), "\(DayText.short(day(1))) – \(DayText.short(day(3)))")
    }

    // MARK: Phases and their order

    func testTasksComeInTheOrderOfTheirDaysThenOfBeingAdded() throws {
        try add("No date", to: plan)
        try add("Third", to: plan, 3...4)
        try add("Second", to: plan, 1...5)
        try add("First", to: plan, 1...2)
        try add("Just as the third", to: plan, 3...4)
        try add("No date either", to: plan)
        try add("Elsewhere", to: fit, 0...0)
        let phases = store.outline(of: kitchen)
        XCTAssertEqual(phases.map(\.phase), [plan, order, fit])
        XCTAssertEqual(phases[0].tasks.map(\.title), ["First", "Second", "Third", "Just as the third", "No date", "No date either"])
        XCTAssertEqual(phases[0].days, day(1)...day(5))
        XCTAssertEqual(phases[1].tasks, [])
        XCTAssertNil(phases[1].days)
        XCTAssertEqual(phases[1].share, 0)
        XCTAssertEqual(phases[2].tasks.map(\.title), ["Elsewhere"])
    }

    func testHowMuchOfAPhaseIsDone() throws {
        let first = try add("Measure", to: plan)
        try add("Get quotes", to: plan)
        store.toggleTask(first.id)
        let phase = store.outline(of: kitchen)[0]
        XCTAssertEqual(phase.done, 1)
        XCTAssertEqual(phase.share, 0.5)
    }

    func testATaskWhosePhaseIsGoneShowsInTheFirst() throws {
        var task = try add("Lost", to: plan)
        task.place?.phaseID = UUID()
        store.saveTask(task)
        XCTAssertEqual(store.outline(of: kitchen)[0].tasks.map(\.title), ["Lost"])
        XCTAssertEqual(try phaseName(task), "Plan")
    }

    func testNoTwoTasksCanWaitForEachOther() throws {
        let first = try add("Order", to: order)
        let second = try add("Fit", to: fit, after: first)
        let third = try add("Tile", to: fit, after: second)
        let other = try add("Paint", to: fit)
        let all = store.tasks(in: kitchen)
        func choices(_ task: PlannerTask) -> Set<String> { Set(Project.possiblePredecessors(of: task, among: all).map(\.title)) }
        XCTAssertEqual(choices(first), ["Paint"], "both others wait for it, one of them through the other")
        XCTAssertEqual(choices(second), ["Order", "Paint"])
        XCTAssertEqual(choices(third), ["Order", "Fit", "Paint"])
        XCTAssertEqual(choices(other), ["Order", "Fit", "Tile"])
    }

    // MARK: Making and changing a project

    func testNamesAreTidiedAndAProjectAlwaysHasAPhase() {
        let nameless = Project.Phase(name: "  ", colorHex: "#30A46C")
        let saved = store.saveProject(Project(name: "  Garden \n", folderID: "f", phases: [.init(name: " Dig ", colorHex: "#0091FF"), nameless]))
        XCTAssertEqual(saved.name, "Garden")
        XCTAssertEqual(saved.phases.map(\.name), ["Dig"])
        XCTAssertEqual(store.saveProject(Project(name: "Empty", folderID: "f")).phases.map(\.name), ["Tasks"])

        var changed = kitchen!
        changed.phases[1].name = " "
        XCTAssertEqual(store.saveProject(changed).phases.map(\.name), ["Plan", "Order", "Fit"], "a phase with its name rubbed out keeps the old one")
        XCTAssertEqual(store.projects.map(\.name), ["Kitchen", "Garden", "Empty"])
    }

    func testTheTasksOfARemovedPhaseGoToTheOneBeforeIt() throws {
        let ordered = try add("Order cabinets", to: order, 1...2), fitted = try add("Fit cabinets", to: fit)
        var project = kitchen!
        project.phases = [plan]
        store.saveProject(project)
        XCTAssertEqual(store.outline(of: project).map { Set($0.tasks.map(\.title)) }, [["Order cabinets", "Fit cabinets"]])
        XCTAssertEqual(try latest(ordered).workDays, day(1)...day(2))
        XCTAssertEqual(try latest(fitted).place?.phaseID, plan.id)

        // Without one before it, to the first that is left. The order they are in now makes no difference.
        XCTAssertEqual(Project(name: "", folderID: "", phases: [fit, order]).phase(replacing: plan.id, of: kitchen), fit)
        XCTAssertEqual(Project(name: "", folderID: "", phases: [order, plan]).phase(replacing: fit.id, of: kitchen), order)
    }

    func testPhasesTakeColoursInTurn() {
        var project = Project(name: "", folderID: "")
        for _ in Project.phaseHexes { project.phases.append(.init(name: "", colorHex: project.nextPhaseHex)) }
        XCTAssertEqual(project.phases.map(\.colorHex), Project.phaseHexes)
        XCTAssertTrue(Project.phaseHexes.contains(project.nextPhaseHex), "then they start over")
        project.phases.remove(at: 2)
        XCTAssertEqual(project.nextPhaseHex, Project.phaseHexes[2], "one that is free again comes first")
    }

    func testHowLongIsLeft() {
        var project = Project(name: "", folderID: "")
        XCTAssertNil(project.countdown())
        for (days, text) in [(17, "17 days left"), (1, "1 day left"), (0, "today"), (-1, "1 day over"), (-3, "3 days over")] {
            project.finish = day(days)
            XCTAssertEqual(project.countdown(now: at(0, 23, 50)), text)
        }
    }

    func testPuttingAProjectAwayAndTakingItUpAgain() throws {
        let task = try add("Measure", to: plan)
        let garden = store.saveProject(Project(name: "Garden", folderID: "f", phases: [plan]))
        store.finishProject(kitchen.id)
        XCTAssertEqual(store.openProjects, [garden])
        XCTAssertEqual(store.finishedProjects.map(\.id), [kitchen.id])
        XCTAssertEqual(try latest(task), task, "its tasks stay as they are")
        XCTAssertEqual(store.toast?.message, "“Kitchen” is finished")
        store.undoLast()
        XCTAssertEqual(store.openProjects.map(\.name), ["Kitchen", "Garden"])

        store.finishProject(kitchen.id)
        store.finishProject(garden.id)
        XCTAssertEqual(store.finishedProjects.map(\.name), ["Garden", "Kitchen"], "the latest first")
        store.reopenProject(kitchen.id)
        XCTAssertEqual(store.openProjects, [kitchen])
    }

    func testDeletingAProjectKeepsItsTasks() throws {
        let garden = store.saveProject(Project(name: "Garden", folderID: "f", phases: [plan]))
        let first = try add("Order", to: order, 1...2), second = try add("Fit", to: fit, 3...4, after: first)
        store.deleteProject(kitchen.id)
        XCTAssertEqual(store.projects, [garden])
        XCTAssertEqual(store.tasks.map(\.title), ["Order", "Fit"])
        XCTAssertTrue(store.tasks.allSatisfy { $0.place == nil && $0.due != nil })
        XCTAssertEqual(store.toast?.message, "Deleted “Kitchen” and kept its tasks")

        store.undoLast()
        XCTAssertEqual(store.projects, [kitchen, garden], "back where it was in the list")
        XCTAssertEqual(store.tasks, [first, second])
    }

    // MARK: Putting tasks in and taking them out

    func testTypingATaskIntoAPhase() throws {
        let entry = QuickParser().parse("Order tiles tomorrow !high for 45 min")
        guard case .task(let id) = store.add(entry, folderID: kitchen.folderID, place: store.newPlace(in: kitchen, phase: order.id)) else {
            return XCTFail("expected a task")
        }
        let task = try XCTUnwrap(store.outline(of: kitchen)[1].tasks.first)
        XCTAssertEqual(task.id, id)
        XCTAssertEqual(task.title, "Order tiles")
        XCTAssertEqual(task.due, day(1))
        XCTAssertEqual(task.priority, .high)
        XCTAssertEqual(task.estimate, 45)
        XCTAssertEqual(task.folderID, kitchen.folderID)
    }

    func testATaskWithoutAPhaseChosenGoesToTheOneBeingWorkedOn() throws {
        let first = try add("Measure"), second = try add("Order cabinets"), third = try add("Fit cabinets"), fourth = try add("Paint")
        store.place(first.id, in: kitchen.id)
        XCTAssertEqual(try phaseName(first), "Plan", "nothing is there yet")
        store.toggleTask(first.id)
        store.place(second.id, in: kitchen.id)
        XCTAssertEqual(try phaseName(second), "Order", "all of Plan is done")
        store.toggleTask(second.id)
        store.place(third.id, in: kitchen.id)
        store.toggleTask(third.id)
        XCTAssertEqual(try phaseName(third), "Fit")
        store.place(fourth.id, in: kitchen.id)
        XCTAssertEqual(try phaseName(fourth), "Fit", "with everything done it goes in the last")

        store.place(first.id, in: kitchen.id)
        XCTAssertEqual(try phaseName(first), "Plan", "a task already in the project stays where it is")
    }

    func testMovingATaskToAnotherPhase() throws {
        let task = try add("Paint", to: plan, 1...3)
        let other = try add("Tile", to: order, after: task)
        store.place(task.id, in: kitchen.id, phase: order.id)
        XCTAssertEqual(store.outline(of: kitchen)[1].tasks.map(\.title), ["Paint", "Tile"])
        XCTAssertEqual(try latest(task).workDays, day(1)...day(3))
        XCTAssertEqual(store.predecessor(of: other)?.id, task.id)
        XCTAssertNil(store.toast, "the project is on screen, so there is nothing to say")
    }

    func testMovingATaskToAnotherProject() throws {
        let garden = store.saveProject(Project(name: "Garden", folderID: "f", phases: [plan, fit]))
        let first = try add("Order", to: order, 1...2)
        var second = try add("Fit", to: fit, 3...4, after: first)
        second.place?.isStarted = true
        store.saveTask(second)

        store.place(second.id, in: garden.id, phase: fit.id, announces: true)
        let moved = try latest(second)
        XCTAssertEqual(store.placement(of: moved)?.project, garden)
        XCTAssertNil(moved.place?.after, "what it waited for is in the other project")
        XCTAssertTrue(moved.isInProgress)
        XCTAssertEqual(moved.workDays, day(3)...day(4))
        XCTAssertEqual(moved.folderID, second.folderID, "it stays in its folder")
        XCTAssertEqual(store.toast?.message, "Moved “Fit” to Garden › Fit")
        store.undoLast()
        XCTAssertEqual(try latest(second), second)
    }

    func testTakingATaskOut() throws {
        let first = try add("Order", to: order), second = try add("Fit", to: fit, after: first)
        store.removeFromProject(first.id)
        XCTAssertNil(try latest(first).place)
        XCTAssertNil(store.predecessor(of: second), "nothing waits for a task that is no longer in the project")
        XCTAssertEqual(store.toast?.message, "Took “Order” out of Kitchen")
        store.undoLast()
        XCTAssertEqual(try latest(first), first)
        XCTAssertEqual(store.predecessor(of: second)?.id, first.id)
    }

    func testDeletingATaskAndUndoingPutsItBackInItsPhase() throws {
        let first = try add("Order", to: order, 1...2), second = try add("Fit", to: fit, after: first)
        store.deleteTask(first.id)
        XCTAssertNil(store.predecessor(of: second))
        store.undoLast()
        XCTAssertEqual(try latest(first), first)
        XCTAssertEqual(store.predecessor(of: second)?.id, first.id)
    }

    func testARepeatingTaskComesRoundInItsPhase() throws {
        var task = try add("Water the plants", to: plan, -2...0)
        task.repeatRule = .weekly
        task.place?.isStarted = true
        store.saveTask(task)
        XCTAssertNil(try latest(task).place?.startDay, "each round is a single day")

        store.toggleTask(task.id)
        let next = try XCTUnwrap(store.outline(of: kitchen)[0].tasks.first)
        XCTAssertEqual(store.tasks(in: kitchen).count, 1, "the record of this round leaves the project")
        XCTAssertNotEqual(next.id, task.id)
        XCTAssertEqual(next.due, day(7))
        XCTAssertFalse(next.isDone || next.isInProgress)
        XCTAssertEqual(try latest(task).isDone, true)

        store.undoLast()
        XCTAssertEqual(store.tasks(in: kitchen).map(\.id), [task.id])
        XCTAssertTrue(try latest(task).isInProgress)
    }

    // MARK: Roadmap

    func testARoadmapShowsAllOfTheProjectAndToday() {
        let scale = RoadmapScale(days: day(-4)...day(17), finish: day(17), today: at(0, 15), room: 600)
        XCTAssertEqual(scale.first, day(-5))
        XCTAssertEqual(scale.count, 24)
        XCTAssertEqual(scale.dayWidth, 25)
        XCTAssertEqual(scale.width, 600)
        XCTAssertEqual(scale.x(day(0)), 125)
        XCTAssertEqual(scale.width(day(0)...day(2)), 75)

        // The day to finish by and today are in sight even when all the work lies elsewhere.
        let early = RoadmapScale(days: day(-9)...day(-7), finish: day(20), today: Date(), room: 100)
        XCTAssertEqual(early.date(0), day(-10))
        XCTAssertGreaterThan(early.date(early.count - 1), day(20))
        let ahead = RoadmapScale(days: day(30)...day(40), finish: nil, today: Date(), room: 100)
        XCTAssertEqual(ahead.first, day(-1))
        XCTAssertGreaterThan(ahead.date(ahead.count - 1), day(40))
    }

    func testARoadmapFillsThePageAndNeverGetsTooNarrow() {
        let empty = RoadmapScale(days: nil, finish: nil, today: Date(), room: 600)
        XCTAssertEqual(empty.dayWidth, 34)
        XCTAssertGreaterThanOrEqual(empty.width, 600)
        XCTAssertLessThan(empty.width, 600 + 34)
        let long = RoadmapScale(days: day(0)...day(400), finish: nil, today: Date(), room: 600)
        XCTAssertEqual(long.dayWidth, 22)
        // Days are equally wide throughout, also where the clocks change.
        for index in 0..<long.count { XCTAssertEqual(long.x(long.date(index)), CGFloat(index) * 22) }
    }

    func testDraggingABar() {
        let scale = RoadmapScale(days: nil, finish: nil, today: Date(), room: 340)
        XCTAssertEqual([0, 16, 18, 68, -16, -18, -40].map { scale.days($0) }, [0, 0, 1, 2, 0, -1, -1], "to the nearest day")

        let days = day(2)...day(5)
        XCTAssertEqual(BarPart.whole.dragged(days, by: 3), day(5)...day(8))
        XCTAssertEqual(BarPart.whole.dragged(days, by: -4), day(-2)...day(1))
        XCTAssertEqual(BarPart.first.dragged(days, by: 2), day(4)...day(5))
        XCTAssertEqual(BarPart.first.dragged(days, by: 9), day(5)...day(5), "an end can meet the other but not pass it")
        XCTAssertEqual(BarPart.last.dragged(days, by: -9), day(2)...day(2))
        XCTAssertEqual(BarPart.last.dragged(days, by: 1), day(2)...day(6))
    }

    // MARK: Which app has them

    func testTheSampleHasAProjectOnTheMacOnly() throws {
        let sample = SampleData.make()
        #if os(macOS)
        let project = try XCTUnwrap(sample.projects?.first)
        let phases = project.outline(of: sample.local.tasks)
        XCTAssertEqual(phases.map(\.tasks.count), [4, 3, 4])
        XCTAssertEqual(phases.map(\.done), [2, 0, 0])
        XCTAssertEqual(phases.flatMap(\.tasks).filter(\.isInProgress).count, 1)
        XCTAssertEqual(project.countdown(), "17 days left")
        #else
        XCTAssertEqual(sample.projects, [])
        XCTAssertTrue(sample.local.tasks.allSatisfy { $0.place == nil })
        #endif
    }

    #if os(macOS)
    func testANewProjectStartsWithThreePhasesAndTheFolderOnScreen() throws {
        let app = AppState()
        let home = try XCTUnwrap(store.addFolder(name: "Home", colorHex: "#30A46C"))
        app.selection = .folder(home.id)
        app.newProject(in: store)
        let draft = try XCTUnwrap(app.projectDraft)
        XCTAssertNil(draft.original)
        XCTAssertEqual(draft.project.folderID, home.id)
        XCTAssertEqual(draft.project.phases.map(\.name), ["Plan", "Do", "Finish"])
        XCTAssertEqual(Set(draft.project.phases.map(\.colorHex)).count, 3)

        app.selection = .today
        app.newProject(in: store)
        XCTAssertEqual(app.projectDraft?.project.folderID, store.defaultFolderID)
        XCTAssertEqual(store.projects, [kitchen], "nothing is kept before the sheet is saved")
    }

    func testDeletingTheProjectOnScreenShowsItsFolder() {
        let app = AppState()
        app.selection = .project(kitchen.id)
        app.delete(kitchen, from: store)
        XCTAssertEqual(app.selection, .folder(kitchen.folderID))
        XCTAssertEqual(store.projects, [])

        app.selection = .today
        app.delete(store.saveProject(kitchen), from: store)
        XCTAssertEqual(app.selection, .today, "any other page stays")
    }

    func testATaskFoundInTheProjectOnScreenOpensThere() throws {
        let app = AppState()
        let inside = try add("Paint", to: fit), outside = try add("Buy milk")
        app.selection = .project(kitchen.id)
        app.reveal(.task(inside.id), in: store)
        XCTAssertEqual(app.selection, .project(kitchen.id))
        XCTAssertEqual(app.selectedTaskID, inside.id)
        app.reveal(.task(outside.id), in: store)
        XCTAssertEqual(app.selection, .tasks)
        XCTAssertEqual(app.selectedTaskID, outside.id)
    }
    #endif
}
