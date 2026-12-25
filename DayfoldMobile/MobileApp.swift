import CoreSpotlight
import SwiftUI

/// Dayfold on iPhone and iPad: the Mac's planner without the parts only a Mac has (the menu bar panel,
/// the shortcut that works in every app, printing, and the import from Apple Notes).
@main
struct DayfoldMobileApp: App {
    @State private var store: PlannerStore
    @State private var app: AppState
    @State private var voice: VoiceNotes
    @State private var notifications: NotificationCoordinator
    @State private var focus: FocusTimer
    /// Books the alert for the end of a running countdown.
    @State private var focusAlert: FocusAlert?

    init() {
        let isDemo = CommandLine.arguments.contains("--demo")
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        // Alerts, Spotlight and saved preferences only for a normal launch: never in --demo or under XCTest.
        let isLive = !isDemo && !isTesting

        let store: PlannerStore
        if isDemo {
            // Sample content held in memory; nothing is read from or written to storage.
            store = PlannerStore(fileURL: nil, seed: SampleData.make())
        } else if isTesting {
            store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        } else {
            store = PlannerStore(fileURL: PlannerStore.defaultFileURL)
        }
        _store = State(initialValue: store)
        let app = AppState()
        _app = State(initialValue: app)

        let isNoteOpen: (UUID) -> Bool = { [app] id in app.selectedNoteID == id }
        let voice: VoiceNotes
        if isDemo {
            #if DEBUG
            // The demo never opens the microphone: a debug build pretends, a release build has no recording.
            voice = VoiceNotes(
                store: store, directory: VoiceNotes.demoDirectory, directoryIsTemporary: true,
                capture: SimulatedCapture(permission: .granted), isNoteOpen: isNoteOpen
            )
            #else
            voice = VoiceNotes(store: store, directory: nil, isNoteOpen: isNoteOpen)
            #endif
        } else {
            voice = VoiceNotes(store: store, directory: isLive ? VoiceNotes.defaultDirectory : nil, isNoteOpen: isNoteOpen)
        }
        _voice = State(initialValue: voice)

        IntentContext.store = store
        if isLive { SpotlightIndex.shared.start(store: store) }

        let focus = FocusTimer(store: store, defaults: isLive ? .standard : nil)
        _focus = State(initialValue: focus)
        let alert = isLive ? FocusAlert() : nil
        alert?.follow(focus)
        _focusAlert = State(initialValue: alert)

        // The live client answers for alerts from here on, before the app finishes launching, so a tap
        // on an alert that launched Dayfold still arrives.
        _notifications = State(initialValue: NotificationCoordinator(
            store: store, client: isLive ? LiveNotificationClient() : nil, defaults: isLive ? .standard : nil
        ))
    }

    var body: some Scene {
        WindowGroup {
            MobileRootView()
                .modifier(NotificationRouter())
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                    app.openFromOutside { app.open(spotlightIdentifier: id, store: store) }
                }
                .environment(store)
                .environment(app)
                .environment(voice)
                .environment(focus)
                .environment(notifications)
                .appAccentTint()
                #if DEBUG
                .task { await DebugScenes.applyIfRequested(store: store, app: app, voice: voice, focus: focus) }
                #endif
        }
        // For an iPad's menu bar and keyboard.
        .commands { MobileCommands(store: store, app: app) }
    }
}

private struct MobileCommands: Commands {
    let store: PlannerStore
    let app: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Quick Add…") { app.openQuickAdd() }.keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("New Task") { app.openQuickAdd(kind: .task) }.keyboardShortcut("n", modifiers: .command)
            Button("New Event") { app.editingEvent = store.draftEvent() }.keyboardShortcut("e", modifiers: .command)
            Button("New Note") { app.addNote(in: store) }.keyboardShortcut("n", modifiers: [.command, .shift])
            TemplateMenu(store: store, app: app)
            Divider()
            Button("Plan My Day…") { app.showDayPlan = true }.keyboardShortcut("p", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { app.showSettings = true }.keyboardShortcut(",", modifiers: .command)
        }
        CommandMenu("Format") { FormatCommands() }
        CommandMenu("Go") {
            go("Today", .today, "1")
            go("Upcoming", .upcoming, "2")
            go("Calendar", .calendar, "3")
            go("Tasks", .tasks, "4")
            go("Habits", .habits, "5")
            go("Notes", .notes, "6")
            go("Review", .review, "7")
            Divider()
            Button("Assistant") { app.showAssistant.toggle() }.keyboardShortcut("a", modifiers: [.command, .shift])
        }
    }

    private func go(_ title: String, _ item: SidebarItem, _ key: KeyEquivalent) -> some View {
        Button(title) { app.selection = item }.keyboardShortcut(key, modifiers: .command)
    }
}
