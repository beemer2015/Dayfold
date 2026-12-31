import SwiftUI

enum TaskFilter: Hashable {
    case all
    case folder(String)
    case label(String)
}

/// All tasks, one folder's, or one tag's, grouped by when they're due.
struct TasksView: View {
    @Environment(PlannerStore.self) private var store
    let filter: TaskFilter
    @Environment(\.isPhoneLayout) private var isPhone
    @State private var showCompleted = false

    private var folderID: String? {
        if case .folder(let id) = filter { return id }
        return nil
    }

    private var title: String {
        switch filter {
        case .all: "Tasks"
        case .folder(let id): store.folder(id)?.name ?? "Folder"
        case .label(let tag): "#\(tag)"
        }
    }

    private func matches(_ task: PlannerTask) -> Bool {
        switch filter {
        case .all: true
        case .folder(let id): task.folderID == id
        case .label(let tag): task.tags.contains(tag)
        }
    }

    var body: some View {
        let tasks = store.tasks.filter(matches)
        let groups = TaskGrouping.groups(tasks)
        let openCount = tasks.filter { !$0.isDone }.count

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(
                    title: title,
                    subtitle: tasks.isEmpty ? (store.showsLoading ? "Loading…" : "Nothing here yet") : openCount == 0 ? "All done" : "\(openCount) open"
                )
                if !isPhone {
                    QuickEntryField(
                        placeholder: "Add a task — try “Call the bank tomorrow !high”",
                        forceKind: .task,
                        folderID: folderID
                    )
                }

                if groups.isEmpty, !store.showsLoading {
                    ContentUnavailableView(
                        "No Tasks", systemImage: "checklist",
                        description: Text(isPhone ? "Add one with the bar below." : "Type one in the box above and press Return.")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
                }
                ForEach(groups) { group in
                    if group.kind == .completed {
                        completed(group)
                    } else {
                        PlannerSection(title: group.title, count: group.tasks.count, tint: group.kind == .overdue ? .red : .primary) {
                            ForEach(group.tasks) { TaskRow(task: $0, showFolder: folderID == nil) }
                        }
                    }
                }
            }
            .screenPadding()
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
            // Tasks glide between groups when their date or state changes.
            .animation(.smooth(duration: 0.3), value: groups)
        }
        .swipeableRows()
        .followsSelectedTask()
    }

    private func completed(_ group: TaskGrouping.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showCompleted.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(showCompleted ? 90 : 0))
                    Text(group.title).font(.headline)
                    Text("\(group.tasks.count)").font(.subheadline).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showCompleted {
                let rows = VStack(alignment: .leading, spacing: 2) {
                    ForEach(group.tasks) { TaskRow(task: $0, showFolder: folderID == nil) }
                }
                #if os(iOS)
                rows.padding(.vertical, 5).cardBackground()
                #else
                rows
                #endif
            }
        }
    }
}

