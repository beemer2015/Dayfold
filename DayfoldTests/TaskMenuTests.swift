import SwiftUI
import XCTest
@testable import Dayfold

#if os(macOS)
/// The menu a right-click on a task opens, chosen from as a person would.
@MainActor
final class TaskMenuTests: XCTestCase {
    func testDueInTheRightClickMenuKeepsTheTime() throws {
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let today = Date().startOfDay
        let atFive = try XCTUnwrap(Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: today))
        let id = try XCTUnwrap(store.saveTask(
            PlannerTask(title: "Book train tickets", due: atFive, hasTime: true, folderID: store.defaultFolderID)
        )).id

        for (item, days) in [("Tomorrow", 1), ("Next Week", 7), ("Today", 0)] {
            try choose("Due", item, for: id, in: store)
            let task = try XCTUnwrap(store.task(id))
            XCTAssertEqual(task.due, atFive.movedToDay(today.addingDays(days)), item)
            XCTAssertTrue(task.hasTime, item)
        }
        try choose("Due", "No Date", for: id, in: store)
        XCTAssertNil(store.task(id)?.due)
        XCTAssertEqual(store.task(id)?.hasTime, false)
    }

    func testProjectsInTheRightClickMenu() throws {
        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let id = try XCTUnwrap(store.saveTask(PlannerTask(title: "Order tiles", folderID: store.defaultFolderID))).id
        try withMenu(for: id, in: store) { menu in
            XCTAssertFalse(menu.items.contains { $0.title == "Project" }, "not offered before there is a project")
        }

        let phases = ["Plan", "Order"].map { Project.Phase(name: $0, colorHex: "#0091FF") }
        let kitchen = store.saveProject(Project(name: "Kitchen", folderID: store.defaultFolderID, phases: phases))
        try choose("Project", "Kitchen", "Order", for: id, in: store)
        XCTAssertEqual(store.outline(of: kitchen)[1].tasks.map(\.id), [id])
        try choose("In Progress", for: id, in: store)
        XCTAssertEqual(store.task(id)?.isInProgress, true)
        try choose("Project", "Kitchen", "Plan", for: id, in: store)
        XCTAssertEqual(store.outline(of: kitchen)[0].tasks.map(\.id), [id])
        XCTAssertEqual(store.task(id)?.isInProgress, true)
        try choose("Project", "Remove from Project", for: id, in: store)
        XCTAssertEqual(store.tasks(in: kitchen), [])
        XCTAssertNotNil(store.task(id))
    }

    /// Follows the names through the menu and its submenus, and picks the last.
    private func choose(_ path: String..., for id: String, in store: PlannerStore) throws {
        try withMenu(for: id, in: store) { menu in
            var menu = menu
            for name in path.dropLast() {
                menu = try XCTUnwrap(menu.items.first { $0.title == name }?.submenu, name)
                menu.update()
            }
            let index = try XCTUnwrap(menu.items.firstIndex { $0.title == path.last }, path.joined(separator: " › "))
            menu.performActionForItem(at: index)
        }
    }

    /// Right-clicks the task's row. The menu only works while the row is there.
    private func withMenu(for id: String, in store: PlannerStore, _ body: (NSMenu) throws -> Void) throws {
        let task = try XCTUnwrap(store.task(id))
        let host = NSHostingView(rootView: TaskRow(task: task).environment(store).environment(AppState()).frame(width: 420))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 90)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        defer { window.close() }

        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 210, y: 45), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try XCTUnwrap(host.menu(for: click))
        menu.update()
        try body(menu)
    }
}
#endif
