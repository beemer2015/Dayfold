import XCTest
@testable import Dayfold

/// An alert or a Spotlight result opens in front of whatever was left open, except something unsaved.
@MainActor
final class OpeningTests: XCTestCase {
    private var store: PlannerStore!
    private var app: AppState!
    private var taskID = "", noteID = UUID(), event = PlannerEvent(title: "", start: Date(), end: Date(), calendarID: "")

    override func setUp() async throws {
        store = PlannerStore(fileURL: nil, seed: SampleData.make())
        app = AppState()
        taskID = try XCTUnwrap(store.tasks.first { !$0.isDone }).id
        noteID = try XCTUnwrap(store.notes.first).id
        event = try XCTUnwrap(store.events.first)
    }

    private func openFromSpotlight(_ identifier: String) {
        app.openFromOutside { app.open(spotlightIdentifier: identifier, store: store) }
    }

    private var eventIdentifier: String { "event:\(Int(event.start.timeIntervalSince1970)):\(event.id)" }

    func testNoteOpensInFrontOfATasksSheet() {
        app.selectedTaskID = taskID
        openFromSpotlight("note:\(noteID.uuidString)")
        XCTAssertEqual(app.selection, .notes)
        XCTAssertEqual(app.selectedNoteID, noteID)
        XCTAssertNil(app.selectedTaskID)
    }

    func testEverythingOpenIsPutAwayForATask() {
        app.editingEvent = event
        app.showDayPlan = true
        app.showTemplates = true
        app.showSettings = true
        app.showNewFolder = true
        app.openQuickAdd(kind: .task)
        app.showAssistant = true
        openFromSpotlight("task:\(taskID)")
        XCTAssertEqual(app.selectedTaskID, taskID)
        XCTAssertNil(app.editingEvent)
        XCTAssertNil(app.quickAddKind)
        XCTAssertEqual([app.showDayPlan, app.showTemplates, app.showSettings, app.showNewFolder, app.showQuickAdd, app.showAssistant], Array(repeating: false, count: 6))
    }

    func testUnsavedEventStaysInFrontWithTheTaskBehindIt() {
        let draft = store.draftEvent()
        app.editingEvent = draft
        app.isWriting = true
        openFromSpotlight("task:\(taskID)")
        XCTAssertEqual(app.editingEvent, draft)
        XCTAssertEqual(app.selectedTaskID, taskID)
        openFromSpotlight(eventIdentifier)
        XCTAssertEqual(app.editingEvent, draft, "another event mustn't take the place of the unsaved one")
        XCTAssertEqual(app.selection, .calendar)
        XCTAssertEqual(app.calendarDate, event.start)
    }

    func testUnsavedLineInQuickAddStays() {
        app.openQuickAdd()
        app.isWriting = true
        openFromSpotlight(eventIdentifier)
        XCTAssertTrue(app.showQuickAdd)
        XCTAssertNil(app.editingEvent, "the editor would take quick add's place and lose the line")
        XCTAssertEqual(app.calendarDate, event.start)
    }

    func testNoteFoundOrMadeInQuickAddIsNotCoveredByATask() throws {
        app.selectedTaskID = taskID
        app.confirmAdded(.note(noteID), in: store)
        XCTAssertNil(app.selectedTaskID)
        XCTAssertEqual(app.selectedNoteID, noteID)
    }
}
