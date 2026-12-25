import AppIntents

/// Actions for the Shortcuts app and Siri. They run inside Dayfold, on the same store the window uses.
@MainActor
enum IntentContext {
    static var store: PlannerStore?
}

enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case notReady, nothingToAdd

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "Dayfold isn't ready yet. Open it and try again."
        case .nothingToAdd: "There was nothing to add."
        }
    }
}

struct AddToDayfoldIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Dayfold"
    static let description = IntentDescription(
        "Adds a task or an event from a line of plain English, such as “Call the bank tomorrow 3pm” or “Lunch with Maya fri 12:30 for 1h”."
    )

    @Parameter(title: "What to add", requestValueDialog: "What should I add?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to Dayfold") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let store = IntentContext.store else { throw IntentProblem.notReady }
        let entry = QuickParser().parse(text)
        guard store.add(entry) != nil else { throw IntentProblem.nothingToAdd }
        store.flush()
        return .result(dialog: "Added \(entry.kind.label.lowercased()): \(entry.title)")
    }
}

struct AddNoteToDayfoldIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Note to Dayfold"
    static let description = IntentDescription("Creates a note in Dayfold with a title and, optionally, some text.")

    @Parameter(title: "Title", requestValueDialog: "What's the note called?")
    var noteTitle: String

    @Parameter(title: "Text")
    var text: String?

    static var parameterSummary: some ParameterSummary { Summary("Add note \(\.$noteTitle) to Dayfold") { \.$text } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let store = IntentContext.store else { throw IntentProblem.notReady }
        let title = noteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw IntentProblem.nothingToAdd }
        let note = store.addNote(title: title)
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.updateNote(note.id) { $0.append(plainText: text) }
        }
        store.flush()
        return .result(dialog: "Added note: \(title)")
    }
}

struct TodayInDayfoldIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Today from Dayfold"
    static let description = IntentDescription("Says what is on today: events, tasks still open, and habits.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // Siri may have opened Dayfold just for this, and "no tasks left" must not mean "not loaded yet".
        guard let store = IntentContext.store, await store.finishLoading() else { throw IntentProblem.notReady }
        let summary = TodaySummary.text(store: store, now: Date())
        return .result(value: summary, dialog: "\(summary)")
    }
}

/// A spoken-style summary of the day, shared by the Shortcuts action and anything else that needs one line.
@MainActor
enum TodaySummary {
    static func text(store: PlannerStore, now: Date) -> String {
        let events = store.events(on: now)
        let open = store.tasks(on: now).filter { !$0.isDone }
        let overdue = store.overdueTasks
        var parts: [String] = []
        parts.append(events.isEmpty ? "No events today" : events.count == 1 ? "1 event today" : "\(events.count) events today")
        if let next = events.first(where: { !$0.isAllDay && $0.start > now }) {
            parts.append("next is \(next.title) at \(DayText.time(next.start))")
        }
        parts.append(open.isEmpty ? "no tasks left" : open.count == 1 ? "1 task left" : "\(open.count) tasks left")
        if !overdue.isEmpty { parts.append("\(overdue.count) overdue") }
        if !store.habits.isEmpty {
            parts.append("\(store.habits.filter { $0.isDone(on: now) }.count) of \(store.habits.count) habits done")
        }
        return parts.joined(separator: ", ") + "."
    }
}

struct DayfoldShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddToDayfoldIntent(),
            phrases: ["Add to \(.applicationName)", "Add a task to \(.applicationName)", "New \(.applicationName) task"],
            shortTitle: "Add to Dayfold", systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: TodayInDayfoldIntent(),
            phrases: ["What's on today in \(.applicationName)", "Today in \(.applicationName)"],
            shortTitle: "Today", systemImageName: "sun.max"
        )
        AppShortcut(
            intent: AddNoteToDayfoldIntent(),
            phrases: ["Add a note to \(.applicationName)", "New \(.applicationName) note"],
            shortTitle: "Add Note", systemImageName: "square.and.pencil"
        )
    }
}
