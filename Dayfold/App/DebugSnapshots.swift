#if DEBUG
import AppKit
import CoreSpotlight
import SwiftUI

extension Notification.Name {
    /// Asks the menu bar panel to open or close its month, exactly as its own button does.
    static let debugToggleMenuBarMonth = Notification.Name("DayfoldDebugToggleMenuBarMonth")
}

/// Development aid for checking screens by eye: `Dayfold --demo --scene calendar-week` opens straight
/// into a named state. Add `--light` or `--dark` to force an appearance.
@MainActor
enum DebugScenes {
    private static var previewWindow: NSWindow?
    /// The app's focus timer, for the scenes that start one.
    static var focus: FocusTimer?
    /// Where the calendar's blocks sit in the window, by event or task.
    static var frames: [String: CGRect] = [:]
    /// A line to start the add fields with, and the picks made on it, for the scenes that show them.
    static var entryText: String?
    static var entryChoices = EntryChoices()
    static var showsEntryWhen = false
    /// Set by `--scene notes-markdown-format`: the Markdown note is formatted through the bar's own code.
    static var formatsMarkdown = false

    /// Bolds a word, highlights another and turns two lines into a checklist, then prints the result.
    static func runMarkdownFormatting(
        isMarkdown: Bool, perform: @escaping (NoteFormatAction) -> Void,
        select: @escaping (Range<Int>) -> Void, body: @escaping () -> String
    ) {
        guard formatsMarkdown, isMarkdown else { return }
        formatsMarkdown = false
        Task { @MainActor in
            func range(of word: String) -> Range<Int>? {
                let text = body()
                guard let found = text.range(of: word) else { return nil }
                let start = text.distance(from: text.startIndex, to: found.lowerBound)
                return start..<(start + word.count)
            }
            try? await Task.sleep(for: .milliseconds(400))
            if let word = range(of: "onboarding") { select(word); perform(.mark(.bold)) }
            try? await Task.sleep(for: .milliseconds(300))
            if let word = range(of: "January") { select(word); perform(.mark(.highlight)) }
            try? await Task.sleep(for: .milliseconds(300))
            if let line = range(of: "Keep the old settings") { select(line); perform(.kind(.todo)) }
            try? await Task.sleep(for: .milliseconds(300))
            if let word = range(of: "usability") { select(word); perform(.mark(.italic)) }
            try? await Task.sleep(for: .milliseconds(300))
            NSLog("MDFORMAT %@", body().split(separator: "\n").prefix(8).joined(separator: " ⏎ "))
            NSLog("FORMATMENU target %@", NoteFormatTarget.shared.debugState)
            if let format = NSApp.mainMenu?.item(withTitle: "Format")?.submenu {
                // Refresh the menu the way opening it does, then list it.
                format.delegate?.menuNeedsUpdate?(format)
                format.update()
                let items = format.items.filter { !$0.isSeparatorItem }.map { item in
                    let shortcut = item.keyEquivalent.isEmpty ? "" : " " + (item.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "") + "⌘" + item.keyEquivalent.uppercased()
                    return "\(item.title)\(shortcut)\(item.isEnabled ? "" : " (off)")\(item.state == .on ? " ✓" : "")"
                }
                NSLog("FORMATMENU %@", items.joined(separator: " | "))
                // ⌘B as typed: the key goes to the window first, then to the menu bar.
                if let word = range(of: "prototype") { select(word) }
                try? await Task.sleep(for: .milliseconds(300))
                if let window = NSApp.keyWindow,
                   let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11) {
                    let handled = window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true
                    NSLog("FORMATMENU cmd-B handled %@", "\(handled)")
                }
                try? await Task.sleep(for: .milliseconds(300))
                NSLog("FORMATMENU after cmd-B: %@", body().split(separator: "\n").filter { $0.contains("prototype") }.joined())
                // Bold again from the menu item itself, which should take it off.
                format.delegate?.menuNeedsUpdate?(format)
                format.update()
                if let word = range(of: "prototype") { select(word) }
                try? await Task.sleep(for: .milliseconds(300))
                if let bold = format.items.firstIndex(where: { $0.title == "Bold" }) {
                    NSLog("FORMATMENU Bold enabled %@, ticked %@", "\(format.items[bold].isEnabled)", "\(format.items[bold].state == .on)")
                    format.performActionForItem(at: bold)
                }
                try? await Task.sleep(for: .milliseconds(300))
                NSLog("FORMATMENU after menu Bold: %@", body().split(separator: "\n").filter { $0.contains("prototype") }.joined())
            } else {
                NSLog("FORMATMENU missing")
            }
        }
    }

    /// Set by `--scene task-notes-format`: the open task's notes are formatted through the bar's code,
    /// ⌘B and the Format menu, then left so the formatted view can be captured.
    static var formatsTaskNotes = false

    static func runTaskNotesFormatting(
        perform: @escaping (NoteFormatAction) -> Void, select: @escaping (Range<Int>) -> Void,
        text: @escaping () -> String, isEditing: @escaping () -> Bool
    ) {
        guard formatsTaskNotes else { return }
        formatsTaskNotes = false
        Task { @MainActor in
            func range(of words: String) -> Range<Int>? {
                let all = text()
                guard let found = all.range(of: words) else { return nil }
                let start = all.distance(from: all.startIndex, to: found.lowerBound)
                return start..<(start + words.count)
            }
            @MainActor func menu() -> NSMenu? {
                guard let format = NSApp.mainMenu?.item(withTitle: "Format")?.submenu else { return nil }
                format.delegate?.menuNeedsUpdate?(format)
                format.update()
                return format
            }
            @MainActor func menuLine() -> String {
                (menu()?.items ?? []).filter { ["Bold", "Checklist"].contains($0.title) }
                    .map { "\($0.title)\($0.isEnabled ? "" : " (off)")\($0.state == .on ? " ✓" : "")" }.joined(separator: " | ")
            }
            try? await Task.sleep(for: .milliseconds(800))
            NSLog("TASKNOTES before: editing %@, %@", "\(isEditing())", text().replacingOccurrences(of: "\n", with: " ⏎ "))
            if let words = range(of: "Call before 5") { select(words); perform(.mark(.bold)) }
            try? await Task.sleep(for: .milliseconds(300))
            if let start = range(of: "Passport photos"), let end = range(of: "Receipt") {
                select(start.lowerBound..<end.upperBound); perform(.kind(.todo))
            }
            try? await Task.sleep(for: .milliseconds(300))
            if let words = range(of: "two copies") { select(words); perform(.mark(.italic)) }
            try? await Task.sleep(for: .milliseconds(300))
            NSLog("TASKNOTES bar: editing %@, %@", "\(isEditing())", text().replacingOccurrences(of: "\n", with: " ⏎ "))
            NSLog("TASKNOTES menu while typing: %@ — %@, responder %@", menuLine(), NoteFormatTarget.shared.debugState,
                  NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")
            if let words = range(of: "forms") { select(words) }
            try? await Task.sleep(for: .milliseconds(300))
            if let window = NSApp.keyWindow,
               let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11) {
                let handled = window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true
                NSLog("TASKNOTES cmd-B handled %@", "\(handled)")
            }
            try? await Task.sleep(for: .milliseconds(300))
            NSLog("TASKNOTES after cmd-B: %@", text().replacingOccurrences(of: "\n", with: " ⏎ "))
            if let words = range(of: "**forms**") { select(words) }
            try? await Task.sleep(for: .milliseconds(300))
            if let format = menu(), let bold = format.items.firstIndex(where: { $0.title == "Bold" }) {
                format.performActionForItem(at: bold)
            }
            try? await Task.sleep(for: .milliseconds(300))
            NSLog("TASKNOTES after menu Bold: %@", text().replacingOccurrences(of: "\n", with: " ⏎ "))
            // Click away: the notes go back to showing formatted and the menu greys out.
            if CommandLine.arguments.contains("--stay") { return }
            NSApp.keyWindow?.makeFirstResponder(nil)
            try? await Task.sleep(for: .milliseconds(700))
            NSLog("TASKNOTES after leaving: editing %@, menu %@", "\(isEditing())", menuLine())
        }
    }

    /// Presses the pointer on a point of the planner window, moves it and lets go, by hand. Points count
    /// from the top left, as in `frames`.
    static func drag(from start: CGPoint, by distance: CGSize) async {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              let height = window.contentView?.bounds.height else { return }
        func post(_ kind: NSEvent.EventType, _ share: CGFloat) {
            let point = CGPoint(x: start.x + distance.width * share, y: height - start.y - distance.height * share)
            if let event = NSEvent.mouseEvent(
                with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) { NSApp.postEvent(event, atStart: false) }
        }
        post(.leftMouseDown, 0)
        for step in 1...8 {
            try? await Task.sleep(for: .milliseconds(30))
            post(.leftMouseDragged, CGFloat(step) / 8)
        }
        try? await Task.sleep(for: .milliseconds(100))
        post(.leftMouseUp, 1)
        try? await Task.sleep(for: .milliseconds(500))
    }

    static func applyIfRequested(store: PlannerStore, app: AppState) async {
        let arguments = CommandLine.arguments
        if arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        guard let index = arguments.firstIndex(of: "--scene"), arguments.indices.contains(index + 1) else { return }
        // With --quiet the test copy stays in the background.
        if !arguments.contains("--quiet") { NSApp.activate(ignoringOtherApps: true) }
        try? await Task.sleep(for: .milliseconds(600))

        switch arguments[index + 1] {
        case "project-list", "project-board", "project-roadmap":
            guard let project = store.projects.first else { break }
            app.projectLayout = ["project-list": .list, "project-roadmap": .roadmap][arguments[index + 1]] ?? .board
            app.selection = .project(project.id)
            if arguments.contains("--open-task") {
                app.selectedTaskID = store.tasks.first { $0.title == "Order cabinets and worktop" }?.id
            }
        case "project-new":
            // With --filled the sheet shows what the sample project would have been made with.
            app.newProject(in: store)
            if arguments.contains("--filled"), var filled = store.projects.first {
                filled.id = UUID()
                app.projectDraft = AppState.ProjectDraft(project: filled)
                store.updateProjects { $0 = [] }
            }
        case "project-edit":
            if let project = store.projects.first { app.edit(project) }
        case "project-empty":
            // The page of a project that was just made.
            var project = Project(name: "Garden shed", folderID: store.defaultFolderID)
            for name in ["Plan", "Do", "Finish"] { project.phases.append(.init(name: name, colorHex: project.nextPhaseHex)) }
            let saved = store.saveProject(project)
            app.newProjectID = saved.id
            app.projectLayout = arguments.contains("--roadmap") ? .roadmap : .board
            app.selection = .project(saved.id)
        case "project-drag":
            // Moves a bar on the roadmap, then each of its ends, then a milestone, to prove that they
            // follow the pointer a day at a time.
            guard let project = store.projects.first else { break }
            app.projectLayout = .roadmap
            app.selection = .project(project.id)
            try? await Task.sleep(for: .milliseconds(1500))
            func text(_ title: String) -> String {
                store.tasks.first { $0.title == title }?.workDays.map(DayText.days) ?? "gone"
            }
            for (title, share, days) in [("Paint the walls", 0.5, 2), ("Paint the walls", 1.0, 1), ("Paint the walls", 0.0, -1), ("Quotes agreed", 0.5, -1)] {
                guard let task = store.tasks.first(where: { $0.title == title }), let span = task.workDays,
                      let bar = frames["bar-\(task.id)"], let other = frames["bar-\(store.tasks.first { $0.title == "Fit the cabinets" }?.id ?? "")"]
                else { print("DRAG \(title): not on screen"); continue }
                let before = DayText.days(span)
                // "Fit the cabinets" takes four days, which gives the width of one.
                let day = (other.width + 4) / 4
                let x = min(max(bar.minX + bar.width * share, bar.minX + 3), bar.maxX - 3)
                await drag(from: CGPoint(x: x, y: bar.midY), by: CGSize(width: day * CGFloat(days), height: 0))
                print("DRAG \(title) at \(share) by \(days): \(before) -> \(text(title))")
            }
            fflush(stdout)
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
        case "task-notes-format", "task-notes-view":
            // Plain lines, as Reminders keeps them; the view scene adds formatting to show it rendered.
            guard var task = store.tasks.first(where: { !$0.isDone }) else { break }
            task.notes = arguments[index + 1] == "task-notes-view"
                ? "Bring the **forms**\n**Call before 5**\nAsk for *two copies*\n- [ ] Passport photos\n- [x] Receipt"
                : "Bring the forms\nCall before 5\nAsk for two copies\nPassport photos\nReceipt"
            store.saveTask(task)
            formatsTaskNotes = arguments[index + 1] == "task-notes-format"
            app.selection = .tasks
            app.selectedTaskID = task.id
        case "markdown-format":
            formatsMarkdown = true
            app.selection = .notes
            app.selectedNoteID = store.notes.first { $0.format == .markdown && $0.body.contains("onboarding") }?.id
        case "add-details", "add-details-when", "add-details-palette", "add-details-result":
            // A bare title, with everything else picked by hand rather than typed.
            var picks = EntryChoices()
            picks.day = .some(Date().startOfDay.addingDays(1))
            picks.minutes = .some(17 * 60)
            picks.repeatRule = .some(.weekly)
            picks.priority = .high
            picks.folderID = store.folders.dropFirst().first?.id
            entryText = "Call the bank"
            entryChoices = picks
            showsEntryWhen = arguments[index + 1] == "add-details-when"
            if arguments[index + 1] == "add-details-palette" {
                app.openQuickAdd(kind: .task)
            } else if arguments[index + 1] == "add-details-result" {
                entryText = nil
                let entry = picks.applied(to: QuickParser().parse("Call the bank"))
                if case .task(let id)? = store.add(entry, folderID: picks.folderID), let task = store.task(id) {
                    print("ADDED title=\(task.title) due=\(task.due.map { DayText.relative($0) } ?? "-") time=\(task.hasTime ? DayText.time(task.due ?? Date()) : "-") repeat=\(task.repeatRule?.label ?? "-") priority=\(task.priority.label) list=\(store.folder(task.folderID)?.name ?? "-")")
                    app.selection = .tasks
                    app.selectedTaskID = id
                }
            } else {
                app.selection = .tasks
            }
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
        case "menubar-real":
            // Opens the real panel from the menu bar item, then opens and closes its month four times,
            // so the animation can be watched from outside.
            func buttons(in view: NSView?) -> [NSButton] {
                guard let view else { return [] }
                return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
            }
            func panelWindow() -> NSWindow? {
                NSApp.windows.first { $0.isVisible && $0.frame.width < 400 && $0.frame.height > 300 && !$0.className.contains("StatusBar") }
            }
            // The menu bar item answers a real press, so one is made up and handed to its window.
            if let window = NSApp.windows.first(where: { $0.className.contains("StatusBar") && !buttons(in: $0.contentView).isEmpty }),
               let button = buttons(in: window.contentView).first {
                let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
                func press(_ kind: NSEvent.EventType) -> NSEvent? {
                    NSEvent.mouseEvent(
                        with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0
                    )
                }
                // The button follows the mouse until it is let go, so the release is queued first.
                if let down = press(.leftMouseDown), let up = press(.leftMouseUp) {
                    // Posted from another thread while the button holds the main one; nothing else touches it.
                    nonisolated(unsafe) let release = up
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { NSApp.postEvent(release, atStart: false) }
                    button.mouseDown(with: down)
                }
                try? await Task.sleep(for: .milliseconds(800))
                print("OPENED-BY mouse=\(panelWindow() != nil)")
                if panelWindow() == nil, let action = button.action {
                    NSApp.sendAction(action, to: button.target, from: button)
                    try? await Task.sleep(for: .milliseconds(800))
                    print("OPENED-BY action=\(panelWindow() != nil) action=\(action)")
                }
            }
            try? await Task.sleep(for: .milliseconds(700))
            // If the real panel would not open, the same view in a plain window stands in for it.
            if panelWindow() == nil {
                showMenuBarPreview(store: store, app: app)
                try? await Task.sleep(for: .milliseconds(800))
                print("USING stand-in window")
            }
            let panel = panelWindow() ?? previewWindow
            print("PANEL \(panel?.windowNumber ?? -1) \(panel?.className ?? "none")")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(1500))
            for round in 1...4 {
                print("TOGGLE \(round) \(Date().timeIntervalSince1970) height \(Int(panel?.frame.height ?? 0))")
                fflush(stdout)
                NotificationCenter.default.post(name: .debugToggleMenuBarMonth, object: nil)
                try? await Task.sleep(for: .milliseconds(1500))
            }
            print("END height \(Int(panel?.frame.height ?? 0))")
            fflush(stdout)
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
        case "print-day", "print-week", "print-review":
            // Writes the page as a PDF where it can be looked at, and opens the sheet for a picture.
            let kind: PrintKind = arguments[index + 1] == "print-day" ? .day : arguments[index + 1] == "print-week" ? .week : .review
            app.selection = kind == .review ? .review : kind == .week ? .upcoming : .today
            let paper = PrintRenderer.paperSize
            let data = PrintRenderer.pdf(of: PrintRenderer.page(kind, date: Date(), store: store, size: paper), size: paper)
            // Printed as text: the app's sandbox keeps its files where nothing outside can read them.
            print("PRINT \(data?.count ?? 0) bytes paper \(Int(paper.width))x\(Int(paper.height))")
            print("PDF64 \(data?.base64EncodedString() ?? "")")
            fflush(stdout)
            app.showPrint = true
        case "spotlight":
            // Hands the sample plans to Spotlight under a throwaway domain, asks Spotlight for one of
            // them, follows the result back into the app, and takes everything out again.
            let entries = SpotlightIndex.entries(
                tasks: store.tasks, events: store.events, notes: store.notes,
                folderName: { store.folder($0)?.name }, calendarName: { store.calendar($0)?.name }
            )
            let domain = "dayfold.debug"
            let items = entries.map { entry -> CSSearchableItem in
                let item = SpotlightIndex.item(entry)
                item.domainIdentifier = domain
                item.uniqueIdentifier = "debug-" + entry.identifier
                return item
            }
            let index = CSSearchableIndex.default()
            do {
                try await index.indexSearchableItems(items)
                print("SPOTLIGHT indexed \(items.count) of kinds \(Set(entries.map(\.kind.rawValue)).sorted())")
                var found: [String] = []
                for attempt in 1...10 where found.isEmpty {
                    try? await Task.sleep(for: .milliseconds(700))
                    let context = CSSearchQueryContext()
                    context.fetchAttributes = ["title", "contentDescription"]
                    let query = CSSearchQuery(queryString: "title == \"*car insurance*\"c", queryContext: context)
                    for try await result in query.results {
                        found.append("\(result.item.uniqueIdentifier) | \(result.item.attributeSet.contentDescription ?? "")")
                    }
                    if !found.isEmpty { print("SPOTLIGHT found on attempt \(attempt): \(found)") }
                }
                if found.isEmpty { print("SPOTLIGHT nothing found") }
                if let identifier = found.first?.components(separatedBy: " | ").first?.replacingOccurrences(of: "debug-", with: "") {
                    let opened = app.open(spotlightIdentifier: identifier, store: store)
                    print("SPOTLIGHT opened=\(opened) selection=\(String(describing: app.selection)) task=\(store.task(app.selectedTaskID)?.title ?? "none")")
                }
                try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                print("SPOTLIGHT cleaned up")
            } catch {
                print("SPOTLIGHT error \(error)")
            }
            fflush(stdout)
        case "templates":
            app.selection = .folder("folder-home")
            app.openTemplates(store.templates.first?.id)
        case "template-used":
            app.selection = .tasks
            if let template = store.templates.first { TemplateMenu.use(template, store: store, app: app, folderID: nil) }
        case "calendar-drag":
            // Moves a calendar block an hour later by hand, to prove the pointer still picks blocks up.
            app.selection = .calendar
            app.calendarMode = .week
            try? await Task.sleep(for: .milliseconds(1500))
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
                  let content = window.contentView else { break }
            let visible = frames.filter { $0.value.minY > 200 && $0.value.maxY < content.bounds.height - 80 && $0.value.height > 30 }
            guard let (id, frame) = visible.min(by: { $0.value.minY < $1.value.minY }),
                  let before = store.events.first(where: { $0.id == id }) else {
                print("DRAG no block on screen (\(frames.count) known)"); fflush(stdout); break
            }
            func mouse(_ kind: NSEvent.EventType, dy: CGFloat) {
                let point = CGPoint(x: frame.midX, y: content.bounds.height - (frame.minY + 8) - dy)
                if let event = NSEvent.mouseEvent(
                    with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) { NSApp.postEvent(event, atStart: false) }
            }
            mouse(.leftMouseDown, dy: 0)
            for step in 1...9 {
                try? await Task.sleep(for: .milliseconds(40))
                mouse(.leftMouseDragged, dy: CGFloat(step) * 6)
            }
            try? await Task.sleep(for: .milliseconds(300))
            print("DRAG lifted frame \(frames[id].map { Int($0.minY) } ?? -1) from \(Int(frame.minY))")
            mouse(.leftMouseUp, dy: 54)
            try? await Task.sleep(for: .milliseconds(500))
            let after = store.events.first { $0.id == id }
            print("DRAG \(before.title): \(DayText.time(before.start)) -> \(after.map { DayText.time($0.start) } ?? "gone")")
            fflush(stdout)
        case "task-alert":
            // A timed task that alerts early and repeats on chosen days, as the inspector shows it.
            guard var task = store.tasks.first(where: { !$0.isDone }) else { break }
            task.due = Date().startOfDay.addingDays(1).addingMinutes(17 * 60 + 30)
            task.hasTime = true
            task.alertBefore = 15
            task.repeatRule = RepeatRule(unit: .week, weekdays: [2, 4, 6])
            store.saveTask(task)
            app.selection = .tasks
            app.selectedTaskID = task.id
        case "custom-repeat-week", "custom-repeat-month":
            let start = Date().startOfDay.addingMinutes(9 * 60)
            let rule = arguments[index + 1] == "custom-repeat-week"
                ? RepeatRule(unit: .week, interval: 2, weekdays: [3, 5])
                : RepeatRule(unit: .month, weekdays: [6], weekOfMonth: -1)
            let host = NSHostingView(rootView: RepeatRuleEditor(rule: rule, start: start) { picked in
                print("PICKED \(picked.label)")
                fflush(stdout)
            } cancel: {})
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Custom Repeat"
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
            previewWindow = window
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
