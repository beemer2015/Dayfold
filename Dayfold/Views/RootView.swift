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
                .background(Color(nsColor: .windowBackgroundColor))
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
                        Divider()
                        TemplateMenu(store: store, app: app)
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .help("New task, event, note, or tasks from a template")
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
            if let toast = store.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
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

struct SidebarView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var newFolderColor = Palette.hexes[4]

    var body: some View {
        @Bindable var app = app
        List(selection: $app.selection) {
            Section {
                Label("Today", systemImage: "sun.max")
                    .badge(todayCount)
                    .tag(SidebarItem.today)
                Label("Upcoming", systemImage: "calendar.day.timeline.left").tag(SidebarItem.upcoming)
                Label("Calendar", systemImage: "calendar").tag(SidebarItem.calendar)
                Label("Tasks", systemImage: "checklist")
                    .badge(store.tasks.filter { !$0.isDone }.count)
                    .tag(SidebarItem.tasks)
                Label("Habits", systemImage: "flame").tag(SidebarItem.habits)
                Label("Notes", systemImage: "note.text").tag(SidebarItem.notes)
                Label("Review", systemImage: "chart.bar").tag(SidebarItem.review)
            }
            Section("Folders") {
                ForEach(store.folders) { folder in
                    Label {
                        Text(folder.name)
                    } icon: {
                        Image(systemName: "folder.fill").foregroundStyle(folder.color)
                    }
                    .badge(store.openTaskCount(folderID: folder.id))
                    .tag(SidebarItem.folder(folder.id))
                    .dropDestination(for: String.self) { items, _ in
                        _ = moveTasks(items, to: folder)
                    }
                    .contextMenu {
                        TemplateMenu(store: store, app: app, folderID: folder.id)
                        Button("Save as Template", systemImage: "square.on.square") {
                            let open = store.tasks.filter { $0.folderID == folder.id && !$0.isDone }
                            if let template = store.saveAsTemplate(open, name: folder.name) { app.openTemplates(template.id) }
                        }
                        .disabled(store.openTaskCount(folderID: folder.id) == 0)
                    }
                }
            }
            if !store.taskTags.isEmpty {
                Section("Tags") {
                    ForEach(store.taskTags.prefix(10), id: \.self) { tag in
                        Label(tag, systemImage: "number")
                            .badge(store.tasks.filter { !$0.isDone && $0.tags.contains(tag) }.count)
                            .tag(SidebarItem.label(tag))
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        // Sidebar icons take the system accent unless told otherwise.
        .labelStyle(SidebarLabelStyle())
        // A bar, not a plain inset: the list fades out as it scrolls beneath the month.
        .safeAreaBar(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                SidebarMonth()
                    .padding(.bottom, 4)
                Button {
                    showNewFolder = true
                } label: {
                    Label("New Folder", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .popover(isPresented: $showNewFolder, arrowEdge: .top) { newFolderForm }

                Label(
                    store.mode == .apple ? "Apple Calendar & Reminders" : "Stored on this Mac",
                    systemImage: store.mode == .apple ? "arrow.triangle.2.circlepath" : "internaldrive"
                )
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help(store.mode == .apple
                    ? "Events and tasks sync with Apple Calendar and Reminders. Change this in Settings."
                    : "Events and tasks are kept only in Dayfold. Change this in Settings.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var todayCount: Int {
        store.tasks(on: Date()).filter { !$0.isDone }.count + store.overdueTasks.count
    }

    private var newFolderForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Folder").font(.headline)
            TextField("Name", text: $newFolderName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(createFolder)
            ColorSwatches(selection: $newFolderColor)
            HStack {
                Spacer()
                Button("Cancel") { showNewFolder = false }
                Button("Create", action: createFolder)
                    .buttonStyle(.borderedProminent)
                    .disabled(newFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
    }

    private func createFolder() {
        guard let folder = store.addFolder(name: newFolderName, colorHex: newFolderColor) else { return }
        newFolderName = ""
        showNewFolder = false
        app.selection = .folder(folder.id)
    }

    private func moveTasks(_ payloads: [String], to folder: Folder) -> Bool {
        var moved = false
        for payload in payloads where payload.hasPrefix("task:") {
            guard var task = store.task(String(payload.dropFirst(5))) else { continue }
            task.folderID = folder.id
            store.saveTask(task)
            moved = true
        }
        return moved
    }
}

struct ColorSwatches: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Palette.hexes, id: \.self) { hex in
                Button {
                    selection = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 20, height: 20)
                        .overlay {
                            if selection == hex {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Colour \(hex)")
            }
        }
    }
}

/// Colours sidebar icons with the accent chosen in Settings. An icon that sets its own colour keeps it.
private struct SidebarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.foregroundStyle(Color.appAccent)
        }
    }
}
