import SwiftUI

/// A full-size iPad window: the Mac's sidebar, toolbar and trailing panel.
struct PadLayout: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    /// Something is running that the page doesn't show itself.
    let showsRunning: Bool

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            SidebarView()
                .navigationTitle("Dayfold")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Settings", systemImage: "gearshape") { app.showSettings = true }
                    }
                }
                // The keyboard belongs to the screen beside it; the month stays at the bottom.
                .ignoresSafeArea(.keyboard, edges: .bottom)
        } detail: {
            NavigationStack {
                screen
                    .animation(.smooth(duration: 0.22), value: app.selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.screenBackground)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if showsRunning { running }
                    }
                    .animation(.snappy(duration: 0.3), value: showsRunning)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { tools }
            }
        }
        .inspector(isPresented: inspector) {
            if app.showAssistant {
                AssistantPanel()
                    .inspectorColumnWidth(min: 320, ideal: 360, max: 460)
            } else if let task = store.task(app.selectedTaskID) {
                TaskDetailView(task: task)
                    .id(task.id)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
            } else if showsTray {
                CalendarTaskTray()
                    .inspectorColumnWidth(min: 240, ideal: 260, max: 320)
            }
        }
        .overlay {
            if app.showQuickAdd { QuickAddPalette() }
        }
        .animation(.smooth(duration: 0.22), value: app.showQuickAdd)
    }

    @ViewBuilder
    private var screen: some View {
        switch app.selection ?? .today {
        case .today: TodayView()
        case .upcoming: UpcomingView()
        case .calendar: CalendarScreen()
        case .tasks: TasksView(filter: .all)
        case .folder(let id): TasksView(filter: .folder(id)).id(id)
        case .label(let tag): TasksView(filter: .label(tag)).id(tag)
        case .habits: HabitsView()
        case .notes: NotesView()
        case .review: ReviewView()
        }
    }

    private var running: some View {
        RunningBar()
            .padding(.horizontal, 10)
            .frame(maxWidth: 420)
            .frame(height: 50)
            .glassEffect(.regular, in: Capsule())
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ToolbarContentBuilder
    private var tools: some ToolbarContent {
        @Bindable var app = app
        if app.selection == .calendar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button("Earlier", systemImage: "chevron.left") { app.stepCalendar(-1) }
                Button("Today") { app.calendarDate = Date() }
                Button("Later", systemImage: "chevron.right") { app.stepCalendar(1) }
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle("Unscheduled Tasks", systemImage: "checklist", isOn: $app.showCalendarTasks)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Search or Create", systemImage: "magnifyingglass") { app.openQuickAdd() }
            Button("Assistant", systemImage: "sparkles") { app.showAssistant.toggle() }
            Menu("New", systemImage: "plus") {
                Button("New Task", systemImage: "checkmark.circle") { app.openQuickAdd(kind: .task) }
                Button("New Event", systemImage: "calendar") { app.editingEvent = store.draftEvent() }
                Button("New Note", systemImage: "note.text") { app.addNote(in: store) }
                Divider()
                TemplateMenu(store: store, app: app)
            }
        }
    }

    /// Tasks waiting for a time, beside the calendar. A task's details and the assistant go before them.
    private var showsTray: Bool { app.selection == .calendar && app.showCalendarTasks }

    private var inspector: Binding<Bool> {
        Binding(
            get: { app.showAssistant || store.task(app.selectedTaskID) != nil || showsTray },
            set: {
                guard !$0 else { return }
                if app.showAssistant || app.selectedTaskID != nil {
                    app.selectedTaskID = nil
                    app.showAssistant = false
                } else {
                    app.showCalendarTasks = false
                }
            }
        )
    }
}
