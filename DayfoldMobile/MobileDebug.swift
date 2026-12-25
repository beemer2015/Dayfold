#if DEBUG
import SwiftUI

/// Opens a debug build on a given screen, so each one can be checked in the simulator:
/// `simctl launch … --demo --scene <name>`. The Mac has its own, longer list in `DebugSnapshots.swift`.
@MainActor
enum DebugScenes {
    /// A line for the add fields to start with, and the picks made on it.
    static var entryText: String?
    static var entryChoices = EntryChoices()
    static var showsEntryWhen = false

    // The Mac's scenes that format notes by themselves; here that is tried by hand.
    static func runTaskNotesFormatting(
        perform: @escaping (NoteFormatAction) -> Void, select: @escaping (Range<Int>) -> Void,
        text: @escaping () -> String, isEditing: @escaping () -> Bool
    ) {}
    static func runMarkdownFormatting(
        isMarkdown: Bool, perform: @escaping (NoteFormatAction) -> Void,
        select: @escaping (Range<Int>) -> Void, body: @escaping () -> String
    ) {}

    static func applyIfRequested(store: PlannerStore, app: AppState, voice: VoiceNotes, focus: FocusTimer) async {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--scene"), arguments.indices.contains(index + 1) else { return }
        let open = store.tasks.first { $0.title == "Send Q4 budget draft" }
        switch arguments[index + 1] {
        case "upcoming": app.selection = .upcoming
        case "calendar": app.selection = .calendar
        case "calendar-3": app.selection = .calendar; app.calendarMode = .threeDay
        case "calendar-month": app.selection = .calendar; app.calendarMode = .month
        case "calendar-week": app.selection = .calendar; app.calendarMode = .week
        case "tasks": app.selection = .tasks
        case "folder": app.selection = store.folders.dropFirst().first.map { .folder($0.id) }
        case "habits": app.selection = .habits
        case "notes": app.selection = .notes
        case "note": app.selection = .notes; app.selectedNoteID = store.notes.first?.id
        case "review": app.selection = .review
        case "task": app.selectedTaskID = open?.id
        case "event": app.editingEvent = store.events.first
        case "new-event": app.editingEvent = store.draftEvent()
        case "plan": app.showDayPlan = true
        case "templates": app.showTemplates = true
        case "settings": app.showSettings = true
        case "assistant": app.showAssistant = true
        case "folder-new": app.showNewFolder = true
        case "add":
            entryText = "Coffee with Lena fri 9:30 for 1h"
            app.openQuickAdd()
        case "add-empty": app.openQuickAdd()
        case "focus": if let open { focus.start(task: open, minutes: 25) }
        case "record": await voice.startRecording(into: nil)
        case "toast": if let open { store.toggleTask(open.id) }
        default: NSLog("Unknown scene %@", arguments[index + 1])
        }
    }
}
#endif
