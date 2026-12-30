import SwiftUI

@main
struct DayfoldApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store: PlannerStore
    @State private var app: AppState
    @State private var voice: VoiceNotes
    @State private var notifications: NotificationCoordinator
    @State private var focus: FocusTimer

    init() {
        // Closing the planner window leaves the app running in the menu bar. Without this, macOS
        // remembers "no windows open" and the next launch would come up with nothing on screen.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true, "NSQuitAlwaysKeepsWindows": false])
        let arguments = CommandLine.arguments
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        // The Dock icon is there only while a window is open; closed, Dayfold is a menu bar item alone.
        if !isTesting { DockPresence.shared.start() }
        let store: PlannerStore
        if arguments.contains("--demo") {
            // Sample content held in memory; nothing is read from or written to disk.
            store = PlannerStore(fileURL: nil, seed: SampleData.make())
        } else if isTesting {
            store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        } else {
            store = PlannerStore(fileURL: PlannerStore.defaultFileURL)
        }
        _store = State(initialValue: store)
        // Made here, not in the property's declaration, so the voice controller can ask which note is selected.
        // (A default value on an `@State` holding an @Observable object is created lazily and cannot be read here.)
        let app = AppState()
        _app = State(initialValue: app)
        let isNoteOpen: (UUID) -> Bool = { [app] id in app.selectedNoteID == id }
        let voice: VoiceNotes
        if arguments.contains("--demo") {
            // The demo never opens the microphone and keeps nothing: a debug build pretends, a release build has no recording.
            #if DEBUG
            voice = VoiceNotes(
                store: store, directory: VoiceNotes.demoDirectory, directoryIsTemporary: true,
                capture: SimulatedCapture(permission: .granted), isNoteOpen: isNoteOpen
            )
            #else
            voice = VoiceNotes(store: store, directory: nil, isNoteOpen: isNoteOpen)
            #endif
        } else if isTesting {
            voice = VoiceNotes(store: store, directory: nil, isNoteOpen: isNoteOpen)
        } else {
            voice = VoiceNotes(store: store, directory: VoiceNotes.defaultDirectory, isNoteOpen: isNoteOpen)
        }
        _voice = State(initialValue: voice)
        #if DEBUG
        VoiceDebug.controller = voice
        #endif
        // Real alerts and the Dock badge only for a normal launch: never in --demo, never under XCTest.
        // The live client installs the notification delegate here, before the app finishes launching,
        // so a click on an alert that launched Dayfold still arrives.
        let isLive = !arguments.contains("--demo") && !isTesting
        QuickCapturePanel.shared.store = store
        IntentContext.store = store
        AppDelegate.usesGlobalShortcut = isLive
        // `--widget-feed` lets a demo run write the widgets' snapshot too, for checking the hand-off.
        if isLive || arguments.contains("--widget-feed") { WidgetFeed.shared.start(store: store, isDemo: !isLive) }
        // Only a normal launch puts anything in Spotlight: sample and test data stay out of it.
        if isLive { SpotlightIndex.shared.start(store: store) }
        let focus = FocusTimer(store: store, defaults: isLive ? .standard : nil)
        if isLive { focus.onFinish = FocusAlert.post }
        _focus = State(initialValue: focus)
        #if DEBUG
        DebugScenes.focus = focus
        #endif
        _notifications = State(initialValue: NotificationCoordinator(
            store: store, client: isLive ? LiveNotificationClient() : nil, defaults: isLive ? .standard : nil
        ))
    }

    var body: some Scene {
        Window("Dayfold", id: "main") {
            RootView()
                .environment(store)
                .environment(app)
                .environment(voice)
                .environment(focus)
                .frame(minWidth: 940, minHeight: 580)
                .appAccentTint()
                #if DEBUG
                .task { await DebugScenes.applyIfRequested(store: store, app: app) }
                .modifier(NotificationDebugScenes(store: store, app: app, notifications: notifications))
                #endif
        }
        .defaultSize(width: 1240, height: 800)
        // Always show the planner on launch, even if its window was closed last time
        // (the app keeps running in the menu bar after the window closes).
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Quick Add…") { app.openQuickAdd() }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button("New Task") { app.openQuickAdd(kind: .task) }
                    .keyboardShortcut("n", modifiers: .command)
                Button("New Event") { app.editingEvent = store.draftEvent() }
                    .keyboardShortcut("e", modifiers: .command)
                Button("New Note") {
                    app.selectedNoteID = store.addNote().id
                    app.selection = .notes
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Project…") { app.newProject(in: store) }
                TemplateMenu(store: store, app: app)
                Divider()
                Button("Plan My Day…") { app.showDayPlan = true }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Print or Save as PDF…") { app.showPrint = true }
                    .keyboardShortcut("p", modifiers: .command)
            }
            CommandMenu("Format") { FormatCommands() }
            CommandMenu("Go") {
                Button("Today") { app.selection = .today }.keyboardShortcut("1", modifiers: .command)
                Button("Upcoming") { app.selection = .upcoming }.keyboardShortcut("2", modifiers: .command)
                Button("Calendar") { app.selection = .calendar }.keyboardShortcut("3", modifiers: .command)
                Button("Tasks") { app.selection = .tasks }.keyboardShortcut("4", modifiers: .command)
                Button("Habits") { app.selection = .habits }.keyboardShortcut("5", modifiers: .command)
                Button("Notes") { app.selection = .notes }.keyboardShortcut("6", modifiers: .command)
                Button("Review") { app.selection = .review }.keyboardShortcut("7", modifiers: .command)
                Divider()
                Button("Assistant") { app.showAssistant.toggle() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(store)
                .environment(app)
                .environment(notifications)
                .environment(voice)
                .environment(focus)
                .appAccentTint()
        } label: {
            MenuBarLabel()
                .modifier(NotificationRouter())
                .environment(store)
                .environment(app)
                .environment(notifications)
                .environment(voice)
                .environment(focus)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(store)
                .environment(notifications)
                .environment(voice)
                .tint(Color.appAccent)
        }
    }
}