/// The inspector for one task: schedule, priority, folder, tags, subtasks and notes.
struct TaskDetailView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var draft: PlannerTask
    @State private var newSubtask = ""
    @State private var newTag = ""
    #if os(iOS)
    @FocusState private var titleFocused: Bool
    #endif

    init(task: PlannerTask) {
        _draft = State(initialValue: task)
    }

    var body: some View {
        Form {
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    CheckCircle(
                        isDone: draft.isDone, progress: draft.subtaskProgress,
                        color: store.folder(draft.folderID)?.color ?? .appAccent, size: 20
                    ) {
                        // Through the store, so a repeating task comes round again. That one moves on
                        // to its next day, so it gets the message with Undo. For any other, a second
                        // click on the circle does the same.
                        commit()
                        store.toggleTask(draft.id, announce: draft.repeatRule != nil)
                    }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                    TextField("Title", text: $draft.title, prompt: Text("Title"), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.title3.weight(.semibold))
                        .labelsHidden()
                        #if os(iOS)
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .onChange(of: draft.title) { _, title in
                            // Return in a field that wraps types a new line on iOS; here it means done.
                            guard title.contains("\n") else { return }
                            draft.title = title.replacingOccurrences(of: "\n", with: "")
                            titleFocused = false
                        }
                        #endif
                }
                TaskNotesEditor(text: $draft.notes)
            }

            Section("Schedule") {
                Toggle("Due date", isOn: hasDueBinding)
                if draft.due != nil {
                    DatePicker(
                        "Date", selection: dueBinding,
                        displayedComponents: draft.hasTime ? [.date, .hourAndMinute] : [.date]
                    )
                    Toggle("Include a time", isOn: hasTimeBinding)
                    if draft.hasTime {
                        Picker("Alert", selection: $draft.alertBefore) {
                            Text(PlannerTask.alertLabel(nil)).tag(Int?.none)
                            Divider()
                            ForEach(PlannerTask.alertChoices, id: \.self) { Text(PlannerTask.alertLabel($0)).tag(Int?.some($0)) }
                        }
                        .help("When you're alerted about this task")
                    }
                    RepeatPicker(rule: $draft.repeatRule, start: draft.due)
                }
                Picker("Estimate", selection: $draft.estimate) {
                    Text("None").tag(Int?.none)
                    Divider()
                    ForEach(estimateChoices, id: \.self) { Text(DayText.duration(minutes: $0)).tag(Int?.some($0)) }
                }
                .help("How long this should take. Plan my day uses it to find room on the calendar.")
            }

            #if os(macOS)
            TaskProjectSection(task: $draft)
            #endif

            FocusSection(task: draft)

            Section("Organise") {
                Picker("Priority", selection: $draft.priority) {
                    ForEach(Priority.allCases) { Text($0.label).tag($0) }
                }
                Picker("Folder", selection: $draft.folderID) {
                    ForEach(store.folders) { Text($0.name).tag($0.id) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if !draft.tags.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(draft.tags, id: \.self) { tag in
                                Button {
                                    draft.tags.removeAll { $0 == tag }
                                } label: {
                                    Chip(text: tag, systemImage: "xmark")
                                }
                                .buttonStyle(.plain)
                                .help("Remove tag")
                            }
                        }
                    }
                    TextField("Add a tag", text: $newTag, prompt: Text("Add a tag"))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .onSubmit(addTag)
                }
            }

            Section("Subtasks") {
                ForEach($draft.subtasks) { $subtask in
                    HStack(spacing: 8) {
                        CheckCircle(isDone: subtask.isDone, size: 15) { subtask.isDone.toggle() }
                        TextField("Step", text: $subtask.title, prompt: Text("Step"))
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .strikethrough(subtask.isDone)
                        Button {
                            draft.subtasks.removeAll { $0.id == subtask.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary).touchTarget(7)
                        }
                        .buttonStyle(.plain)
                        .help("Remove step")
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle").foregroundStyle(.secondary).frame(width: 15)
                    TextField("Add a step", text: $newSubtask, prompt: Text("Add a step"))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .onSubmit(addSubtask)
                }
            }

            Section {
                Button("Delete Task", role: .destructive) {
                    let id = draft.id
                    app.selectedTaskID = nil
                    store.deleteTask(id)
                }
            } footer: {
                #if os(macOS)
                Text("↑ ↓ move between tasks · Space ticks off · Esc closes")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 6)
                #endif
            }
        }
        .formStyle(.grouped)
        .task(id: draft) {
            // Save shortly after the last edit rather than on every keystroke. A date or time is typed
            // a digit at a time, and each save of one goes to Reminders and on to every device, so
            // those wait until the typing has stopped.
            let stored = store.task(draft.id)
            let isTyping = stored?.due != draft.due || stored?.hasTime != draft.hasTime
            try? await Task.sleep(for: .milliseconds(isTyping ? 1500 : 350))
            if !Task.isCancelled { commit() }
        }
        .onDisappear(perform: commit)
        .onChange(of: store.task(draft.id)) { _, latest in
            if let latest, latest != draft { draft = latest }
        }
    }

    /// The usual lengths, plus whatever this task already has (say, one typed as "for 20 min").
    private var estimateChoices: [Int] {
        guard let estimate = draft.estimate, !PlannerTask.estimateChoices.contains(estimate) else {
            return PlannerTask.estimateChoices
        }
        return (PlannerTask.estimateChoices + [estimate]).sorted()
    }

    private func commit() {
        guard let current = store.task(draft.id), current != draft else { return }
        store.saveTask(draft)
    }

    private func addSubtask() {
        let title = newSubtask.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        draft.subtasks.append(Subtask(title: title))
        newSubtask = ""
    }

    private func addTag() {
        let tag = newTag.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
        guard !tag.isEmpty else { return }
        if !draft.tags.contains(tag) { draft.tags.append(tag) }
        newTag = ""
    }

    private var hasDueBinding: Binding<Bool> {
        Binding(
            get: { draft.due != nil },
            set: { isOn in
                draft.due = isOn ? Date().startOfDay : nil
                if !isOn {
                    draft.hasTime = false
                    draft.repeatRule = nil
                }
            }
        )
    }

    private var dueBinding: Binding<Date> {
        Binding(
            get: { draft.due ?? Date() },
            set: {
                draft.shiftStart(forDueOn: $0)
                draft.due = draft.hasTime ? $0 : $0.startOfDay
            }
        )
    }

    private var hasTimeBinding: Binding<Bool> {
        Binding(
            get: { draft.hasTime },
            set: { isOn in
                draft.hasTime = isOn
                guard let due = draft.due else { return }
                draft.due = isOn
                    ? (Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due)
                    : due.startOfDay
            }
        )
    }
}
