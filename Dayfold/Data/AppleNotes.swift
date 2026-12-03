import AppKit

/// One note as the Notes app lists it, before its text has been fetched.
struct AppleNoteSummary: Identifiable, Hashable {
    let id: String
    var title: String
    var folder: String
    var modified: Date?
    /// Locked notes have no readable text until they are unlocked in Notes.
    var isLocked: Bool
}

/// Reads notes out of Apple's Notes app. Apple gives apps no direct way into Notes the way it does
/// for Calendar and Reminders, so this asks the Notes app itself, by Apple event. macOS shows a
/// permission prompt the first time. It is a one-way copy: nothing is ever written back to Notes.
@MainActor
enum AppleNotes {
    enum Problem: LocalizedError {
        case notAllowed
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notAllowed:
                "Dayfold isn't allowed to read Notes. You can allow it in System Settings › Privacy & Security › Automation, under Dayfold."
            case .failed(let message):
                "Notes couldn't be read: \(message)"
            }
        }
    }

    /// Every note in every folder and account, newest first. Notes in Recently Deleted are left out.
    static func list() throws -> [AppleNoteSummary] {
        let result = try run("""
        tell application "Notes"
            set out to {}
            repeat with f in folders
                set end of out to {name of f, id of notes of f, name of notes of f, modification date of notes of f, password protected of notes of f}
            end repeat
            return out
        end tell
        """)
        var seen: Set<String> = []
        var notes: [AppleNoteSummary] = []
        for folderIndex in stride(from: 1, through: result.numberOfItems, by: 1) {
            guard let row = result.atIndex(folderIndex), row.numberOfItems >= 5 else { continue }
            let folder = row.atIndex(1)?.stringValue ?? ""
            guard folder != "Recently Deleted", let ids = row.atIndex(2), let names = row.atIndex(3) else { continue }
            let dates = row.atIndex(4), locks = row.atIndex(5)
            for noteIndex in stride(from: 1, through: ids.numberOfItems, by: 1) {
                guard let id = ids.atIndex(noteIndex)?.stringValue, seen.insert(id).inserted else { continue }
                let title = names.atIndex(noteIndex)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                notes.append(AppleNoteSummary(
                    id: id, title: title.isEmpty ? "Untitled note" : title, folder: folder,
                    modified: dates?.atIndex(noteIndex)?.dateValue, isLocked: locks?.atIndex(noteIndex)?.booleanValue ?? false
                ))
            }
        }
        return notes.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
    }

    /// The note's text as the HTML Notes produces. See `NotesHTML` for turning it into rich text.
    static func html(of id: String) throws -> String {
        let quoted = id.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return try run("tell application \"Notes\" to get body of note id \"\(quoted)\"").stringValue ?? ""
    }

    private static func run(_ source: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else { throw Problem.failed("the request couldn't be prepared.") }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            // -1743: the person said no at the prompt, or switched it off in System Settings.
            if code == -1743 { throw Problem.notAllowed }
            throw Problem.failed(error[NSAppleScript.errorMessage] as? String ?? "error \(code).")
        }
        return result
    }
}
