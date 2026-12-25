import SwiftUI

/// Where templates are written, changed and used: the list, with one template a step behind it.
struct TemplatesSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: Binding(
            get: { store.template(app.selectedTemplateID).map { [$0.id] } ?? [] },
            set: { app.selectedTemplateID = $0.last }
        )) {
            List {
                ForEach(store.templates) { template in
                    NavigationLink(value: template.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(template.name.isEmpty ? "Untitled template" : template.name).lineLimit(1)
                            Text(template.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.map { store.templates[$0].id }.forEach { store.deleteTemplate($0) }
                }
            }
            .overlay {
                if store.templates.isEmpty {
                    ContentUnavailableView {
                        Label("No Templates Yet", systemImage: "square.on.square")
                    } description: {
                        Text("A template is a set of tasks you make again and again: a packing list, a weekly reset, the steps for a new project.")
                    } actions: {
                        Button("New Template", action: add).buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Template", systemImage: "plus", action: add)
                }
            }
            .navigationDestination(for: UUID.self) { id in TemplateEditor(id: id) { dismiss() } }
        }
        // Next time, "Manage Templates" starts at the list.
        .onDisappear { app.selectedTemplateID = nil }
    }

    private func add() {
        let template = TaskTemplate(name: TemplateEditor.freshName)
        store.saveTemplate(template)
        app.selectedTemplateID = template.id
    }
}

private struct TemplateEditor: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let id: UUID
    var close: () -> Void

    /// What a template is called until it is given a name.
    static let freshName = "New template"

    private enum Due: String, CaseIterable, Identifiable {
        case none = "No date", today = "Today", tomorrow = "Tomorrow", nextWeek = "Next week"

        var id: String { rawValue }
        var date: Date? {
            switch self {
            case .none: nil
            case .today: Date().startOfDay
            case .tomorrow: Date().startOfDay.addingDays(1)
            case .nextWeek: Date().startOfDay.addingDays(7)
            }
        }
    }

    /// What is being typed. It is written through to the store as it changes, and read from there once.
    @State private var name = ""
    @State private var outline = ""
    @State private var isLoaded = false
    @State private var folderID = ""
    @State private var due = Due.none
    @FocusState private var nameFocused: Bool

    var body: some View {
        let count = store.template(id)?.items.count ?? 0
        Form {
            Section {
                TextField(Self.freshName, text: $name)
                    .font(.headline)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onChange(of: name) { write() }
            }
            Section {
                TextEditor(text: $outline)
                    .frame(minHeight: 180)
                    .overlay(alignment: .topLeading) {
                        if outline.isEmpty {
                            Text("Pack clothes\n- Shoes\n- Something warm\nCheck passports")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .onChange(of: outline) { write() }
            } header: {
                Text("Tasks")
            } footer: {
                Text("One task on each line. Start a line with a dash to make it a step of the task above.")
            }
            Section {
                Picker("Add to", selection: $folderID) {
                    ForEach(store.folders) { Text($0.name).tag($0.id) }
                }
                Picker("Due", selection: $due) {
                    ForEach(Due.allCases) { Text($0.rawValue).tag($0) }
                }
                Button(count == 1 ? "Add 1 Task" : "Add \(count) Tasks", action: use)
                    .fontWeight(.semibold)
                    .disabled(count == 0)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Template")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate)
                    Button("Delete", systemImage: "trash", role: .destructive) { store.deleteTemplate(id) }
                }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !isLoaded, let template = store.template(id) else { return }
        let isFresh = template.name == Self.freshName && template.items.isEmpty
        name = isFresh ? "" : template.name
        outline = template.outline
        if case .folder(let shown) = app.selection, store.folder(shown) != nil { folderID = shown }
        if store.folder(folderID) == nil { folderID = store.defaultFolderID }
        isLoaded = true
        nameFocused = isFresh
    }

    private func write() {
        guard isLoaded, var template = store.template(id) else { return }
        let items = TaskTemplate.items(fromOutline: outline, keeping: template.items)
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? Self.freshName : name
        guard template.name != title || template.items != items else { return }
        template.name = title
        template.items = items
        store.saveTemplate(template)
    }

    private func duplicate() {
        guard var copy = store.template(id) else { return }
        copy.id = UUID()
        copy.name = "\(copy.name) copy"
        copy.items = copy.items.map { item in
            var fresh = item
            fresh.id = UUID()
            return fresh
        }
        store.saveTemplate(copy)
        app.selectedTemplateID = copy.id
    }

    private func use() {
        let created = store.useTemplate(id, folderID: folderID, due: due.date)
        guard !created.isEmpty else { return }
        close()
        if due == .today, app.selection == .today { return }
        app.selection = .folder(folderID)
    }
}
