import SwiftUI

/// The ⌘K panel: type a line to create a task, event or note, or to find an existing one.
struct QuickAddPalette: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.2)
                .ignoresSafeArea()
                .onTapGesture(perform: close)
                .transition(.opacity)

            QuickAddPanel(close: close)
                .frame(width: 600)
                // Floats above the planner, so it sits on Liquid Glass like the toolbar does.
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.18), radius: 28, y: 12)
                .padding(.top, 80)
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
        }
        #if os(macOS)
        .onExitCommand(perform: close)
        #endif
    }

    private func close() {
        app.showQuickAdd = false
        app.quickAddKind = nil
    }
}

/// The field, what will be created from it, and what it found.
struct QuickAddPanel: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    /// The day a task or event gets when the line names none, and the folder a task goes in: where
    /// the person was when they asked to add something.
    var defaultDay: Date?
    var defaultFolderID: String?
    var close: () -> Void
    @State private var text = ""
    @State private var kindOverride: ParsedEntry.Kind?
    @State private var choices = EntryChoices()
    @FocusState private var isFocused: Bool
    @Environment(\.isPhoneLayout) private var isPhone

    private struct SearchHit: Identifiable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let target: PlannerStore.Created
    }

    private var parsed: ParsedEntry {
        var entry = QuickParser().parse(text)
        if let kind = kindOverride ?? app.quickAddKind { entry.kind = kind }
        if entry.day == nil, entry.kind != .note, let defaultDay { entry.day = defaultDay.startOfDay }
        return choices.applied(to: entry)
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "plus.magnifyingglass").font(.title3).foregroundStyle(.secondary)
                TextField("Search, or create anything…", text: $text)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(create)
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
            }
            .padding(16)

            Divider()

            if hasText {
                createRow
                let hits = searchHits
                if !hits.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Found")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 4)
                        ForEach(hits) { hit in
                            Button {
                                // On a phone a task's sheet, if one was open, would come back in front.
                                if isPhone { app.selectedTaskID = nil }
                                app.reveal(hit.target, in: store)
                                if case .event(let id) = hit.target { app.editingEvent = store.event(id) }
                                close()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: hit.symbol).foregroundStyle(.secondary).frame(width: 18)
                                    Text(hit.title).lineLimit(1)
                                    Spacer()
                                    Text(hit.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, isPhone ? 10 : 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 8)
                }
            } else {
                hints
            }
        }
        .onAppear {
            isFocused = true
            #if DEBUG
            if let seed = DebugScenes.entryText {
                text = seed
                choices = DebugScenes.entryChoices
            }
            #endif
        }
        #if os(iOS)
        .onChange(of: hasText) { _, hasText in app.isWriting = hasText }
        .onDisappear { app.isWriting = false }
        #endif
    }

    private var createRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("Kind", selection: Binding(get: { parsed.kind }, set: { kindOverride = $0 })) {
                    ForEach(ParsedEntry.Kind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if isPhone {
                    Button("Add", action: create)
                        .buttonStyle(.borderedProminent)
                        .disabled(parsed.title.isEmpty)
                } else {
                    Text("Press Return to create").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(parsed.title.isEmpty ? "Give it a name" : parsed.title)
                    .font(.headline)
                    .foregroundStyle(parsed.title.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
            }
            if parsed.kind == .note {
                ParsePreview(entry: parsed)
            } else {
                EntryDetailBar(
                    entry: parsed, choices: $choices, defaultFolderID: defaultFolderID,
                    onAdd: create, onDone: { isFocused = true }
                )
            }
        }
        .padding(16)
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Type it like you'd say it").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            ForEach(["Coffee with Lena fri 9:30 for 1h #work", "Call the bank tomorrow !high", "Dentist 12 dec 2-3pm", "note: Gift ideas"], id: \.self) { example in
                Button {
                    text = example
                } label: {
                    Text(example)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
    }

    private var searchHits: [SearchHit] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else { return [] }
        let tasks = store.tasks.filter { $0.title.localizedCaseInsensitiveContains(query) }.prefix(3).map {
            SearchHit(id: "task:\($0.id)", title: $0.title, detail: DayText.due($0) ?? "Task", symbol: $0.isDone ? "checkmark.circle.fill" : "circle", target: .task($0.id))
        }
        let events = store.events.filter { $0.title.localizedCaseInsensitiveContains(query) }.prefix(3).map {
            SearchHit(id: "event:\($0.id)", title: $0.title, detail: DayText.relative($0.start), symbol: "calendar", target: .event($0.id))
        }
        let notes = store.notes.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.searchText.localizedCaseInsensitiveContains(query)
        }.prefix(3).map {
            SearchHit(id: "note:\($0.id)", title: $0.title, detail: "Note", symbol: "note.text", target: .note($0.id))
        }
        return Array(tasks) + Array(events) + Array(notes)
    }

    private func create() {
        guard let created = store.add(parsed, folderID: choices.folderID ?? defaultFolderID) else { return }
        #if os(iOS)
        // On a phone a new task or event is confirmed in a line at the bottom, and you stay where you were.
        if isPhone { app.confirmAdded(created, in: store) } else { app.reveal(created, in: store) }
        #else
        app.reveal(created, in: store)
        #endif
        close()
    }
}
