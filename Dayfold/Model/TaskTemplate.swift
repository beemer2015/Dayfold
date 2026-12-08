import Foundation

/// A reusable set of tasks: a packing list, the steps of a weekly routine, everything a new project
/// needs. Using one makes fresh copies of its tasks, steps and all.
struct TaskTemplate: Identifiable, Codable, Hashable {
    struct Item: Identifiable, Codable, Hashable {
        var id = UUID()
        var title: String
        /// The steps inside the task, in order.
        var steps: [String] = []
        var priority: Priority = .none
        var estimate: Int?
        var tags: [String] = []
        var notes = ""
    }

    var id = UUID()
    var name: String
    var items: [Item] = []

    /// How many steps the tasks hold between them.
    var stepCount: Int { items.reduce(0) { $0 + $1.steps.count } }

    /// "6 tasks" or "6 tasks, 14 steps".
    var summary: String {
        let tasks = "\(items.count) \(items.count == 1 ? "task" : "tasks")"
        guard stepCount > 0 else { return tasks }
        return "\(tasks), \(stepCount) \(stepCount == 1 ? "step" : "steps")"
    }

    // MARK: Making tasks

    /// Fresh tasks for a folder, all due on `due` (or undated).
    func tasks(folderID: String, due: Date?, calendar: Calendar = .current) -> [PlannerTask] {
        items.compactMap { item in
            let title = item.title.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return nil }
            var task = PlannerTask(title: title, folderID: folderID)
            task.notes = item.notes
            task.due = due.map { calendar.startOfDay(for: $0) }
            task.priority = item.priority
            task.estimate = item.estimate
            task.tags = item.tags
            task.subtasks = item.steps.map { Subtask(title: $0) }
            return task
        }
    }

    /// A template that would recreate these tasks. Dates, ticks and repeats are left behind: a template
    /// is the list itself, not one occasion of it.
    static func from(_ tasks: [PlannerTask], name: String) -> TaskTemplate {
        TaskTemplate(name: name, items: tasks.map { task in
            Item(
                title: task.title, steps: task.subtasks.map(\.title), priority: task.priority,
                estimate: task.estimate, tags: task.tags, notes: task.notes
            )
        })
    }

    // MARK: Outline

    /// The template as plain text: a task on each line, its steps beneath it behind a dash.
    var outline: String {
        items.map { item in
            ([item.title] + item.steps.map { "- \($0)" }).joined(separator: "\n")
        }.joined(separator: "\n")
    }

    /// Reads an outline back. A line that starts with a dash, a bullet or an indent is a step of the task
    /// above it; any other line starts a new task. The outline shows only titles and steps, so a task
    /// keeps its priority, estimate, tags and notes when its title is unchanged, or failing that when it
    /// is still in the same place in the list (a title being retyped).
    static func items(fromOutline text: String, keeping old: [Item] = []) -> [Item] {
        var parsed: [(title: String, steps: [String])] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let hasMarker = trimmed.first.map { "-•*–".contains($0) } ?? false
            let isIndented = line.first == " " || line.first == "\t"
            let body = (hasMarker ? String(trimmed.dropFirst()) : trimmed).trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            if hasMarker || isIndented, !parsed.isEmpty {
                parsed[parsed.count - 1].steps.append(body)
            } else {
                parsed.append((body, []))
            }
        }

        var used = Set<UUID>()
        var kept = [Item?](repeating: nil, count: parsed.count)
        for (index, entry) in parsed.enumerated() {
            if let match = old.first(where: { $0.title == entry.title && !used.contains($0.id) }) {
                kept[index] = match
                used.insert(match.id)
            }
        }
        for index in parsed.indices where kept[index] == nil && index < old.count && !used.contains(old[index].id) {
            kept[index] = old[index]
            used.insert(old[index].id)
        }
        return parsed.enumerated().map { index, entry in
            var item = kept[index] ?? Item(title: entry.title)
            item.title = entry.title
            item.steps = entry.steps
            return item
        }
    }
}
