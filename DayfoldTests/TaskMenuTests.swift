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
            try choose(item, for: id, in: store)
            let task = try XCTUnwrap(store.task(id))
            XCTAssertEqual(task.due, atFive.movedToDay(today.addingDays(days)), item)
            XCTAssertTrue(task.hasTime, item)
        }
        try choose("No Date", for: id, in: store)
        XCTAssertNil(store.task(id)?.due)
        XCTAssertEqual(store.task(id)?.hasTime, false)
    }

    private func choose(_ item: String, for id: String, in store: PlannerStore) throws {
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
        let due = try XCTUnwrap(menu.items.first { $0.title == "Due" }?.submenu)
        due.update()
        let index = try XCTUnwrap(due.items.firstIndex { $0.title == item })
        due.performActionForItem(at: index)
    }
}
#endif
