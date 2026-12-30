import SwiftUI

/// One project: how far it is, and its tasks as a list, a board of phases, or a roadmap over the days.
struct ProjectView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let project: Project

    var body: some View {
        let phases = store.outline(of: project)
        VStack(alignment: .leading, spacing: 0) {
            ProjectHeader(project: project, tasks: phases.flatMap(\.tasks))
                .padding(.horizontal, 28)
                .padding(.top, 28)
                .padding(.bottom, 18)
            switch app.projectLayout {
            case .list: ProjectList(project: project, phases: phases)
            case .board: ProjectBoard(project: project, phases: phases)
            case .roadmap: ProjectRoadmap(project: project, phases: phases)
            }
        }
        .animation(.smooth(duration: 0.25), value: app.projectLayout)
        .task(id: project) { store.recall(project) }
        .onDisappear { if app.newProjectID == project.id { app.newProjectID = nil } }
    }
}

/// How much is done, where the project's tasks go, when it should be finished and what is being worked on.
private struct ProjectHeader: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let project: Project
    let tasks: [PlannerTask]

    var body: some View {
        let done = tasks.filter(\.isDone).count
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                ProgressRing(fraction: tasks.isEmpty ? 0 : Double(done) / Double(tasks.count), size: 50, lineWidth: 5)
                if tasks.isEmpty {
                    Image(systemName: Project.symbol).foregroundStyle(.secondary)
                } else {
                    Text("\(done)/\(tasks.count)")
                        .font(.system(tasks.count > 99 ? .caption2 : .caption, design: .rounded, weight: .bold))
                        .monospacedDigit()
                }
            }
            .animation(.snappy(duration: 0.4), value: done)
            .help(tasks.isEmpty ? "No tasks yet" : "\(done) of \(tasks.count) tasks done")
            VStack(alignment: .leading, spacing: 5) {
                // Beside the side panel there may be no room for the switch next to the name.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        name.lineLimit(1)
                        Spacer(minLength: 12)
                        layoutPicker
                        menu
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            name.lineLimit(2)
                            Spacer(minLength: 0)
                            menu
                        }
                        layoutPicker
                    }
                }
                chips(allDone: !tasks.isEmpty && done == tasks.count)
            }
        }
    }

    private var name: some View { Text(project.name).font(.largeTitle.weight(.bold)) }

    private var layoutPicker: some View {
        @Bindable var app = app
        return Picker("View", selection: $app.projectLayout) {
            ForEach(ProjectLayout.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var menu: some View {
        Menu {
            ProjectMenu(project: project)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Edit, finish or delete this project")
        .accessibilityLabel("Project")
    }

    private func chips(allDone: Bool) -> some View {
        FlowLayout(spacing: 6) {
            if let folder = store.folder(project.folderID) {
                Chip(text: folder.name, systemImage: "folder", color: folder.color)
            }
            if let finished = project.finishedAt {
                Chip(text: "Finished \(DayText.short(finished))", systemImage: "checkmark.circle", color: .green)
            } else {
                if let finish = project.finish, let left = project.countdown() {
                    // With everything ticked off it no longer matters how long is left. Not in the accent
                    // colour: that can be red, which here means late.
                    Chip(
                        text: "Finish by \(DayText.short(finish))" + (allDone ? "" : " · \(left)"), systemImage: "flag.checkered",
                        color: finish < Date().startOfDay && !allDone ? .red : .secondary
                    )
                }
                if allDone { Chip(text: "All done", systemImage: "checkmark.circle", color: .green) }
            }
            let started = tasks.filter(\.isInProgress).count
            if started > 0 { Chip(text: "\(started) in progress", systemImage: "circle.lefthalf.filled", color: .orange) }
        }
    }
}

/// The project's tasks as rows, phase by phase.
private struct ProjectList: View {
    let project: Project
    let phases: [PhaseOutline]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(phases) { outline in
                    VStack(alignment: .leading, spacing: 4) {
                        heading(outline)
                        ForEach(outline.tasks) { ProjectTaskRow(task: $0, color: outline.phase.color) }
                        PhaseAddField(project: project, phase: outline.phase).padding(.leading, 4)
                    }
                    .padding(.vertical, 6)
                    .phaseDrop(outline.phase, of: project, cornerRadius: 10)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.smooth(duration: 0.3), value: phases)
        }
        .followsSelectedTask()
    }

    private func heading(_ outline: PhaseOutline) -> some View {
        HStack(spacing: 7) {
            Circle().fill(outline.phase.color).frame(width: 9, height: 9)
            Text(outline.phase.name).font(.headline).lineLimit(1)
            if !outline.tasks.isEmpty {
                Text("\(outline.done) of \(outline.tasks.count) done").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            if let days = outline.days {
                Text(DayText.days(days)).font(.subheadline).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
    }
}

private struct ProjectTaskRow: View {
    @Environment(AppState.self) private var app
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable
    let task: PlannerTask
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TaskMark(task: task, color: color).padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                StrikeText(text: task.title, isStruck: task.isDone)
                    .fontWeight(task.isMilestone ? .semibold : .regular)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !task.isDone, density.showsDetails { ProjectTaskChips(task: task, showsDays: false) }
            }
            Spacer(minLength: 4)
            if let days = task.workDays {
                Text(DayText.days(days)).font(.caption).foregroundStyle(task.isLate ? Color.red : .secondary)
            }
        }
        .padding(.vertical, density.rowPadding)
        .padding(.horizontal, 10)
        .opacity(task.isDone ? 0.7 : 1)
        .rowHighlight(isSelected: app.selectedTaskID == task.id)
        .modifier(ProjectTaskActions(task: task))
    }
}

/// What a project's task does wherever it is shown: a click opens it beside the page, it can be dragged
/// and right-clicked, and the arrow keys find it.
struct ProjectTaskActions: ViewModifier {
    @Environment(AppState.self) private var app
    let task: PlannerTask

    func body(content: Content) -> some View {
        content
            .onTapGesture { app.selectedTaskID = app.selectedTaskID == task.id ? nil : task.id }
            .draggable("task:\(task.id)")
            .contextMenu { TaskRowMenu(task: task) }
            .id(task.id)
            .preference(key: TaskOrderKey.self, value: [task.id])
            .debugFrame(task.id)
    }
}
