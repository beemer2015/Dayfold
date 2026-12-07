#if DEBUG
import AppKit
import SwiftUI

/// Development aid for checking screens by eye: `Dayfold --demo --scene calendar-week` opens straight
/// into a named state. Add `--light` or `--dark` to force an appearance.
@MainActor
enum DebugScenes {
    private static var previewWindow: NSWindow?
    /// The app's focus timer, for the scenes that start one.
    static var focus: FocusTimer?

    static func applyIfRequested(store: PlannerStore, app: AppState) async {
        let arguments = CommandLine.arguments
        if arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        guard let index = arguments.firstIndex(of: "--scene"), arguments.indices.contains(index + 1) else { return }
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(for: .milliseconds(600))

        switch arguments[index + 1] {
        case "upcoming-board":
            app.selection = .upcoming
            app.upcomingAsBoard = true
        case "upcoming-list":
            app.selection = .upcoming
            app.upcomingAsBoard = false
        case "calendar-week", "calendar-day", "calendar-3day", "calendar-month":
            app.selection = .calendar
            app.calendarMode = ["calendar-day": .day, "calendar-3day": .threeDay, "calendar-month": .month][arguments[index + 1]] ?? .week
        case "tasks":
            app.selection = .tasks
            app.selectedTaskID = store.tasks.first { !$0.subtasks.isEmpty }?.id
        case "folder":
            app.selection = store.folders.dropFirst().first.map { .folder($0.id) }
        case "notes":
            app.selection = .notes
            app.selectedNoteID = store.notes.first?.id
        case let name where name.hasPrefix("notes-"):
            await RichTextDebug.apply(scene: name, store: store, app: app)
        case "habits":
            app.selection = .habits
        case "review":
            app.selection = .review
        case "plan":
            app.selection = .calendar
            app.calendarMode = .day
            app.showDayPlan = true
        case "plan-applied":
            // Plans tomorrow (there is always room there) and shows the result on the calendar.
            let day = Date().startOfDay.addingDays(1)
            let ids = Set(DayPlanner.candidates(store.tasks, for: day).filter { $0.due != nil }.map(\.id))
            store.apply(store.proposePlan(for: day, taskIDs: ids, from: 9 * 60, to: 18 * 60))
            app.selection = .calendar
            app.calendarMode = .threeDay
        case "focus", "focus-menubar":
            // A session part-way through, on the task open in the inspector.
            app.selection = .tasks
            if let task = store.tasks.first(where: { !$0.subtasks.isEmpty }) {
                app.selectedTaskID = task.id
                focus?.start(task: task, minutes: 25)
            }
            if arguments[index + 1] == "focus-menubar" { showMenuBarPreview(store: store, app: app) }
            // Where this app's menu bar item sits, so the countdown beside the icon can be checked.
            try? await Task.sleep(for: .milliseconds(1200))
            let height = NSScreen.main?.frame.height ?? 0
            for window in NSApp.windows where window.isVisible && window.className.contains("StatusBar") && window.frame.minY >= 0 {
                let f = window.frame
                print("STATUS \(Int(f.minX)) \(Int(height - f.maxY)) \(Int(f.width)) \(Int(f.height))")
            }
            fflush(stdout)
        case "focus-done":
            showMenuBarPreview(store: store, app: app, finishFocus: true)
        case "quick-add":
            app.openQuickAdd()
        case "quick-add-result":
            if let created = store.add(QuickParser().parse("Coffee with Lena fri 9:30 for 1h #work")) {
                app.selection = .calendar
                app.reveal(created, in: store)
            }
        case "toast":
            if let task = store.tasks(on: Date()).first(where: { !$0.isDone }) { store.toggleTask(task.id) }
        case "label":
            app.selection = store.taskTags.first.map { .label($0) }
        case "status":
            // Prints where this app's menu bar item sits, in top-left screen coordinates.
            let height = NSScreen.main?.frame.height ?? 0
            for window in NSApp.windows where window.isVisible && window.className.contains("StatusBar") && window.frame.minY >= 0 {
                let f = window.frame
                print("STATUS \(Int(f.minX)) \(Int(height - f.maxY)) \(Int(f.width)) \(Int(f.height))")
            }
            fflush(stdout)
        case "menubar":
            showMenuBarPreview(store: store, app: app)
        case let name where name.hasPrefix("voice"):
            await VoiceDebug.apply(scene: name, store: store, app: app)
        case "assistant":
            // A canned conversation with one pending and one applied proposal. No model call.
            app.assistant.availabilityOverride = .ready
            app.assistant.refreshAvailability()
            app.assistant.loadDebugConversation(store: store)
            app.showAssistant = true
        case "assistant-empty":
            app.assistant.availabilityOverride = .ready
            app.assistant.refreshAvailability()
            app.showAssistant = true
        case "assistant-off", "assistant-downloading", "assistant-unsupported":
            app.assistant.availabilityOverride = ["assistant-off": .appleIntelligenceOff, "assistant-downloading": .downloading][arguments[index + 1]] ?? .unsupportedDevice
            app.assistant.refreshAvailability()
            app.showAssistant = true
        case "assistant-live":
            // Asks the real model one question and prints what happened. Proposals are printed, never applied.
            app.showAssistant = true
            await AssistantController.runLiveCheck(app.assistant, store: store)
        case "all-done":
            // Ticks off everything for today, to show the filled ring and its celebration.
            for task in store.tasks(on: Date()) + store.overdueTasks where !task.isDone { store.toggleTask(task.id, announce: false) }
            for habit in store.habits where !habit.isDone(on: Date()) { store.toggleHabit(habit.id) }
        case "capture":
            QuickCapturePanel.shared.show()
        case "capture-typed":
            QuickCapturePanel.shared.show(prefill: "Call the bank tomorrow 3pm !high #admin")
        case "import-notes":
            app.selection = .notes
        case "keys":
            // Drives the task list from the keyboard: down three times, tick that task off, down once more.
            app.selection = .today
            try? await Task.sleep(for: .milliseconds(500))
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { break }
            for code in [125, 125, 125, 49, 125] as [UInt16] {
                if let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: code
                ) {
                    NSApp.postEvent(event, atStart: false)
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            print("KEYS order=\(app.taskOrder.count) selected=\(app.selectedTaskID.flatMap { store.task($0)?.title } ?? "none")")
            print("KEYS done=\(store.tasks.filter(\.isDone).map(\.title))")
            fflush(stdout)
        case "motion":
            // Catches the animations part-way: a task being ticked off, then the calendar stepping on a week.
            app.selection = .upcoming
            app.upcomingAsBoard = true
            try? await Task.sleep(for: .milliseconds(2400))
            if let task = store.tasks(on: Date()).first(where: { !$0.isDone }) {
                withAnimation(.snappy(duration: 0.3)) { store.toggleTask(task.id, announce: false) }
            }
        case "motion-calendar":
            app.selection = .calendar
            app.calendarMode = .week
            try? await Task.sleep(for: .milliseconds(2400))
            app.stepCalendar(1)
        case "repeat-editor":
            app.selection = .calendar
            app.editingEvent = store.events.first { $0.isRepeating }
        case "event-editor":
            app.editingEvent = store.events(on: Date()).first { !$0.isAllDay }
        default:
            app.selection = .today
        }
    }

    /// The real panel only opens from the menu bar, so show the same view in a plain window.
    private static func showMenuBarPreview(store: PlannerStore, app: AppState, finishFocus: Bool = false) {
        if finishFocus, let task = store.tasks(on: Date()).first(where: { !$0.isDone }) {
            // A one-second session, so the panel shows what it offers when one ends.
            focus?.start(task: task, minutes: 0)
            focus?.refresh()
        }
        let host = NSHostingView(rootView: MenuBarView().environment(store).environment(app).environment(VoiceDebug.controller).environment(focus))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 344, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Menu bar panel"
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
        window.makeKeyAndOrderFront(nil)
        previewWindow = window
    }
}
#endif