/// The menu bar icon, with the number of tasks still open today beside it. It exists from launch,
/// so it also makes sure the planner window is showing once the app has started, whatever window
/// state macOS tried to restore.
private struct MenuBarLabel: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app: AppState?
    @Environment(\.openWindow) private var openWindow
    @AppStorage("menuBarShowsCount") private var showsCount = true
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @Environment(FocusTimer.self) private var focus: FocusTimer?

    var body: some View {
        let remaining = store.tasks(on: Date()).filter { !$0.isDone }.count + store.overdueTasks.count
        HStack(spacing: 3) {
            Image("MenuBarIcon")
            if voice?.isRecording == true {
                Text("●").accessibilityLabel("Recording")
            } else if let focus, let run = focus.run {
                // While a focus session or break runs, its countdown takes the place of the task count.
                Text(run.isPaused ? "❙❙ \(focus.clockText)" : focus.clockText)
                    .monospacedDigit()
                    .accessibilityLabel("\(run.kind == .rest ? "Break" : "Focus"), \(focus.clockText) left")
            } else if showsCount, remaining > 0 {
                Text("\(remaining)").monospacedDigit()
            }
        }
        .accessibilityLabel(remaining == 1 ? "Dayfold, 1 task left today" : "Dayfold, \(remaining) tasks left today")
        .onReceive(NotificationCenter.default.publisher(for: .openSpotlightResult)) { note in
            guard let identifier = note.object as? String, let app else { return }
            DockPresence.shared.show()
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            app.open(spotlightIdentifier: identifier, store: store)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            let hasPlannerWindow = NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }
            if !hasPlannerWindow, !AppDelegate.launchedAtLogin { openWindow(id: "main") }
            #if DEBUG
            // `--dock-cycle`: close the planner, then reopen it the way the menu bar panel does,
            // so the Dock icon coming and going can be checked without a click.
            if CommandLine.arguments.contains("--dock-cycle") {
                try? await Task.sleep(for: .seconds(3))
                NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.performClose(nil)
                try? await Task.sleep(for: .seconds(5))
                DockPresence.shared.show()
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            #endif
        }
    }
}
