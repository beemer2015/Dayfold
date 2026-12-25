import SwiftUI

struct NotesView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var search = ""
    @State private var showImport = false

    private var filtered: [Note] { Self.matching(search, in: store.notes) }

    /// The notes a search finds, favourites first and then the latest.
    static func matching(_ search: String, in notes: [Note]) -> [Note] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let matches = query.isEmpty ? notes : notes.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.searchText.localizedCaseInsensitiveContains(query)
                || $0.tags.contains { $0.localizedCaseInsensitiveContains(query) }
                || ($0.recordings ?? []).contains { ($0.transcript ?? "").localizedCaseInsensitiveContains(query) }
        }
        return matches.sorted { a, b in
            if a.isFavorite != b.isFavorite { return a.isFavorite }
            return a.updatedAt > b.updatedAt
        }
    }

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search notes", text: $search).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 8))
                    Button {
                        app.selectedNoteID = store.addNote().id
                    } label: {
                        Image(systemName: "square.and.pencil").touchTarget(6)
                    }
                    .help("New note")
                    #if os(macOS)
                    Menu {
                        Button("Import from Apple Notes…") { showImport = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("More")
                    #endif
                }
                .padding(12)

                List(selection: $app.selectedNoteID) {
                    ForEach(filtered) { note in
                        NoteListRow(note: note)
                            .tag(note.id)
                            #if os(iOS)
                            // The system's highlight is the accent colour itself, with white text that is hard to read
                            // on a bright one. This is the highlight a selected task has.
                            .foregroundStyle(Color(uiColor: .label), Color(uiColor: .secondaryLabel), Color(uiColor: .tertiaryLabel))
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(note.id == app.selectedNoteID ? Color.appAccent.opacity(0.16) : .clear)
                            )
                            .noteSwipes(note, in: store) { delete(note.id) }
                            #endif
                            .contextMenu {
                                Button("Delete", role: .destructive) { delete(note.id) }
                            }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .contentMargins(.trailing, 12, for: .scrollContent)
                #endif
            }
            #if os(macOS)
            .frame(width: 270)
            #else
            // An iPad held upright, with the sidebar open, has to leave room for the note.
            .containerRelativeFrame(.horizontal) { width, _ in min(270, max(200, width * 0.38)) }
            #endif

            Divider()

            if let note = store.notes.first(where: { $0.id == app.selectedNoteID }) {
                NoteEditor(note: note, onDelete: { delete(note.id) })
                    .id(note.id)
            } else {
                ContentUnavailableView(
                    "No Note Selected", systemImage: "note.text",
                    description: Text("Choose a note from the list, or create a new one.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.smooth(duration: 0.2), value: app.selectedNoteID)
        #if os(macOS)
        .sheet(isPresented: $showImport) { AppleNotesImportSheet().environment(store) }
        #endif
        .onAppear {
            #if DEBUG
            if CommandLine.arguments.contains("import-notes") { showImport = true }
            #endif
            if app.selectedNoteID == nil { app.selectedNoteID = filtered.first?.id }
        }
    }

    private func delete(_ id: UUID) {
        if app.selectedNoteID == id { app.selectedNoteID = nil }
        store.deleteNote(id)
    }
}

struct NoteListRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let note: Note

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(note.icon).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(note.title.isEmpty ? "Untitled note" : note.title)
                        .font(.body.weight(.medium))
                        .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                    if note.isFavorite {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                    }
                }
                Text(note.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(note.updatedAt.formatted(.relative(presentation: .named)))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
    }
}

#if os(iOS)
extension View {
    /// Swiping a note in a list: Delete on one side, Favourite on the other.
    func noteSwipes(_ note: Note, in store: PlannerStore, delete: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing) {
            // In a list the button would take the app's own colour, so the red is asked for.
            Button("Delete", systemImage: "trash", role: .destructive, action: delete).tint(.red)
        }
        .swipeActions(edge: .leading) {
            Button(note.isFavorite ? "Not a Favourite" : "Favourite", systemImage: note.isFavorite ? "star.slash" : "star") {
                store.updateNote(note.id, touch: false) { $0.isFavorite.toggle() }
            }
            .tint(.yellow)
        }
    }
}
#endif

