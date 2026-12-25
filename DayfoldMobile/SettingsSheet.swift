import SwiftUI
import UniformTypeIdentifiers

/// Settings on iPhone and iPad: the Mac's, without its Dock, menu bar, log-in and shortcut switches.
struct SettingsSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AccentChoice.defaultsKey) private var accent = AccentChoice.standard.rawValue
    @State private var inSpotlight = SpotlightIndex.isEnabled
    /// Demo runs never touch the system's search index.
    private let isDemo = CommandLine.arguments.contains("--demo")

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        page("Appearance") { AppearanceSettingsSections() }
                    } label: { Label("Appearance", systemImage: "paintpalette") }
                    NavigationLink {
                        page("Notifications") { NotificationSettingsSection() }
                    } label: { Label("Notifications", systemImage: "bell.badge") }
                    NavigationLink {
                        DataSettings()
                    } label: { Label("Backup", systemImage: "externaldrive") }
                }
                Section {
                    LabeledContent("Stored in") {
                        Text(store.mode == .apple ? "Apple Calendar and Reminders" : DeviceText.this.capitalizedFirst)
                    }
                    if store.mode == .apple {
                        Button("Switch to \(DeviceText.this.capitalizedFirst)") { store.useLocal() }
                    } else {
                        Button("Connect Apple Calendar and Reminders…") { Task { await store.connectApple() } }
                            .disabled(store.isConnecting)
                    }
                } header: {
                    Text("Events and tasks")
                } footer: {
                    Text("Switching doesn't delete anything. Each place keeps its own events and tasks; notes and habits always stay on \(DeviceText.this).")
                }
                // A menu keeps the colour it was made in.
                NotesSettingsSection().id(accent)
                Section {
                    Toggle("Show in Spotlight", isOn: $inSpotlight)
                        .onChange(of: inSpotlight) { _, wanted in
                            if !isDemo { SpotlightIndex.shared.setEnabled(wanted) }
                        }
                } header: {
                    Text("Spotlight")
                } footer: {
                    Text("Finds your tasks, events and notes when you search \(DeviceText.this). The index stays on it.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        Form(content: content)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DataSettings: View {
    @Environment(PlannerStore.self) private var store
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    /// The finished backup, in a temporary place until it has been put where it should go.
    @State private var backup: (folder: URL, summary: Backup.Summary)?
    @State private var showsSave = false
    @State private var showsOpen = false
    @State private var pendingRestore: URL?
    @State private var confirmSample = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                Button("Back Up Now…", action: backUp)
                Button("Restore from Backup…") { showsOpen = true }
                    .confirmationDialog(
                        "Replace what's stored on \(DeviceText.this) with this backup?",
                        isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
                        titleVisibility: .visible, presenting: pendingRestore
                    ) { folder in
                        Button("Replace", role: .destructive) { restore(from: folder) }
                    } message: { folder in
                        Text("Your current notes, habits and local events and tasks will be replaced by those in “\(folder.lastPathComponent)”. Apple Calendar and Reminders aren't affected.")
                    }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let message { Text(message).foregroundStyle(failed ? Color.red : Color.primary) }
                    Text("A backup is a folder with your notes as Markdown files, voice recordings, and everything else Dayfold stores on \(DeviceText.this). Events and tasks kept in Apple Calendar and Reminders aren't included; iCloud already looks after those.")
                    Text("You can also restore a backup made on your Mac, to bring its notes and habits here. Save it in iCloud Drive to reach it from \(DeviceText.this).")
                }
            }
            Section {
                Button("Load Sample Data…") { confirmSample = true }
                    .confirmationDialog("Replace what's stored on \(DeviceText.this) with sample data?", isPresented: $confirmSample, titleVisibility: .visible) {
                        Button("Replace", role: .destructive) { store.loadSampleData() }
                    } message: {
                        Text("Your current local events, tasks, notes and habits will be removed. Apple Calendar and Reminders aren't affected.")
                    }
            } footer: {
                Text("Replaces the events, tasks, notes and habits stored on \(DeviceText.this) with an example week.")
            }
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .fileMover(isPresented: $showsSave, file: backup?.folder) { result in
            switch result {
            case .success(let folder): say("Backed up \(backup?.summary.text ?? "") to “\(folder.lastPathComponent)”.")
            case .failure(let error): say("The backup couldn't be saved: \(error.localizedDescription)", failed: true)
            }
            discardTemporaryBackup()
        } onCancellation: {
            discardTemporaryBackup()
        }
        .fileImporter(isPresented: $showsOpen, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            do {
                _ = try reading(folder) { try Backup.read(folder) }
                pendingRestore = folder
            } catch {
                say(error.localizedDescription, failed: true)
            }
        }
    }

    private func say(_ text: String, failed: Bool = false) {
        message = text
        self.failed = failed
    }

    private func backUp() {
        do {
            let parent = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            backup = try Backup.write(store.savedState, recordings: voice?.directory, to: parent)
            showsSave = true
        } catch {
            say("The backup couldn't be written: \(error.localizedDescription)", failed: true)
        }
    }

    private func discardTemporaryBackup() {
        guard let folder = backup?.folder else { return }
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
        backup = nil
    }

    private func restore(from folder: URL) {
        do {
            let state = try reading(folder) {
                let state = try Backup.read(folder)
                if let directory = voice?.directory { Backup.restoreRecordings(from: folder, into: directory) }
                return state
            }
            store.restore(state)
            say("Restored \(state.notes.count) notes and \(state.habits.count) habits from “\(folder.lastPathComponent)”.")
        } catch {
            say("The backup couldn't be read: \(error.localizedDescription)", failed: true)
        }
    }

    /// Reads something chosen in the Files browser, which iOS lets the app into only while it says so.
    private func reading<Value>(_ url: URL, _ body: () throws -> Value) rethrows -> Value {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }
}

extension String {
    /// "This iPhone" from "this iPhone".
    fileprivate var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
