import SwiftUI

/// First-run choice of where events and tasks live.
struct OnboardingView: View {
    @Environment(PlannerStore.self) private var store

    var body: some View {
        VStack(spacing: 18) {
            Image("MenuBarIcon")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .foregroundStyle(.tint)
            Text("Welcome to Dayfold").font(.title.weight(.bold))
            Text("Your calendar, tasks, habits and notes in one place. Where should your events and tasks live?")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                choice(
                    title: "Use Apple Calendar and Reminders",
                    detail: "Dayfold shows what's already there and syncs every change back, so your iPhone and Watch stay up to date.",
                    symbol: "calendar.badge.checkmark"
                ) {
                    Task { await store.connectApple() }
                }
                choice(
                    title: "Keep everything on this Mac",
                    detail: "Events and tasks are stored only in Dayfold. You can connect Apple's apps later in Settings.",
                    symbol: "internaldrive"
                ) {
                    store.useLocal()
                }
            }
            .disabled(store.isConnecting)

            if store.isConnecting { ProgressView().controlSize(.small) }
            Text("Notes and habits are always stored on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 480)
        .interactiveDismissDisabled()
    }

    private func choice(title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(cornerRadius: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// The tabs of the Settings window. A feature that needs settings adds a case here and one `Tab` below.
enum SettingsTab: Hashable {
    case general, appearance, notifications, data

    /// Which tab a freshly opened Settings window shows. Debug builds can open straight onto a tab
    /// with `--scene settings-<name>`, for checking it by eye.
    static var initial: SettingsTab {
        #if DEBUG
        let arguments = CommandLine.arguments
        if arguments.contains("settings-notifications") { return .notifications }
        if arguments.contains("settings-appearance") { return .appearance }
        if arguments.contains("settings-data") { return .data }
        #endif
        return .general
    }
}

/// The Settings window: one tab per area, so each feature adds a tab instead of lengthening one form.
struct SettingsView: View {
    @State private var tab = SettingsTab.initial

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) { GeneralSettingsPane() }
            Tab("Appearance", systemImage: "paintpalette", value: SettingsTab.appearance) { AppearanceSettingsPane() }
            Tab("Notifications", systemImage: "bell.badge", value: SettingsTab.notifications) { NotificationSettingsPane() }
            Tab("Data", systemImage: "externaldrive", value: SettingsTab.data) { DataSettingsPane() }
        }
    }
}

struct GeneralSettingsPane: View {
    @Environment(PlannerStore.self) private var store
    @AppStorage("menuBarShowsCount") private var menuBarShowsCount = true
    @AppStorage(CaptureShortcut.defaultsKey) private var captureShortcut = CaptureShortcut.standard.rawValue
    @State private var opensAtLogin = LoginItem.isEnabled
    @State private var inSpotlight = SpotlightIndex.isEnabled
    @State private var loginProblem: String?
    @State private var shortcutProblem: String?
    /// Demo runs never touch login items or the system-wide shortcut.
    private let isDemo = CommandLine.arguments.contains("--demo")

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open Dayfold when you log in", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, wanted in setLoginItem(wanted) }
                Text(loginProblem ?? "It starts in the menu bar, without opening the window.")
                    .font(.caption)
                    .foregroundStyle(loginProblem == nil ? Color.secondary : Color.red)
            }
            Section("Quick capture") {
                Picker("Shortcut from any app", selection: $captureShortcut) {
                    ForEach(CaptureShortcut.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: captureShortcut) { _, raw in setShortcut(raw) }
                Text(shortcutProblem ?? "Opens a small field for adding a task, event or note, whatever app you're in.")
                    .font(.caption)
                    .foregroundStyle(shortcutProblem == nil ? Color.secondary : Color.red)
            }
            Section("Menu bar") {
                Toggle("Show how many tasks are left today", isOn: $menuBarShowsCount)
            }
            Section("Spotlight") {
                Toggle("Find tasks, events and notes in Spotlight", isOn: $inSpotlight)
                    .onChange(of: inSpotlight) { _, wanted in
                        if !isDemo { SpotlightIndex.shared.setEnabled(wanted) }
                    }
                Text("Spotlight's index stays on this Mac. Turn this off and Dayfold takes its items out again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            NotesSettingsSection()
            Section("Events and tasks") {
                LabeledContent("Stored in") {
                    Text(store.mode == .apple ? "Apple Calendar and Reminders" : "This Mac")
                }
                if store.mode == .apple {
                    Button("Switch to This Mac") { store.useLocal() }
                } else {
                    Button("Connect Apple Calendar and Reminders…") {
                        Task { await store.connectApple() }
                    }
                    .disabled(store.isConnecting)
                }
                Text("Switching doesn't delete anything. Each place keeps its own events and tasks; notes and habits always stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLoginItem(_ wanted: Bool) {
        guard !isDemo, wanted != LoginItem.isEnabled else { return }
        do {
            try LoginItem.set(wanted)
            loginProblem = LoginItem.needsApproval
                ? "Allow Dayfold in System Settings › General › Login Items to finish turning this on."
                : nil
        } catch {
            loginProblem = "macOS wouldn't change this: \(error.localizedDescription)"
            opensAtLogin = LoginItem.isEnabled
        }
    }

    private func setShortcut(_ raw: String) {
        guard !isDemo, let shortcut = CaptureShortcut(rawValue: raw) else { return }
        shortcutProblem = GlobalHotKey.shared.apply(shortcut)
            ? nil
            : "\(shortcut.label) is already taken by another app. Pick a different one."
    }
}

struct AppearanceSettingsPane: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(AccentChoice.defaultsKey) private var accent = AccentChoice.standard.rawValue
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable

    var body: some View {
        Form {
            Section("Theme") {
                Picker("Theme", selection: $appearance) {
                    Text("Match System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section("Accent colour") {
                HStack(spacing: 10) {
                    ForEach(AccentChoice.allCases) { choice in
                        Button {
                            accent = choice.rawValue
                        } label: {
                            Circle()
                                .fill(choice.color)
                                .frame(width: 24, height: 24)
                                .overlay {
                                    if accent == choice.rawValue {
                                        Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                                    }
                                }
                                .overlay(Circle().strokeBorder(Color.primary.opacity(accent == choice.rawValue ? 0.35 : 0), lineWidth: 2).padding(-4))
                        }
                        .buttonStyle(.plain)
                        .help(choice.label)
                        .accessibilityLabel(choice.label)
                        .accessibilityAddTraits(accent == choice.rawValue ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
                Text("Used for highlights, ticks and buttons. Folders and calendars keep their own colours.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Lists") {
                Picker("Row spacing", selection: $density) {
                    ForEach(RowDensity.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Compact fits more on screen: one line per row, with folders and tags tucked away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct DataSettingsPane: View {
    @Environment(PlannerStore.self) private var store
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @State private var confirmSample = false
    @State private var pendingRestore: URL?
    @State private var backupMessage: String?
    @State private var backupFailed = false
    @State private var showNotesImport = false

    var body: some View {
        Form {
            Section("Backup") {
                HStack {
                    Button("Back Up Now…", action: backUp)
                    Button("Restore from Backup…", action: chooseRestore)
                }
                Text(backupMessage ?? "A backup is a folder with your notes as Markdown files, voice recordings, and everything else Dayfold stores on this Mac. Events and tasks kept in Apple Calendar and Reminders aren't included; iCloud already looks after those.")
                    .font(.caption)
                    .foregroundStyle(backupFailed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Apple Notes") {
                Button("Import from Apple Notes…") { showNotesImport = true }
                Text("Copies notes you choose into Dayfold. It is a one-off copy, not a sync.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Sample data") {
                Button("Load Sample Data…") { confirmSample = true }
                Text("Replaces the events, tasks, notes and habits stored on this Mac with an example week.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showNotesImport) { AppleNotesImportSheet().environment(store) }
        .confirmationDialog("Replace what's stored on this Mac with sample data?", isPresented: $confirmSample) {
            Button("Replace", role: .destructive) { store.loadSampleData() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current local events, tasks, notes and habits will be removed. Apple Calendar and Reminders aren't affected.")
        }
        .confirmationDialog(
            "Replace what's stored on this Mac with this backup?",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            presenting: pendingRestore
        ) { folder in
            Button("Replace", role: .destructive) { restore(from: folder) }
            Button("Cancel", role: .cancel) {}
        } message: { folder in
            Text("Your current notes, habits and local events and tasks will be replaced by those in “\(folder.lastPathComponent)”. A copy of what you have now is kept beside Dayfold's own file. Apple Calendar and Reminders aren't affected.")
        }
    }

    private func backUp() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Back Up Here"
        panel.message = "Choose where to put the backup folder."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        do {
            let result = try Backup.write(store.savedState, recordings: voice?.directory, to: parent)
            backupFailed = false
            backupMessage = "Backed up \(result.summary.text) to “\(result.folder.lastPathComponent)”."
            NSWorkspace.shared.activateFileViewerSelecting([result.folder])
        } catch {
            backupFailed = true
            backupMessage = "The backup couldn't be written: \(error.localizedDescription)"
        }
    }

    private func chooseRestore() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose Backup"
        panel.message = "Choose a “Dayfold Backup” folder."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            _ = try Backup.read(folder)
            pendingRestore = folder
        } catch {
            backupFailed = true
            backupMessage = error.localizedDescription
        }
    }

    private func restore(from folder: URL) {
        do {
            let state = try Backup.read(folder)
            if let directory = voice?.directory { Backup.restoreRecordings(from: folder, into: directory) }
            store.restore(state)
            backupFailed = false
            backupMessage = "Restored \(state.notes.count) notes and \(state.habits.count) habits from “\(folder.lastPathComponent)”."
        } catch {
            backupFailed = true
            backupMessage = "The backup couldn't be read: \(error.localizedDescription)"
        }
    }
}
