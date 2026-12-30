import Observation
import SwiftUI

enum SidebarItem: Hashable {
    case today, upcoming, calendar, tasks, habits, notes, review
    case folder(String)
    /// Tasks carrying a tag.
    case label(String)
    #if os(macOS)
    case project(UUID)
    #endif
}

#if os(macOS)
/// The ways to look at a project.
enum ProjectLayout: String, CaseIterable, Identifiable {
    case list = "List"
    case board = "Board"
    case roadmap = "Roadmap"

    var id: String { rawValue }
}
#endif

enum CalendarMode: String, CaseIterable, Identifiable {
    case day = "Day"
    case threeDay = "3 Days"
    case week = "Week"
    case month = "Month"

    var id: String { rawValue }
}

/// Navigation and transient UI state shared across the window.
@MainActor
@Observable
final class AppState {
    var selection: SidebarItem? = .today
    /// The task inspector and the assistant share the trailing column: opening one closes the other.
    var selectedTaskID: String? {
        didSet { if selectedTaskID != nil { showAssistant = false } }
    }
    var showAssistant = false {
        didSet { if showAssistant { selectedTaskID = nil } }
    }
    /// The task rows on screen, top to bottom, for the arrow keys (see `TaskKeyboard`).
    @ObservationIgnored var taskOrder: [String] = []
    /// Counts selections made with the arrow keys, so lists can scroll the chosen row into view.
    private(set) var keyboardMoves = 0

    func selectTaskFromKeyboard(_ id: String) {
        selectedTaskID = id
        keyboardMoves += 1
    }

    @ObservationIgnored let assistant = AssistantController()
    var selectedNoteID: UUID?
    var editingEvent: PlannerEvent?

    /// The "Plan my day" sheet.
    var showDayPlan = false
    /// The print and PDF sheet.
    var showPrint = false
    /// The templates sheet, and the template it opens on.
    var showTemplates = false
    var selectedTemplateID: UUID?

    /// Deletes a task, letting go of it first if it is the one open beside the list.
    func delete(_ task: PlannerTask, from store: PlannerStore) {
        if selectedTaskID == task.id { selectedTaskID = nil }
        store.deleteTask(task.id)
    }

    func openTemplates(_ id: UUID? = nil) {
        if let id { selectedTemplateID = id }
        showTemplates = true
    }

    #if os(macOS)
    /// What the project sheet is open on.
    struct ProjectDraft: Identifiable {
        var project: Project
        /// The project as it is kept now. nil for a new one.
        var original: Project?

        var id: UUID { project.id }
    }

    /// The sheet that makes a project or changes one.
    var projectDraft: ProjectDraft?
    /// The project that was just made: its page opens ready to type the first task.
    @ObservationIgnored var newProjectID: UUID?
    /// How projects are shown, whichever one is open.
    var projectLayout: ProjectLayout = AppState.saved("projectLayout").flatMap(ProjectLayout.init(rawValue:)) ?? .board {
        didSet { AppState.save(projectLayout.rawValue, "projectLayout") }
    }

    /// Opens the sheet for a new project, with phases to start from. Its tasks go in the folder on screen, or the default one.
    func newProject(in store: PlannerStore) {
        var folderID = store.defaultFolderID
        if case .folder(let shown) = selection, store.folder(shown) != nil { folderID = shown }
        var project = Project(name: "", folderID: folderID)
        for name in ["Plan", "Do", "Finish"] { project.phases.append(.init(name: name, colorHex: project.nextPhaseHex)) }
        projectDraft = ProjectDraft(project: project)
    }

    func edit(_ project: Project) { projectDraft = ProjectDraft(project: project, original: project) }

    /// Deletes a project, leaving its page first if that is the one on screen.
    func delete(_ project: Project, from store: PlannerStore) {
        if selection == .project(project.id) { selection = store.folder(project.folderID).map { .folder($0.id) } ?? .tasks }
        store.deleteProject(project.id)
    }
    #endif

    #if os(iOS)
    /// Sheets there that are a window and a popover of their own on the Mac.
    var showSettings = false
    var showNewFolder = false
    /// An event, or a line in quick add, holds something not saved yet: see `openFromOutside`.
    @ObservationIgnored var isWriting = false
    #endif

    var showQuickAdd = false
    var quickAddKind: ParsedEntry.Kind?

    var calendarDate = Date()
    var calendarMode: CalendarMode = AppState.saved("calendarMode").flatMap(CalendarMode.init(rawValue:)) ?? .week {
        didSet { AppState.save(calendarMode.rawValue, "calendarMode") }
    }
    /// The strip of unscheduled tasks beside the calendar, for dragging onto a time.
    var showCalendarTasks: Bool = (AppState.saved("calendarTasks") ?? AppState.calendarTasksAtFirst) != "hidden" {
        didSet { AppState.save(showCalendarTasks ? "shown" : "hidden", "calendarTasks") }
    }
    #if os(macOS)
    private static let calendarTasksAtFirst = "shown"
    #else
    /// On an iPad held upright the column takes the sidebar's place, so it waits to be asked for.
    private static let calendarTasksAtFirst = "hidden"
    #endif
    var upcomingAsBoard: Bool = AppState.saved("upcomingLayout") != "list" {
        didSet { AppState.save(upcomingAsBoard ? "board" : "list", "upcomingLayout") }
    }

    /// View preferences are remembered between launches, except in `--demo` runs.
    private static let remembersPreferences = !CommandLine.arguments.contains("--demo")

    private static func saved(_ key: String) -> String? {
        remembersPreferences ? UserDefaults.standard.string(forKey: key) : nil
    }

    private static func save(_ value: String, _ key: String) {
        if remembersPreferences { UserDefaults.standard.set(value, forKey: key) }
    }

    /// Moves the calendar one screenful earlier (-1) or later (1) in whichever view is showing.
    func stepCalendar(_ direction: Int) {
        switch calendarMode {
        case .day: calendarDate = calendarDate.addingDays(direction)
        case .threeDay: calendarDate = calendarDate.addingDays(3 * direction)
        case .week: calendarDate = calendarDate.addingDays(7 * direction)
        case .month: calendarDate = Calendar.current.date(byAdding: .month, value: direction, to: calendarDate) ?? calendarDate
        }
    }

    func openQuickAdd(kind: ParsedEntry.Kind? = nil) {
        quickAddKind = kind
        showQuickAdd = true
    }

    /// Jumps to wherever a newly created or searched-for item lives.
    func reveal(_ created: PlannerStore.Created, in store: PlannerStore) {
        switch created {
        case .task(let id):
            switch selection {
            case .today, .upcoming, .tasks, .folder, .label: break
            #if os(macOS)
            case .project(let shown) where store.task(id)?.place?.projectID == shown: break
            #endif
            default: selection = .tasks
            }
            selectedTaskID = id
        case .event(let id):
            if let event = store.event(id) { calendarDate = event.start }
            if selection != .today, selection != .upcoming { selection = .calendar }
        case .note(let id):
            selectedNoteID = id
            selection = .notes
        }
    }
}