struct NoteEditor: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.isPhoneLayout) private var isPhone
    @State private var draft: Note
    /// Which editor is showing: rich text or Markdown.
    @State private var format: NoteFormat
    /// Formatting commands for the rich editor; voice notes and the assistant insert text through it too.
    @State private var controller = RichEditorController()
    @State private var newTag = ""
    #if os(iOS)
    /// The note's text is being typed in. A phone then leaves out the tags and the recorder, for the keyboard's sake.
    @State private var isWriting = false
    @FocusState private var isNaming: Bool
    @Environment(\.verticalSizeClass) private var height
    #endif
    let onDelete: () -> Void

    init(note: Note, onDelete: @escaping () -> Void) {
        _draft = State(initialValue: note)
        _format = State(initialValue: NoteFormat.debugOverride ?? NoteFormat.initial(for: note, preferred: .preferred))
        self.onDelete = onDelete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isTextOnly { header }
            #if os(macOS)
            NoteBodyEditor(draft: $draft, format: $format, controller: controller)
            #else
            NoteBodyEditor(draft: $draft, format: $format, controller: controller, isWriting: $isWriting)
            #endif
            NoteRecordingsSection(noteID: draft.id, isTuckedAway: isCramped) { text in
                draft.appendTranscript(text)
                // Saved at once, not 350 ms later: the recording is marked "inserted" as soon as this returns.
                store.saveNote(draft)
            }
        }
        #if os(iOS)
        .toolbar { barTools }
        .toolbarVisibility(isTextOnly ? .hidden : .automatic, for: .navigationBar)
        #endif
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { store.saveNote(draft) }
        }
        .onDisappear { store.saveNote(draft) }
    }

    private var isCramped: Bool {
        #if os(iOS)
        isPhone && isWriting
        #else
        false
        #endif
    }

    /// A phone on its side has room for the keyboard and a few lines. The rest is back once the keyboard is gone.
    private var isTextOnly: Bool {
        #if os(iOS)
        isCramped && height == .compact
        #else
        false
        #endif
    }

    #if os(macOS)
    private static let titleAlignment = VerticalAlignment.center

    private var titleField: some View {
        TextField("Title", text: $draft.title)
            .textFieldStyle(.plain)
            .font(.title.weight(.bold))
            .frame(minHeight: 38)
    }
    #else
    private static let titleAlignment = VerticalAlignment.firstTextBaseline

    /// A long title goes on to another line, as a phone has little room beside the icon.
    private var titleField: some View {
        TextField("Title", text: $draft.title, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.title.weight(.bold))
            .lineLimit(1...3)
            .focused($isNaming)
            .frame(minHeight: 38)
            .onChange(of: draft.title) { _, title in
                // Return ends the title. A field that wraps would add a line to it instead.
                guard title.contains(where: \.isNewline) else { return }
                draft.title = title.split(whereSeparator: \.isNewline).joined(separator: " ")
                isNaming = false
            }
    }
    #endif

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: Self.titleAlignment, spacing: 10) {
                Menu {
                    ForEach(Palette.noteIcons, id: \.self) { icon in
                        Button(icon) { draft.icon = icon }
                    }
                } label: {
                    Text(draft.icon).font(.title)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change icon")

                titleField

                #if os(macOS)
                tools
                #endif
            }

            if !isCramped { tags }
        }
        .padding(.horizontal, isPhone ? 20 : 24)
        .padding(.top, isPhone ? 4 : 20)
        .padding(.bottom, 10)
    }

    private var tags: some View {
        FlowLayout(spacing: 6) {
            ForEach(draft.tags, id: \.self) { tag in
                Button {
                    draft.tags.removeAll { $0 == tag }
                } label: {
                    Chip(text: tag, systemImage: "number")
                }
                .buttonStyle(.plain)
                .help("Remove tag")
            }
            TextField("Add tag", text: $newTag)
                .textFieldStyle(.plain)
                .font(.caption)
                .frame(width: 90)
                .onSubmit {
                    let tag = newTag.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    if !tag.isEmpty, !draft.tags.contains(tag) { draft.tags.append(tag) }
                    newTag = ""
                }
        }
    }

    #if os(macOS)
    /// The switch between formats, the star and the bin, at the end of the title's line.
    @ViewBuilder
    private var tools: some View {
        Picker("Format", selection: $format) {
            ForEach(NoteFormat.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .controlSize(.small)
        .help("Show this note as rich text or as Markdown")

        Button {
            draft.isFavorite.toggle()
        } label: {
            Image(systemName: draft.isFavorite ? "star.fill" : "star")
                .foregroundStyle(draft.isFavorite ? Color.yellow : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(draft.isFavorite ? "Remove from favourites" : "Add to favourites")

        Button(role: .destructive, action: onDelete) {
            Image(systemName: "trash").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("Delete note")
    }
    #else
    /// The same on an iPhone or iPad, where the room for them is in the navigation bar.
    @ToolbarContentBuilder
    private var barTools: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button(draft.isFavorite ? "Remove from Favourites" : "Add to Favourites", systemImage: draft.isFavorite ? "star.fill" : "star") {
                draft.isFavorite.toggle()
            }
            .tint(draft.isFavorite ? .yellow : nil)
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                Picker("Format", selection: $format) {
                    ForEach(NoteFormat.allCases) { Text($0.label).tag($0) }
                }
                Divider()
                Button("Delete Note", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }
    #endif
}

/// Renders a note's Markdown. Checklist items can be ticked in place.
struct MarkdownPreview: View {
    let source: String
    /// For a task's notes: lines stay as typed, spacing is tighter and there is no empty-note hint.
    var isCompact = false
    var onToggle: (Int) -> Void

    var body: some View {
        let blocks = MarkdownParser.blocks(source, keepsLineBreaks: isCompact)
        VStack(alignment: .leading, spacing: isCompact ? 4 : 8) {
            if blocks.isEmpty && !isCompact {
                Text("Nothing written yet. Switch to Write to start.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(isCompact ? .headline : level == 1 ? .title.weight(.bold) : level == 2 ? .title2.weight(.semibold) : .title3.weight(.semibold))
                .padding(.top, isCompact ? 2 : level == 1 ? 4 : 8)
        case .paragraph(let text):
            Text(inline(text)).lineSpacing(3)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                Text(inline(text))
            }
        case .numbered(let number, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number).").foregroundStyle(.secondary).monospacedDigit()
                Text(inline(text))
            }
        case .check(let done, let text, let line):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CheckCircle(isDone: done, size: 16) { onToggle(line) }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                Text(inline(text))
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
            }
        case .quote(let text):
            Text(inline(text))
                .italic()
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.appAccent.opacity(0.6)).frame(width: 3)
                }
        case .code(let text):
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline.opacity(0.6)))
        case .divider:
            Divider().padding(.vertical, 4)
        }
    }

    /// Inline styles, including the `<u>` and `<mark>` tags a rich note turns into when written as Markdown.
    private func inline(_ text: String) -> AttributedString {
        var out = AttributedString()
        for run in RichMarkdown.inline(text) {
            var piece = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.marks.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.marks.contains(.italic) { intent.insert(.emphasized) }
            if run.marks.contains(.strikethrough) { intent.insert(.strikethrough) }
            if run.marks.contains(.code) { intent.insert(.code) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if run.marks.contains(.underline) { piece.underlineStyle = .single }
            if run.marks.contains(.highlight) { piece.backgroundColor = Color.yellow.opacity(0.35) }
            if let link = run.link, let url = URL(string: link) { piece.link = url }
            out.append(piece)
        }
        return out
    }
}
