import SwiftUI

/// What ticks a task off: a circle, or a diamond for a milestone.
struct TaskMark: View {
    @Environment(PlannerStore.self) private var store
    let task: PlannerTask
    var color: Color = .appAccent
    var size: CGFloat = 18

    var body: some View {
        if task.isMilestone {
            Button(action: toggle) {
                MilestoneDiamond(isDone: task.isDone, color: color, size: size)
                    .frame(width: size, height: size)
                    .touchTarget(size < 16 ? 5 : 7)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? "Mark as not reached" : "Mark as reached")
        } else {
            CheckCircle(isDone: task.isDone, progress: task.subtaskProgress, color: color, size: size, action: toggle)
        }
    }

    private func toggle() {
        withAnimation(.snappy(duration: 0.3)) { store.toggleTask(task.id) }
    }
}

/// The diamond that stands for a milestone. Ticked once it is reached.
struct MilestoneDiamond: View {
    var isDone = false
    var color: Color = .appAccent
    var size: CGFloat = 18

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.12)
            .fill(color)
            .frame(width: size * 0.66, height: size * 0.66)
            .rotationEffect(.degrees(45))
            .overlay {
                if isDone {
                    Image(systemName: "checkmark").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
                }
            }
    }
}

/// What a project knows about a task: that it has begun, its days, how long it takes, its steps, and
/// what it waits for.
struct ProjectTaskChips: View {
    @Environment(PlannerStore.self) private var store
    let task: PlannerTask
    /// Off where the days stand at the end of the row.
    var showsDays = true

    var body: some View {
        let days = showsDays ? task.workDays : nil
        // Once the other task is finished there is nothing left to wait for.
        let before = store.predecessor(of: task).flatMap { $0.isDone ? nil : $0 }
        if task.isInProgress || days != nil || task.priority != .none || task.repeatRule != nil || task.estimate != nil
            || !task.subtasks.isEmpty || before != nil {
            FlowLayout(spacing: 5) {
                if task.isInProgress { Chip(text: "In progress", systemImage: "circle.lefthalf.filled", color: .orange) }
                if let days { Chip(text: DayText.days(days), systemImage: "calendar", color: task.isLate ? .red : .secondary) }
                if task.priority != .none { Chip(text: task.priority.label, systemImage: "flag.fill", color: task.priority.color) }
                if let rule = task.repeatRule { Chip(text: rule.shortLabel, systemImage: "repeat") }
                if let estimate = task.estimate { Chip(text: DayText.duration(minutes: estimate), systemImage: "hourglass") }
                if !task.subtasks.isEmpty {
                    Chip(text: "\(task.subtasks.filter(\.isDone).count)/\(task.subtasks.count)", systemImage: "checklist")
                }
                if let before {
                    Chip(text: "After: \(before.title)", systemImage: "arrow.turn.down.right", color: .primary)
                        .help("Waits for “\(before.title)”")
                }
            }
        }
    }
}

/// The line that takes the next task of a phase. Return adds it and stays, ready for another.
struct PhaseAddField: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let project: Project
    let phase: Project.Phase

    var body: some View {
        QuickEntryField(
            placeholder: "Add a task", forceKind: .task, folderID: store.folder(project.folderID)?.id,
            place: store.newPlace(in: project, phase: phase.id), isQuiet: true,
            // A project just made is ready for its first task.
            startsFocused: app.newProjectID == project.id && phase.id == project.phases.first?.id
        )
    }
}

/// Moves a task dropped here to a phase.
private struct PhaseDrop: ViewModifier {
    @Environment(PlannerStore.self) private var store
    let project: Project
    let phase: Project.Phase
    let cornerRadius: CGFloat
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(phase.color, lineWidth: 2) }
            }
            .debugFrame("phase-\(phase.id)")
            .dropDestination(for: String.self) { items, _ in
                let ids = items.compactMap(PlannerTask.id(dragged:))
                withAnimation(.smooth(duration: 0.3)) {
                    for id in ids { store.place(id, in: project.id, phase: phase.id) }
                }
                return !ids.isEmpty
            } isTargeted: { isTargeted = $0 }
    }
}

extension View {
    func phaseDrop(_ phase: Project.Phase, of project: Project, cornerRadius: CGFloat = 14) -> some View {
        modifier(PhaseDrop(project: project, phase: phase, cornerRadius: cornerRadius))
    }
}

extension PlannerTask {
    /// The task in something dragged, which says "task:" and its identifier. nil for an event.
    static func id(dragged payload: String) -> String? {
        payload.hasPrefix("task:") ? String(payload.dropFirst(5)) : nil
    }
}

/// What can be done with a whole project, from its page and by right-clicking it in the sidebar.
struct ProjectMenu: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let project: Project

    var body: some View {
        Button("Edit Project…") { app.edit(project) }
        if project.finishedAt == nil {
            Button("Mark as Finished") { store.finishProject(project.id) }
        } else {
            Button("Reopen Project") { store.reopenProject(project.id) }
        }
        Divider()
        Button("Delete Project", role: .destructive) { app.delete(project, from: store) }
    }
}

/// Right-click a task › Project: puts it in a phase of any project, or takes it out again.
struct TaskProjectMenu: View {
    @Environment(PlannerStore.self) private var store
    let task: PlannerTask

    var body: some View {
        let place = store.placement(of: task)
        if !store.openProjects.isEmpty || place != nil {
            Menu("Project") {
                ForEach(store.openProjects) { project in
                    Menu(project.name) {
                        ForEach(project.phases) { phase in
                            Toggle(phase.name, isOn: Binding(
                                get: { place?.project.id == project.id && place?.phase.id == phase.id },
                                set: { _ in store.place(task.id, in: project.id, phase: phase.id, announces: true) }
                            ))
                        }
                    }
                }
                if place != nil {
                    Divider()
                    Button("Remove from Project") { store.removeFromProject(task.id) }
                }
            }
            if place != nil, !task.isDone, !task.isMilestone {
                Toggle("In Progress", isOn: Binding(
                    get: { task.isInProgress },
                    set: { isOn in
                        guard var place = task.place else { return }
                        place.isStarted = isOn
                        store.setPlaces([task.id: place])
                    }
                ))
            }
        }
    }
}
