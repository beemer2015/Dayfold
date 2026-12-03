import Foundation

/// A backup is an ordinary folder you can open in Finder:
/// `planner.json` holds everything Dayfold stores itself (and is what Restore reads),
/// `Notes/` has each note as a Markdown file for reading elsewhere, and
/// `Recordings/` has the audio of voice notes.
enum Backup {
    struct Summary: Equatable {
        var notes = 0, habits = 0, tasks = 0, events = 0, recordings = 0

        var text: String {
            var parts = ["\(notes) notes", "\(habits) habits", "\(tasks) tasks", "\(events) events"]
            if recordings > 0 { parts.append("\(recordings) recordings") }
            return parts.joined(separator: ", ")
        }
    }

    enum Problem: LocalizedError {
        case notABackup

        var errorDescription: String? { "That folder isn't a Dayfold backup: it has no planner.json file." }
    }

    static let stateFileName = "planner.json"

    static func folderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "Dayfold Backup \(formatter.string(from: date))"
    }

    /// Writes a new backup folder inside `parent` and returns where it is and what went into it.
    static func write(_ state: SavedState, recordings: URL?, to parent: URL, now: Date = Date()) throws -> (folder: URL, summary: Summary) {
        let files = FileManager.default
        var folder = parent.appendingPathComponent(folderName(for: now), isDirectory: true)
        var attempt = 2
        while files.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent("\(folderName(for: now)) (\(attempt))", isDirectory: true)
            attempt += 1
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: folder.appendingPathComponent(stateFileName), options: .atomic)

        var summary = Summary(
            notes: state.notes.count, habits: state.habits.count, tasks: state.local.tasks.count, events: state.local.events.count
        )
        if !state.notes.isEmpty {
            let notesFolder = folder.appendingPathComponent("Notes", isDirectory: true)
            try files.createDirectory(at: notesFolder, withIntermediateDirectories: true)
            var taken: Set<String> = []
            for note in state.notes {
                let name = markdownFileName(for: note.title, taken: &taken)
                try Data(markdown(for: note).utf8).write(to: notesFolder.appendingPathComponent(name), options: .atomic)
            }
        }
        let names = Set(state.notes.flatMap { ($0.recordings ?? []).map(\.fileName) }).filter(isSafeFileName)
        if let recordings, !names.isEmpty {
            let audioFolder = folder.appendingPathComponent("Recordings", isDirectory: true)
            try files.createDirectory(at: audioFolder, withIntermediateDirectories: true)
            for name in names.sorted() where files.fileExists(atPath: recordings.appendingPathComponent(name).path) {
                try files.copyItem(at: recordings.appendingPathComponent(name), to: audioFolder.appendingPathComponent(name))
                summary.recordings += 1
            }
        }
        return (folder, summary)
    }

    /// Reads the planner file out of a backup folder.
    static func read(_ folder: URL) throws -> SavedState {
        let file = folder.appendingPathComponent(stateFileName)
        guard FileManager.default.fileExists(atPath: file.path) else { throw Problem.notABackup }
        return try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: file))
    }

    /// Copies a backup's audio into the recordings folder, leaving alone any file already there.
    @discardableResult
    static func restoreRecordings(from folder: URL, into recordings: URL) -> Int {
        let files = FileManager.default
        let source = folder.appendingPathComponent("Recordings", isDirectory: true)
        guard let names = try? files.contentsOfDirectory(atPath: source.path) else { return 0 }
        try? files.createDirectory(at: recordings, withIntermediateDirectories: true)
        var copied = 0
        for name in names where isSafeFileName(name) && !files.fileExists(atPath: recordings.appendingPathComponent(name).path) {
            if (try? files.copyItem(at: source.appendingPathComponent(name), to: recordings.appendingPathComponent(name))) != nil { copied += 1 }
        }
        return copied
    }

    static func markdown(for note: Note) -> String {
        let body = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return "# \(note.title)\n" + (body.isEmpty ? "" : "\n\(body)\n")
    }

    /// A file name for a note: its title without characters Finder dislikes, numbered if two notes share a title.
    static func markdownFileName(for title: String, taken: inout Set<String>) -> String {
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t").union(.controlCharacters)).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        let base = String((cleaned.isEmpty ? "Untitled note" : cleaned).prefix(80))
        var name = base
        var attempt = 2
        while taken.contains(name.lowercased()) {
            name = "\(base) \(attempt)"
            attempt += 1
        }
        taken.insert(name.lowercased())
        return name + ".md"
    }

    private static func isSafeFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.hasPrefix(".")
    }
}
