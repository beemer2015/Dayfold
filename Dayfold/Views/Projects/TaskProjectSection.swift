import SwiftUI

/// A task's place in a project, in the panel beside the list. Not there until a project has been made.
struct TaskProjectSection: View {
    @Environment(PlannerStore.self) private var store
    @Binding var task: PlannerTask

    var body: some View {
        let project = store.project(task.place?.projectID)
        // A finished project is offered only for a task that is in it.
        let choices = store.projects.filter { $0.finishedAt == nil || $0.id == project?.id }
        if !choices.isEmpty {
            Section("Project") {
                Picker("Project", selection: projectBinding) {
                    Text("None").tag(UUID?.none)
                    Divider()
                    ForEach(choices) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                if let project, task.place != nil { details(project) }
            }
        }
    }

    @ViewBuilder
    private func details(_ project: Project) -> some View {
        Picker("Phase", selection: Binding(
            get: { project.phase(of: task)?.id },
            set: { if let id = $0 { task.place = store.newPlace(in: project, phase: id, from: task.place) } }
        )) {
            ForEach(project.phases) { Text($0.name).tag(UUID?.some($0.id)) }
        }
        if !task.isDone, !task.isMilestone {
            Toggle("In progress", isOn: place(\.isStarted, else: false))
        }
        if task.canHaveStartDay, let due = task.due {
            Toggle("Start day", isOn: Binding(
                get: { task.place?.start != nil },
                // To begin with the day before it is due, or today if that is later.
                set: { task.place?.start = $0 ? max(min(Date().startOfDay, due.startOfDay), due.startOfDay.addingDays(-1)) : nil }
            ))
            .help("The day work on it begins. It then runs to the day it is due.")
            if let start = task.place?.start {
                DatePicker("Starts", selection: Binding(
                    get: { min(start, due.startOfDay) }, set: { task.place?.start = $0.startOfDay }
                ), in: ...due.startOfDay, displayedComponents: .date)
            }
        }
        let others = Project.possiblePredecessors(of: task, among: store.outline(of: project).flatMap(\.tasks))
        let before = store.predecessor(of: task)
        Picker("After", selection: Binding(get: { before?.id }, set: { task.place?.after = $0 })) {
            Text("None").tag(String?.none)
            Divider()
            ForEach(others.filter { !$0.isDone || $0.id == before?.id }) { Text($0.title).tag(String?.some($0.id)) }
        }
        .help("The task that has to be finished before this one")
        Toggle("Milestone", isOn: place(\.isMilestone, else: false))
            .help("A point to reach, such as “Quotes agreed”. It has one day and shows as a diamond.")
    }

    private var projectBinding: Binding<UUID?> {
        Binding(
            get: { store.project(task.place?.projectID)?.id },
            set: { id in
                guard let project = store.project(id), let phase = store.currentPhase(of: project) else { task.place = nil; return }
                if task.place?.projectID != project.id { task.place = store.newPlace(in: project, phase: phase.id, from: task.place) }
            }
        )
    }

    private func place<Value>(_ path: WritableKeyPath<ProjectPlace, Value>, else missing: Value) -> Binding<Value> {
        Binding(get: { task.place?[keyPath: path] ?? missing }, set: { task.place?[keyPath: path] = $0 })
    }
}
