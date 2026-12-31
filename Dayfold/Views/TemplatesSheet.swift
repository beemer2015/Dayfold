import SwiftUI

/// "New from Template" and its list of templates, for the New menu, the File menu and a folder's menu.
/// It is handed the store and app state because menu bar commands sit outside the window's environment.
struct TemplateMenu: View {
    let store: PlannerStore
    let app: AppState
    /// The folder the tasks go into. nil for the folder on screen, or the default one.
    var folderID: String?

    var body: some View {
        Menu("New from Template", systemImage: "square.on.square") {
            ForEach(store.templates) { template in
                Button("\(template.name) (\(template.summary))") {
                    Self.use(template, store: store, app: app, folderID: folderID)
                }
                .disabled(template.items.isEmpty)
            }
            if !store.templates.isEmpty { Divider() }
            Button("New Template…") {
                let template = TaskTemplate(name: "New template")
                store.saveTemplate(template)
                app.openTemplates(template.id)
            }
            Button("Manage Templates…") { app.openTemplates() }
        }
    }

    /// Makes a template's tasks and shows where they went. They go into the given folder, else the one
    /// on screen, else the default; from the Today screen they are due today, so they appear there.
    @MainActor
    static func use(_ template: TaskTemplate, store: PlannerStore, app: AppState, folderID: String?) {
        var folder = folderID
        if folder == nil, case .folder(let shown) = app.selection { folder = shown }
        let due = app.selection == .today ? Date().startOfDay : nil
        let created = store.useTemplate(template.id, folderID: folder, due: due)
        guard let landed = store.task(created.first)?.folderID else { return }
        switch app.selection {
        case .today, .tasks, .folder(landed): break
        default: app.selection = .folder(landed)
        }
    }
}

#if os(macOS)
/// Where templates are written, changed and used.
struct TemplatesSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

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

    /// The name and outline being typed. They are written through to the store as they change, and
    /// read back only when another template is chosen, so typing is never interrupted.
    @State private var name = ""
    @State private var outline = ""
    @State private var loadedID: UUID?
    /// The template on screen that was deleted last, to show it again if Undo brings it back.
    @State private var deletedID: UUID?
    @State private var folderID = ""
    @State private var due = Due.none
    @FocusState private var nameFocused: Bool

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            HStack {
                Text("Templates").font(.title3.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                list(selection: $app.selectedTemplateID)
                    .frame(width: 210)
                Divider()
                ZStack {
                    if let template = store.template(app.selectedTemplateID) {
                        editor(template)
                    } else {
                        empty
                    }
                }
                // Clear of the buttons below the editor, and gone as soon as the sheet closes.
                .overlay(alignment: .bottom) { ToastLayer { app.showTemplates ? 58 : nil } }
            }
        }
        .frame(width: 700, height: 480)
        .onAppear {
            if store.template(app.selectedTemplateID) == nil { app.selectedTemplateID = store.templates.first?.id }
            if case .folder(let shown) = app.selection, store.folder(shown) != nil { folderID = shown }
            if store.folder(folderID) == nil { folderID = store.defaultFolderID }
            load()
        }
        .onChange(of: app.selectedTemplateID) { load() }
        .onChange(of: store.templates.map(\.id)) { _, ids in
            if let id = deletedID, ids.contains(id) {
                app.selectedTemplateID = id
                deletedID = nil
            } else if store.template(app.selectedTemplateID) == nil {
                // Undo took back the one just saved from a task or a folder.
                app.selectedTemplateID = ids.last
            }
        }
    }

    // MARK: List

    private func list(selection: Binding<UUID?>) -> some View {
        VStack(spacing: 0) {
            List(selection: selection) {
                ForEach(store.templates) { template in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name.isEmpty ? "Untitled template" : template.name)
                            .lineLimit(1)
                        Text(template.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .tag(template.id)
                    .contextMenu {
                        Button("Duplicate") { duplicate(template) }
                        Button("Delete", role: .destructive) { delete(template.id) }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            Divider()
            HStack(spacing: 14) {
                Button(action: add) {
                    Image(systemName: "plus").touchTarget()
                }
                .help("New template")
                Button {
                    if let id = app.selectedTemplateID { delete(id) }
                } label: {
                    Image(systemName: "minus").touchTarget()
                }
                .help("Delete this template")
                .disabled(store.template(app.selectedTemplateID) == nil)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color.primary.opacity(0.03))
    }

    // MARK: Editor

    private func editor(_ template: TaskTemplate) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Template name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))
                    .focused($nameFocused)
                    .onChange(of: name) { write() }
                TextEditor(text: $outline)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.textSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
                    .overlay(alignment: .topLeading) {
                        if outline.isEmpty {
                            Text("Pack clothes\n- Shoes\n- Something warm\nCheck passports")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .onChange(of: outline) { write() }
                Text("One task on each line. Start a line with a dash to make it a step of the task above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            Divider()
            HStack(spacing: 12) {
                Picker("Add to", selection: $folderID) {
                    ForEach(store.folders) { folder in
                        Text(folder.name).tag(folder.id)
                    }
                }
                .fixedSize()
                Picker("Due", selection: $due) {
                    ForEach(Due.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Spacer()
                Button(template.items.count == 1 ? "Add 1 Task" : "Add \(template.items.count) Tasks") {
                    use(template)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(template.items.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.on.square")
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text("No templates yet").font(.headline)
            Text("A template is a set of tasks you make again and again: a packing list, a weekly reset, the steps for a new project.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("New Template", action: add)
                .buttonStyle(.borderedProminent)
            Text("You can also right-click a task or a folder and choose Save as Template.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: Actions

    private func load() {
        guard let template = store.template(app.selectedTemplateID) else {
            loadedID = nil
            return
        }
        guard template.id != loadedID else { return }
        loadedID = nil
        name = template.name
        outline = template.outline
        loadedID = template.id
    }

    /// Saves what is being typed into the template on screen.
    private func write() {
        guard let id = loadedID, id == app.selectedTemplateID, var template = store.template(id) else { return }
        let items = TaskTemplate.items(fromOutline: outline, keeping: template.items)
        guard template.name != name || template.items != items else { return }
        template.name = name
        template.items = items
        store.saveTemplate(template)
    }

    private func add() {
        let template = TaskTemplate(name: "New template")
        store.saveTemplate(template)
        app.selectedTemplateID = template.id
        nameFocused = true
    }

    private func duplicate(_ template: TaskTemplate) {
        var copy = template
        copy.id = UUID()
        copy.name = "\(template.name) copy"
        copy.items = template.items.map { item in
            var fresh = item
            fresh.id = UUID()
            return fresh
        }
        store.saveTemplate(copy)
        app.selectedTemplateID = copy.id
    }

    private func delete(_ id: UUID) {
        let index = store.templates.firstIndex { $0.id == id } ?? 0
        deletedID = app.selectedTemplateID == id ? id : nil
        store.deleteTemplate(id)
        if app.selectedTemplateID == id || store.template(app.selectedTemplateID) == nil {
            app.selectedTemplateID = store.templates.indices.contains(index) ? store.templates[index].id : store.templates.last?.id
        }
    }

    private func use(_ template: TaskTemplate) {
        let created = store.useTemplate(template.id, folderID: folderID, due: due.date)
        guard !created.isEmpty else { return }
        dismiss()
        if due == .today, app.selection == .today { return }
        app.selection = .folder(folderID)
    }
}
#endif
