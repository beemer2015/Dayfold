import SwiftUI

/// The sheet that makes a project or changes one: its name, the folder its new tasks go in, the day to
/// finish by, and its phases.
struct ProjectEditor: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The project as it is kept now. nil for a new one.
    private let original: Project?
    @State private var project: Project
    @FocusState private var focus: UUID?
    /// The phase whose colour is being chosen.
    @State private var coloring: UUID?
    /// The row being dragged to another place in the list of phases.
    @State private var drag: (from: Int, to: Int, distance: CGFloat)?

    private static let rowHeight: CGFloat = 38

    init(draft: AppState.ProjectDraft) {
        original = draft.original
        _project = State(initialValue: draft.project)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(original == nil ? "New Project" : "Edit Project")
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 16) {
                TextField("Name", text: $project.name, prompt: Text("Name, such as “Kitchen refresh”"))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .labelsHidden()
                    .focused($focus, equals: project.id)
                HStack(alignment: .top, spacing: 28) {
                    folder
                    finishDay
                    Spacer(minLength: 0)
                }
                phases
            }
            .padding(.horizontal, 20)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Create Project" : "Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
        }
        .frame(width: 460)
        .onAppear {
            // The folder may have been deleted since.
            if store.folder(project.folderID) == nil { project.folderID = store.defaultFolderID }
            if original == nil { focus = project.id }
        }
    }

    private func save() {
        let saved = store.saveProject(project)
        dismiss()
        guard original == nil else { return }
        app.newProjectID = saved.id
        app.selection = .project(saved.id)
    }

    // MARK: Folder and finish day

    private var folder: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("New tasks go in").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Picker("New tasks go in", selection: $project.folderID) {
                ForEach(store.folders) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private var finishDay: some View {
        let suggestion = Date().startOfDay.addingDays(14)
        return VStack(alignment: .leading, spacing: 5) {
            Toggle("Finish by", isOn: Binding(get: { project.finishDay != nil }, set: { project.finish = $0 ? suggestion : nil }))
                .toggleStyle(.checkbox)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            DatePicker(
                "Finish by", selection: Binding(get: { project.finish ?? suggestion }, set: { project.finish = $0 }),
                displayedComponents: .date
            )
            .labelsHidden()
            .disabled(project.finishDay == nil)
        }
    }

    // MARK: Phases

    private var phases: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Phases").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach($project.phases) { $phase in
                    let index = project.phases.firstIndex { $0.id == phase.id } ?? 0
                    row($phase, at: index)
                        .offset(y: offset(at: index))
                        .zIndex(drag?.from == index ? 1 : 0)
                        .animation(drag?.from == index ? nil : .snappy(duration: 0.2), value: drag?.to)
                }
                Button(action: addPhase) {
                    Label("Add a phase", systemImage: "plus")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 13)
                .frame(height: Self.rowHeight)
            }
            .cardBackground(cornerRadius: 10)
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ phase: Binding<Project.Phase>, at index: Int) -> some View {
        let id = phase.wrappedValue.id
        return HStack(spacing: 10) {
            Button { coloring = id } label: {
                Circle().fill(phase.wrappedValue.color).frame(width: 14, height: 14).touchTarget(6)
            }
            .buttonStyle(.plain)
            .help("Change its colour")
            .accessibilityLabel("Colour of \(phase.wrappedValue.name)")
            .popover(isPresented: Binding(get: { coloring == id }, set: { if !$0 { coloring = nil } }), arrowEdge: .leading) {
                ColorSwatches(selection: Binding(get: { phase.wrappedValue.colorHex }, set: { phase.wrappedValue.colorHex = $0; coloring = nil }))
                    .padding(14)
            }
            TextField("Phase", text: phase.name, prompt: Text("Phase"))
                .textFieldStyle(.plain)
                .labelsHidden()
                .focused($focus, equals: id)
            Button { remove(id) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary).touchTarget(6)
            }
            .buttonStyle(.plain)
            .disabled(project.phases.count == 1)
            .help("Take out this phase")
            .accessibilityLabel("Take out \(phase.wrappedValue.name)")
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .touchTarget(8)
                .pointerStyle(drag == nil ? .grabIdle : .grabActive)
                .gesture(reorder(from: index))
                .help("Drag to change the order")
        }
        .padding(.horizontal, 13)
        .frame(height: Self.rowHeight)
        .background { if drag?.from == index { RoundedRectangle(cornerRadius: 8).fill(Color.cardSurface).shadow(color: .black.opacity(0.18), radius: 5, y: 2) } }
        .overlay(alignment: .bottom) { Divider().padding(.leading, 38).opacity(drag?.from == index ? 0 : 1) }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Move Up") { move(from: index, to: index - 1) }.disabled(index == 0)
            Button("Move Down") { move(from: index, to: index + 1) }.disabled(index == project.phases.count - 1)
            Divider()
            Button("Take Out", role: .destructive) { remove(id) }.disabled(project.phases.count == 1)
        }
    }

    /// Says what phases are for, or, once one with tasks has been taken out, where those go.
    private var note: String {
        guard let original else { return "The steps the project goes through, each a column on its board. You can change them at any time." }
        let result = project.tidied(from: original)
        let moves = store.outline(of: original).compactMap { gone -> String? in
            guard !gone.tasks.isEmpty, result.phase(gone.id) == nil, let home = result.phase(replacing: gone.id, of: original) else { return nil }
            let tasks = gone.tasks.count == 1 ? "The task" : "The \(gone.tasks.count) tasks"
            return "\(tasks) in “\(gone.phase.name)” will move to “\(home.name)”."
        }
        return moves.isEmpty ? "Take out a phase and its tasks move to the one before it." : moves.joined(separator: " ")
    }

    private func addPhase() {
        let phase = Project.Phase(name: "", colorHex: project.nextPhaseHex)
        project.phases.append(phase)
        focus = phase.id
    }

    private func remove(_ id: UUID) {
        guard project.phases.count > 1 else { return }
        withAnimation(.snappy(duration: 0.2)) { project.phases.removeAll { $0.id == id } }
    }

    private func move(from: Int, to: Int) {
        guard from != to, project.phases.indices.contains(from), project.phases.indices.contains(to) else { return }
        withAnimation(.snappy(duration: 0.2)) { project.phases.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to) }
    }

    // MARK: Dragging a phase

    /// The dragged row follows the pointer, and those it passes make room for it. The order itself changes
    /// once it is let go.
    private func reorder(from index: Int) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                let steps = Int((value.translation.height / Self.rowHeight).rounded())
                drag = (index, min(max(0, index + steps), project.phases.count - 1), value.translation.height)
            }
            .onEnded { _ in
                guard let drag else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    project.phases.move(fromOffsets: [drag.from], toOffset: drag.to > drag.from ? drag.to + 1 : drag.to)
                    self.drag = nil
                }
            }
    }

    private func offset(at index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if index == drag.from { return drag.distance }
        if index > drag.from, index <= drag.to { return -Self.rowHeight }
        if index < drag.from, index >= drag.to { return Self.rowHeight }
        return 0
    }
}
