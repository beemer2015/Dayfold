import SwiftUI

/// Where the import sheet gets notes from: the real Notes app, or a made-up set in `--demo` runs
/// so the sheet can be tried without touching anyone's notes.
struct AppleNotesSource {
    var list: @MainActor () throws -> [AppleNoteSummary]
    var html: @MainActor (String) throws -> String

    static let live = AppleNotesSource(list: { try AppleNotes.list() }, html: { try AppleNotes.html(of: $0) })

    static var current: AppleNotesSource {
        CommandLine.arguments.contains("--demo") ? .sample : .live
    }

    static let sample = AppleNotesSource(
        list: {
            let now = Date()
            return [
                AppleNoteSummary(id: "sample-1", title: "Packing list", folder: "Notes", modified: now.addingTimeInterval(-3_600), isLocked: false),
                AppleNoteSummary(id: "sample-2", title: "Books to read", folder: "Notes", modified: now.addingTimeInterval(-86_400), isLocked: false),
                AppleNoteSummary(id: "sample-3", title: "Wi-Fi details", folder: "Home", modified: now.addingTimeInterval(-200_000), isLocked: true),
                AppleNoteSummary(id: "sample-4", title: "Garden plan", folder: "Home", modified: now.addingTimeInterval(-400_000), isLocked: false),
            ]
        },
        html: { id in
            switch id {
            case "sample-1": "<div><h1>Packing list</h1></div><div>For the <b>long weekend</b>:</div><ul><li>Passport</li><li>Chargers</li><li>Rain jacket</li></ul>"
            case "sample-2": "<div>Books to read</div><div><br></div><ol><li><i>The Overstory</i></li><li>Piranesi</li></ol>"
            default: "<div>Garden plan</div><div>Tomatoes along the <u>south</u> fence. See <a href=\"https://example.com\">the guide</a>.</div>"
            }
        }
    )
}

/// Copies chosen notes in from Apple Notes. One way only: nothing in Notes is changed.
struct AppleNotesImportSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var source = AppleNotesSource.current

    private enum Phase: Equatable {
        case intro, loading, choosing
        case importing(done: Int, total: Int)
        case finished(imported: Int, failed: Int)
        case failed(String)
    }

    @State private var phase = Phase.intro
    @State private var notes: [AppleNoteSummary] = []
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "note.text.badge.plus").font(.title2).foregroundStyle(.tint)
                Text("Import from Apple Notes").font(.title3.weight(.semibold))
            }
            .padding(20)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer.padding(16)
        }
        .frame(width: 520, height: 520)
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .intro:
            VStack(alignment: .leading, spacing: 12) {
                point("hand.raised", "macOS will ask whether Dayfold may control Notes. That is how the notes are read.")
                point("arrow.down.doc", "You choose which notes to copy. They become Dayfold notes, with headings, lists, bold, italic and links kept.")
                point("arrow.triangle.2.circlepath", "It is a copy, not a sync. Nothing in Notes is changed, and later edits there don't come across.")
                point("photo", "Pictures, drawings and other attachments are not copied. Locked notes are skipped.")
                Spacer()
            }
            .padding(20)
        case .loading:
            ProgressView("Asking Notes for your notes…")
        case .choosing:
            chooser
        case .importing(let done, let total):
            ProgressView("Copying \(min(done + 1, total)) of \(total)…", value: Double(done), total: Double(max(total, 1)))
                .padding(40)
        case .finished(let imported, let failed):
            ContentUnavailableView {
                Label(imported == 1 ? "1 note copied" : "\(imported) notes copied", systemImage: "checkmark.circle")
            } description: {
                Text(failed == 0 ? "You'll find them in Notes." : "\(failed) couldn't be read and were skipped.")
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't read Notes", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            }
        }
    }

    private var chooser: some View {
        let imported = store.importedAppleNoteIDs
        let folders = Dictionary(grouping: notes, by: \.folder).sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
        return VStack(spacing: 0) {
            HStack {
                Text(notes.isEmpty ? "No notes found" : "\(selected.count) of \(selectable(imported).count) selected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Select All") { selected = Set(selectable(imported).map(\.id)) }
                Button("Select None") { selected = [] }
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            List {
                ForEach(folders, id: \.key) { folder, items in
                    Section(folder.isEmpty ? "Notes" : folder) {
                        ForEach(items) { note in
                            row(note, alreadyImported: imported.contains(note.id))
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func row(_ note: AppleNoteSummary, alreadyImported: Bool) -> some View {
        let unavailable = note.isLocked || alreadyImported
        return Toggle(isOn: Binding(
            get: { selected.contains(note.id) },
            set: { isOn in if isOn { selected.insert(note.id) } else { selected.remove(note.id) } }
        )) {
            HStack {
                Text(note.title).lineLimit(1)
                Spacer()
                if note.isLocked {
                    Label("Locked", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                } else if alreadyImported {
                    Text("Already copied").font(.caption).foregroundStyle(.secondary)
                } else if let modified = note.modified {
                    Text(modified.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(unavailable)
    }

    @ViewBuilder
    private var footer: some View {
        HStack {
            Spacer()
            switch phase {
            case .intro:
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Continue") { Task { await load() } }
                    .keyboardShortcut(.defaultAction)
            case .choosing:
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(selected.count == 1 ? "Copy 1 Note" : "Copy \(selected.count) Notes") { Task { await importSelected() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            case .loading, .importing:
                Button("Cancel") { dismiss() }.disabled(true)
            case .finished, .failed:
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 22)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectable(_ imported: Set<String>) -> [AppleNoteSummary] {
        notes.filter { !$0.isLocked && !imported.contains($0.id) }
    }

    private func load() async {
        phase = .loading
        // Asking Notes holds up the window until it answers, so let the spinner appear first.
        try? await Task.sleep(for: .milliseconds(150))
        do {
            notes = try source.list()
            selected = []
            phase = .choosing
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func importSelected() async {
        let chosen = notes.filter { selected.contains($0.id) }
        var imported = 0, failed = 0
        for (index, note) in chosen.enumerated() {
            phase = .importing(done: index, total: chosen.count)
            // One note per turn of the run loop, so the progress bar moves.
            try? await Task.sleep(for: .milliseconds(20))
            do {
                let html = try source.html(note.id)
                if store.importAppleNote(note, html: html) != nil { imported += 1 }
            } catch {
                failed += 1
            }
        }
        phase = .finished(imported: imported, failed: failed)
    }
}
