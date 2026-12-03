import Foundation
import FoundationModels

/// The main-actor side of the tools: reads a snapshot of the store and collects
/// proposals. Tools hold a reference to it and hop to the main actor with `await`.
@MainActor
final class AssistantToolbox {
    let store: PlannerStore
    /// The message being answered, used to double-check times the model extracts from it.
    var userText: String?
    /// Called on the main actor each time a change tool produces a proposal.
    var onProposal: (AssistantProposal) -> Void = { _ in }
    /// Called with a short status ("Checking your calendar…") when a tool starts.
    var onActivity: (String) -> Void = { _ in }
    /// Overridable so tests and debug scenes can pin the clock.
    var now: () -> Date = { Date() }

    init(store: PlannerStore) { self.store = store }

    func agenda(startDate: String, days: Int) -> String {
        onActivity("Checking your calendar…")
        let today = now()
        let start = AssistantDates.day(startDate, now: today) ?? today.startOfDay
        store.ensureEventsLoaded(around: start)
        return AssistantSummaries.agenda(from: start, days: days, snapshot: store.assistantSnapshot, now: today)
    }

    func tasks(filter: String) -> String {
        onActivity("Looking at your tasks…")
        let chosen = AssistantSummaries.TaskFilter(rawValue: filter.lowercased()) ?? .all
        return AssistantSummaries.tasks(chosen, snapshot: store.assistantSnapshot, now: now())
    }

    func habits() -> String {
        onActivity("Checking your habits…")
        return AssistantSummaries.habits(snapshot: store.assistantSnapshot, now: now())
    }

    func notes(query: String) -> String {
        onActivity("Searching your notes…")
        return AssistantSummaries.notes(matching: query, snapshot: store.assistantSnapshot)
    }

    func propose(_ outcome: ProposalBuilder.Outcome) -> String {
        if case .proposal(let proposal) = outcome { onProposal(proposal) }
        return ProposalBuilder.modelReply(outcome)
    }
}

// Each tool is a thin shell: decode arguments, hop to the main actor, return text. None of them throw,
// because a thrown error ends the whole reply with LanguageModelSession.ToolCallError.

struct AgendaTool: Tool {
    let name = "getAgenda"
    let description = "Gets the user's events and tasks for one or more days."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "First day: today, tomorrow, a weekday name, or YYYY-MM-DD")
        var startDate: String
        @Guide(description: "How many days, 1 for a single day, 7 for a week", .range(1...14))
        var days: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await box.agenda(startDate: arguments.startDate, days: arguments.days)
    }
}

struct ListTasksTool: Tool {
    let name = "listTasks"
    let description = "Lists the user's open tasks."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "Which tasks to list", .anyOf(["overdue", "today", "upcoming", "undated", "all"]))
        var filter: String
    }

    func call(arguments: Arguments) async throws -> String {
        await box.tasks(filter: arguments.filter)
    }
}

struct HabitsTool: Tool {
    let name = "getHabits"
    let description = "Gets the user's habits, whether each is done today, and its streak."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "Always the word today", .anyOf(["today"]))
        var day: String
    }

    func call(arguments: Arguments) async throws -> String {
        await box.habits()
    }
}

struct SearchNotesTool: Tool {
    let name = "searchNotes"
    let description = "Searches the text of the user's notes (not tasks) for a word or phrase."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "One or two words to look for")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        await box.notes(query: arguments.query)
    }
}

struct ProposeTaskTool: Tool {
    let name = "proposeNewTask"
    let description = "Proposes adding a task or reminder: something to do. The user must confirm before it is saved."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "Short task title")
        var title: String
        @Guide(description: "Due date, if any: today, tomorrow, a weekday name, or YYYY-MM-DD")
        var dueDate: String?
        @Guide(description: "Due time HH:MM, 24-hour, if any")
        var dueTime: String?
        @Guide(description: "Priority, if the user gave one", .anyOf(["none", "low", "medium", "high"]))
        var priority: String?
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            box.propose(ProposalBuilder.createTask(
                title: arguments.title, dueDate: arguments.dueDate, dueTime: arguments.dueTime, priority: arguments.priority, folder: nil,
                userText: box.userText, snapshot: box.store.assistantSnapshot, now: box.now()
            ))
        }
    }
}

struct ProposeEventTool: Tool {
    let name = "proposeNewEvent"
    let description = "Proposes adding a calendar event with a start time, such as a meeting, appointment or lunch. The user must confirm before it is saved."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "Event title")
        var title: String
        @Guide(description: "Date: today, tomorrow, a weekday name, or YYYY-MM-DD")
        var date: String
        @Guide(description: "Start time HH:MM, 24-hour. Leave out for an all-day event")
        var startTime: String?
        @Guide(description: "Length in minutes, default 60")
        var durationMinutes: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            box.propose(ProposalBuilder.createEvent(
                title: arguments.title, date: arguments.date, startTime: arguments.startTime,
                durationMinutes: arguments.durationMinutes, location: nil,
                userText: box.userText, snapshot: box.store.assistantSnapshot, now: box.now()
            ))
        }
    }
}

struct ProposeRescheduleTool: Tool {
    let name = "proposeReschedule"
    let description = "Proposes moving tasks to a new due date. The user must confirm."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "Titles of the tasks to move, or the single word overdue for every overdue task")
        var tasks: [String]
        @Guide(description: "New due date: today, tomorrow, a weekday name, or YYYY-MM-DD")
        var newDate: String
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            box.propose(ProposalBuilder.reschedule(
                tasks: arguments.tasks, to: arguments.newDate,
                userText: box.userText, snapshot: box.store.assistantSnapshot, now: box.now()
            ))
        }
    }
}

struct ProposeCompleteTool: Tool {
    let name = "proposeComplete"
    let description = "Proposes marking tasks as done. The user must confirm."
    let box: AssistantToolbox

    @Generable
    struct Arguments {
        @Guide(description: "Titles of the tasks to mark as done")
        var tasks: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            box.propose(ProposalBuilder.complete(
                tasks: arguments.tasks, snapshot: box.store.assistantSnapshot, now: box.now()
            ))
        }
    }
}

enum AssistantToolset {
    @MainActor
    static func all(_ box: AssistantToolbox) -> [any Tool] {
        [
            AgendaTool(box: box), ListTasksTool(box: box), HabitsTool(box: box), SearchNotesTool(box: box),
            ProposeTaskTool(box: box), ProposeEventTool(box: box), ProposeRescheduleTool(box: box), ProposeCompleteTool(box: box),
        ]
    }
}
