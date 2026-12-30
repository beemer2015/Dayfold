import SwiftUI

/// The projects in the sidebar, each with a ring for how far it is and the number of tasks still open.
/// Drop a task on one to add it. Finished ones are kept under a line of their own.
struct SidebarProjects: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var showsFinished = false

    var body: some View {
        let finished = store.finishedProjects
        Section {
            ForEach(store.openProjects) { project in
                let tasks = store.tasks(in: project)
                let done = tasks.filter(\.isDone).count
                Label {
                    // On the text: after the tag it would stop the list from marking the chosen row.
                    Text(project.name).debugFrame("project-\(project.id)")
                } icon: {
                    ProgressRing(fraction: tasks.isEmpty ? 0 : Double(done) / Double(tasks.count), size: 14, lineWidth: 2.5)
                }
                .badge(tasks.count - done)
                .tag(SidebarItem.project(project.id))
                .dropDestination(for: String.self) { items, _ in
                    let ids = items.compactMap(PlannerTask.id(dragged:))
                    for id in ids { store.place(id, in: project.id, announces: true) }
                    return !ids.isEmpty
                }
                .contextMenu { ProjectMenu(project: project) }
            }
            if !finished.isEmpty {
                // Not a disclosure group: one of those would push every row of the sidebar to the right.
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { showsFinished.toggle() }
                } label: {
                    Label {
                        Text("Finished")
                    } icon: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(showsFinished ? 90 : 0))
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .badge(finished.count)
                .accessibilityValue(showsFinished ? "Shown" : "Hidden")
                if showsFinished {
                    ForEach(finished) { project in
                        Label(project.name, systemImage: "checkmark.circle")
                            .tag(SidebarItem.project(project.id))
                            .contextMenu { ProjectMenu(project: project) }
                    }
                }
            }
        } header: {
            HStack {
                Text("Projects")
                Spacer()
                Button { app.newProject(in: store) } label: { Image(systemName: "plus").touchTarget(6) }
                    .buttonStyle(.plain)
                    .help("New project")
                    .accessibilityLabel("New project")
                    .padding(.trailing, 12)
            }
        }
        // The project on screen always has its row in sight, also right after it was put away.
        .onChange(of: finished.contains { app.selection == .project($0.id) }) { _, isOpen in
            if isOpen { showsFinished = true }
        }
    }
}
