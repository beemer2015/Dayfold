import SwiftUI

/// The whole app on an iPhone or iPad: tabs along the bottom where it is narrow, the Mac's sidebar where
/// there is room, and the sheets and messages both of them share.
struct MobileRootView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(AccentChoice.defaultsKey) private var accent = AccentChoice.standard.rawValue

    /// An iPhone (a big one on its side too) and an iPad window made small get the phone's layout.
    private var isPhone: Bool { width != .regular || height != .regular }

    private var showsRunning: Bool {
        RunningBar.isNeeded(voice: voice, focus: focus, openNoteID: app.selection == .notes ? app.selectedNoteID : nil)
    }

    var body: some View {
        Group {
            if isPhone { PhoneTabs() } else { PadLayout(showsRunning: showsRunning) }
        }
        // Views that read `Color.appAccent` directly are rebuilt when another colour is chosen.
        .id(accent)
        .environment(\.isPhoneLayout, isPhone)
        .overlay(alignment: .bottom) {
            // Clear of the tabs and the add bar on a phone, and of what is running on an iPad.
            ToastLayer { isPhone ? 124 : showsRunning ? 84 : 22 }
        }
        .animation(.snappy(duration: 0.3), value: store.toast)
        .sheet(item: sheet) { sheet in
            content(sheet)
                .environment(\.isPhoneLayout, isPhone)
                .overlay(alignment: .bottom) {
                    // On a phone a sheet covers the page and the message there, so it shows its own. Not
                    // while it closes: by then the one on the page is coming into view.
                    ToastLayer { isPhone && current?.id == sheet.id ? sheet.toastInset : nil }
                }
        }
        .alert("Dayfold", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onChange(of: app.calendarDate) { _, date in store.ensureEventsLoaded(around: date) }
        .onChange(of: appearance, initial: true) { applyAppearance() }
    }

    // MARK: Sheets

    /// Only one sheet can be up at a time, so what is asked for is put in order here. When the first
    /// gives way to another (a task found in quick add), the system swaps one for the other.
    private enum Sheet: Identifiable {
        case welcome, event(PlannerEvent), dayPlan, templates, settings, newFolder, quickAdd, task(PlannerTask), assistant

        var id: String {
            switch self {
            case .welcome: "welcome"
            case .event(let event): "event:\(event.id)"
            case .dayPlan: "dayPlan"
            case .templates: "templates"
            case .settings: "settings"
            case .newFolder: "newFolder"
            case .quickAdd: "quickAdd"
            case .task(let task): "task:\(task.id)"
            case .assistant: "assistant"
            }
        }

        /// The room below a message, clear of the assistant's text field. nil for a sheet that closes as
        /// soon as something is done in it, as the message then shows on the page.
        var toastInset: CGFloat? {
            switch self {
            case .task, .templates: 12
            case .assistant: 74
            default: nil
            }
        }
    }

    private var current: Sheet? {
        if store.mode == nil { return .welcome }
        if let event = app.editingEvent { return .event(event) }
        if app.showDayPlan { return .dayPlan }
        if app.showTemplates { return .templates }
        if app.showSettings { return .settings }
        if app.showNewFolder { return .newFolder }
        // An iPad shows the rest beside or over the page, as the Mac does.
        guard isPhone else { return nil }
        if app.showQuickAdd { return .quickAdd }
        if let task = store.task(app.selectedTaskID) { return .task(task) }
        return app.showAssistant ? .assistant : nil
    }

    private var sheet: Binding<Sheet?> {
        Binding(get: { current }, set: { new in
            guard new == nil, let current else { return }
            switch current {
            case .welcome: break
            case .event: app.editingEvent = nil
            case .dayPlan: app.showDayPlan = false
            case .templates: app.showTemplates = false
            case .settings: app.showSettings = false
            case .newFolder: app.showNewFolder = false
            case .quickAdd: app.closeQuickAdd()
            case .task: app.selectedTaskID = nil
            case .assistant: app.showAssistant = false
            }
        })
    }

    @ViewBuilder
    private func content(_ sheet: Sheet) -> some View {
        switch sheet {
        case .welcome: WelcomeSheet()
        case .event(let event): EventEditor(event: event)
        case .dayPlan: DayPlanSheet()
        case .templates: TemplatesSheet()
        case .settings: SettingsSheet()
        case .newFolder: NewFolderSheet()
        case .quickAdd: QuickAddSheet()
        case .task(let task): TaskSheet(task: task)
        case .assistant: AssistantSheet()
        }
    }

    /// Light, dark or as the system has it. Set on the window, so sheets and menus follow too.
    private func applyAppearance() {
        let arguments = CommandLine.arguments
        let choice = arguments.contains("--light") ? "light" : arguments.contains("--dark") ? "dark" : appearance
        let style: UIUserInterfaceStyle = choice == "light" ? .light : choice == "dark" ? .dark : .unspecified
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.overrideUserInterfaceStyle = style }
        }
    }
}

extension AppState {
    func closeQuickAdd() {
        showQuickAdd = false
        quickAddKind = nil
    }

    /// Shows what was asked for from outside Dayfold (an alert, Spotlight) with nothing left in front of
    /// it. Only something being written and not saved yet stays, with the page asked for behind it.
    func openFromOutside(_ open: () -> Void) {
        let written = editingEvent
        if !isWriting {
            editingEvent = nil
            showDayPlan = false
            showTemplates = false
            showSettings = false
            showNewFolder = false
            closeQuickAdd()
            selectedTaskID = nil
            showAssistant = false
        }
        open()
        if isWriting { editingEvent = written }
    }

    /// A new, empty note, open to be written.
    func addNote(in store: PlannerStore) {
        let note = store.addNote()
        selection = .notes
        selectedNoteID = note.id
    }

    /// Says what a phone's add sheet made and where it went, and leaves you where you were. A note is
    /// opened, as it has only a title so far.
    func confirmAdded(_ created: PlannerStore.Created, in store: PlannerStore) {
        switch created {
        case .task(let id):
            guard let task = store.task(id) else { return }
            let place = DayText.due(task).map { "Added for \($0)" } ?? "Added to \(store.folder(task.folderID)?.name ?? "Tasks")"
            store.announce(place, symbol: "checkmark.circle.fill") { store.deleteTask(id) }
        case .event(let id):
            guard let event = store.event(id) else { return }
            let time = event.isAllDay ? "" : " \(DayText.time(event.start))"
            store.announce("Added for \(DayText.relative(event.start))\(time)", symbol: "calendar") { store.deleteEvent(id) }
        case .note:
            selectedTaskID = nil
            reveal(created, in: store)
        }
    }
}

// MARK: - Small sheets

/// The first-run choice, able to scroll for large text and small screens.
private struct WelcomeSheet: View {
    var body: some View {
        ScrollView { OnboardingView().frame(maxWidth: .infinity) }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.screenBackground)
    }
}

/// A task's details, which the Mac and iPad show beside the list.
private struct TaskSheet: View {
    let task: PlannerTask
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TaskDetailView(task: task)
                .id(task.id)
                .navigationTitle("Task")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        // A form is hard to read on glass, which a half-height sheet is made of otherwise.
        .presentationBackground(Color.screenBackground)
    }
}

private struct AssistantSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AssistantPanel()
                .background(Color.screenBackground)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
        }
    }
}

private struct NewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = Palette.hexes[4]

    var body: some View {
        NewFolderForm(name: $name, color: $color) { dismiss() }
            .popoverSize(width: 320)
    }
}
