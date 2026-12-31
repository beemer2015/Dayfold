import SwiftUI

struct RootView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            SidebarView()
        } detail: {
            detail
                // Screens cross-fade instead of snapping when you move around the sidebar.
                .animation(.smooth(duration: 0.22), value: app.selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onPreferenceChange(TaskOrderKey.self) { app.taskOrder = $0 }
                .background(Color.screenBackground)
                .navigationTitle("")
                .toolbar {
                if app.selection == .calendar {
                    // On the calendar, its own controls sit on the toolbar's glass with everything else.
                    ToolbarItem(placement: .navigation) {
                        ControlGroup {
                            Button { app.stepCalendar(-1) } label: { Label("Earlier", systemImage: "chevron.left") }
                                .help("Earlier")
                            Button("Today") { app.calendarDate = Date() }
                                .help("Go to today")
                            Button { app.stepCalendar(1) } label: { Label("Later", systemImage: "chevron.right") }
                                .help("Later")
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        Picker("View", selection: $app.calendarMode) {
                            ForEach(CalendarMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .help("Day, 3 days, week or month")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Toggle(isOn: $app.showCalendarTasks) {
                            Label("Unscheduled Tasks", systemImage: "checklist")
                        }
                        .help("Show tasks to drag onto the calendar")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    FocusToolbarButton()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        app.openQuickAdd()
                    } label: {
                        Label("Search or Create  ⌘K", systemImage: "magnifyingglass")
                            .labelStyle(.titleAndIcon)
                    }
                    .help("Search, or create anything (⌘K)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        app.showAssistant.toggle()
                    } label: {
                        Label("Assistant", systemImage: "sparkles")
                    }
                    .help("Ask the on-device assistant (⇧⌘A)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New Task", systemImage: "checkmark.circle") { app.openQuickAdd(kind: .task) }
                        Button("New Event", systemImage: "calendar") { app.editingEvent = store.draftEvent() }
                        Button("New Note", systemImage: "note.text") {
                            app.selectedNoteID = store.addNote().id
                            app.selection = .notes
                        }
                        Button("New Project…", systemImage: Project.symbol) { app.newProject(in: store) }
                        Divider()
                        TemplateMenu(store: store, app: app)
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .help("New task, event, note, project, or tasks from a template")
                }
                }
        }
        .inspector(isPresented: inspectorBinding) {
            if app.showAssistant {
                AssistantPanel()
                    .inspectorColumnWidth(min: 320, ideal: 360, max: 460)
            } else if let task = store.task(app.selectedTaskID) {
                TaskDetailView(task: task)
                    .id(task.id)
                    .inspectorColumnWidth(min: 290, ideal: 330, max: 420)
            }
        }
        .overlay(alignment: .bottom) {
            // Templates shows the message itself, as this one can't be clicked behind it. Only hidden then,
            // not taken away, so it still goes after its five seconds.
            ToastLayer { 22 }.opacity(app.showTemplates ? 0 : 1)
        }
        .animation(.snappy(duration: 0.3), value: store.toast)
        .overlay {
            if app.showQuickAdd { QuickAddPalette() }
        }
        .animation(.smooth(duration: 0.22), value: app.showQuickAdd)
        .onDeleteCommand {
            guard let id = app.selectedTaskID else { return }
            app.selectedTaskID = nil
            store.deleteTask(id)
        }
        .onAppear {
            applyAppearance()
            TaskKeyboard.shared.start(app: app, store: store)
        }
        .onChange(of: appearance) { applyAppearance() }
        .sheet(item: $app.editingEvent) { event in
            EventEditor(event: event)
        }
        .sheet(item: $app.projectDraft) { draft in
            ProjectEditor(draft: draft)
        }
        .sheet(isPresented: $app.showDayPlan) {
            DayPlanSheet()
        }
        .sheet(isPresented: $app.showTemplates) {
            TemplatesSheet()
        }
        .sheet(isPresented: $app.showPrint) {
            PrintSheet()
        }
        .sheet(isPresented: .constant(store.mode == nil)) {
            OnboardingView()
        }
        .alert("Dayfold", isPresented: errorBinding) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onChange(of: app.calendarDate) { _, date in
            store.ensureEventsLoaded(around: date)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch app.selection ?? .today {
        case .today: TodayView()
        case .upcoming: UpcomingView()
        case .calendar: CalendarScreen()
        case .tasks: TasksView(filter: .all)
        case .folder(let id): TasksView(filter: .folder(id)).id(id)
        case .label(let tag): TasksView(filter: .label(tag)).id(tag)
        case .project(let id):
            if let project = store.project(id) { ProjectView(project: project).id(id) } else { TasksView(filter: .all) }
        case .habits: HabitsView()
        case .notes: NotesView()
        case .review: ReviewView()
        }
    }

    /// Light, dark or follow the system, for every window.
    private func applyAppearance() {
        guard !CommandLine.arguments.contains("--light"), !CommandLine.arguments.contains("--dark") else { return }
        switch appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    private var inspectorBinding: Binding<Bool> {
        Binding(
            get: { app.showAssistant || store.task(app.selectedTaskID) != nil },
            set: {
                if !$0 {
                    app.selectedTaskID = nil
                    app.showAssistant = false
                }
            }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }
}
