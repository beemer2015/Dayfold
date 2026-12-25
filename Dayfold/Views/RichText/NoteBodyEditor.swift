import SwiftUI

/// Everything in the note editor below the title and tags: the formatting bar (or Read/Write for
/// Markdown) and the text itself, in whichever format the header's switch says.
///
/// A note is written in one format. The other format's view shows it without changing it and offers a
/// Convert button; nothing is ever converted by typing, clicking or pasting.
struct NoteBodyEditor: View {
    @Binding var draft: Note
    @Binding var format: NoteFormat
    var controller: RichEditorController
    #if os(iOS)
    /// Told when the note's text starts and stops being typed in.
    @Binding var isWriting: Bool
    @Environment(\.verticalSizeClass) private var height
    #endif

    /// What the rich editor shows: the note's rich content, or its Markdown converted for viewing.
    @State private var richText: RichDocument?
    /// The `draft.body` that `richText` matches. A different body means the draft was changed from
    /// outside this editor (a transcript, the assistant), and the rich editor reloads.
    @State private var richBody: String?
    @State private var isPreview: Bool
    /// Where the cursor is in the Markdown text, so the bar and the Format menu know what to change.
    @State private var markdownSelection: TextSelection?
    @FocusState private var isMarkdownFocused: Bool
    /// Who this editor is to the Format menu.
    @State private var formatOwner = UUID()
    @Environment(\.isPhoneLayout) private var isPhone

    #if os(macOS)
    init(draft: Binding<Note>, format: Binding<NoteFormat>, controller: RichEditorController) {
        _draft = draft
        _format = format
        self.controller = controller
        _isPreview = State(initialValue: !draft.wrappedValue.body.isEmpty)
    }
    #else
    init(draft: Binding<Note>, format: Binding<NoteFormat>, controller: RichEditorController, isWriting: Binding<Bool>) {
        _draft = draft
        _format = format
        self.controller = controller
        _isWriting = isWriting
        _isPreview = State(initialValue: !draft.wrappedValue.body.isEmpty)
    }
    #endif

    /// The note is written in the other format, so this view only shows it.
    private var isForeign: Bool { (draft.format ?? format) != format }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsToolRow {
                toolRow
                    .padding(.horizontal, isPhone ? 20 : 24)
                    .padding(.bottom, 10)
                if isForeign, isPhone {
                    foreignHint
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                }
            }
            if !isTextOnly { Divider() }
            switch format {
            case .rich:
                RichTextEditor(
                    document: Binding(get: { richText ?? RichDocument() }, set: { write($0) }),
                    controller: controller,
                    isEditable: !isForeign
                )
                .overlay(alignment: .topLeading) {
                    if richText?.isBlank ?? true {
                        Text("Start writing…")
                            .foregroundStyle(.tertiary)
                            .padding(.leading, isPhone ? 20 : 24)
                            .padding(.top, 16)
                            .allowsHitTesting(false)
                    }
                }
            case .markdown:
                if isPreview {
                    ScrollView {
                        MarkdownPreview(source: draft.body) { line in
                            draft.toggleCheck(markdownLine: line)
                        }
                        .padding(24)
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if isForeign {
                    // A rich note's Markdown, to read and copy. It becomes editable once converted.
                    ScrollView {
                        Text(draft.body)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 25)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    TextEditor(
                        text: Binding(get: { draft.body }, set: { if $0 != draft.body { draft.setMarkdown($0) } }),
                        selection: $markdownSelection
                    )
                        .focused($isMarkdownFocused)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                }
            }
        }
        #if os(macOS)
        .background(WindowReader { window in NoteFormatTarget.shared.setWindow(window, owner: formatOwner) })
        #else
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isPhone, isTyping { keyboardBar }
        }
        .onChange(of: isTyping) { _, isTyping in isWriting = isTyping }
        #endif
        .onChange(of: formatState, initial: true) { _, state in publishFormatting(state) }
        .onDisappear { NoteFormatTarget.shared.withdraw(owner: formatOwner) }
        .onAppear {
            if format == .rich { loadRich() }
            #if DEBUG
            DebugScenes.runMarkdownFormatting(isMarkdown: format == .markdown && !isForeign, perform: performMarkdown, select: { range in
                isPreview = false
                let text = draft.body
                markdownSelection = TextSelection(range: text.index(text.startIndex, offsetBy: range.lowerBound)..<text.index(text.startIndex, offsetBy: range.upperBound))
            }, body: { draft.body })
            #endif
        }
        .onChange(of: format) { _, newFormat in
            if newFormat == .rich { loadRich() }
        }
        .onChange(of: draft.body) { _, newBody in
            if format == .rich, newBody != richBody { loadRich() }
        }
    }

    #if os(macOS)
    private var isTextOnly: Bool { false }
    private var showsToolRow: Bool { true }
    #else
    /// Being typed in on a phone that lies on its side, with room for the keyboard and a few lines.
    private var isTextOnly: Bool { isPhone && isTyping && height == .compact }

    /// A phone's rich note needs no row of its own: its formatting bar comes up with the keyboard.
    private var showsToolRow: Bool { !isTextOnly && (!isPhone || format == .markdown || isForeign) }

    private var isTyping: Bool { format == .rich ? controller.isEditing : isMarkdownFocused }

    /// The formatting bar above a phone's keyboard, and a button that puts the keyboard away.
    private var keyboardBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal) {
                Group {
                    if format == .rich {
                        FormattingBar(marks: controller.marks, kind: controller.kind, perform: controller.perform)
                    } else {
                        let state = markdownState
                        FormattingBar(marks: state.marks, kind: state.kind, perform: performMarkdown)
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.never)
            Divider().frame(height: 22)
            Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") {
                if format == .rich { controller.endEditing() } else { isMarkdownFocused = false }
            }
            .labelStyle(.iconOnly)
            .frame(width: 52, height: 44)
        }
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }
    #endif

    private func loadRich() {
        richText = draft.usableRich ?? RichDocument(markdown: draft.body)
        richBody = draft.body
    }

    /// An edit made in the rich editor. A Markdown note that is only being looked at is never written.
    private func write(_ document: RichDocument) {
        guard !isForeign else { return }
        richText = document
        draft.setRich(document)
        richBody = draft.body
    }

    // MARK: Formatting

    private struct FormatState: Equatable {
        var format: NoteFormat
        var canFormat: Bool
        var marks: RichMarks
        var kind: RichBlock.Kind
    }

    /// What the Format menu shows for this note: greyed out while it is written in the other format.
    private var formatState: FormatState {
        guard !isForeign else { return FormatState(format: format, canFormat: false, marks: [], kind: .paragraph) }
        switch format {
        case .rich: return FormatState(format: format, canFormat: true, marks: controller.marks, kind: controller.kind)
        case .markdown:
            let state = markdownState
            return FormatState(format: format, canFormat: true, marks: state.marks, kind: state.kind)
        }
    }

    private func publishFormatting(_ state: FormatState) {
        let controller = controller
        let perform: (NoteFormatAction) -> Void = state.format == .rich
            ? { action in
                controller.focus()
                controller.perform(action)
            }
            : performMarkdown
        NoteFormatTarget.shared.publish(owner: formatOwner, canFormat: state.canFormat, marks: state.marks, kind: state.kind, perform: perform)
    }

    /// The Markdown selection in characters, if the text editor has one that fits the note's text.
    private func markdownRange(in text: String) -> Range<Int>? {
        guard let markdownSelection, case .selection(let range) = markdownSelection.indices,
              range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return nil }
        return text.distance(from: text.startIndex, to: range.lowerBound)..<text.distance(from: text.startIndex, to: range.upperBound)
    }

    private var markdownState: (marks: RichMarks, kind: RichBlock.Kind) {
        guard !isPreview, let range = markdownRange(in: draft.body) else { return ([], .paragraph) }
        return MarkdownFormatting.state(of: draft.body, selection: range)
    }

    /// Formats a Markdown note by adding or taking away its marks. From Read, it switches to Write and
    /// works at the end of the note.
    private func performMarkdown(_ action: NoteFormatAction) {
        guard !isForeign, format == .markdown else { return }
        let text = draft.body
        let end = text.count
        let range = isPreview ? nil : markdownRange(in: text)
        let result = MarkdownFormatting.apply(action, to: text, selection: range ?? end..<end)
        isPreview = false
        if result.text != text { draft.setMarkdown(result.text) }
        let updated = result.text
        markdownSelection = TextSelection(
            range: updated.index(updated.startIndex, offsetBy: result.selection.lowerBound)
                ..< updated.index(updated.startIndex, offsetBy: result.selection.upperBound)
        )
        isMarkdownFocused = true
    }

    private func convert() {
        draft.convert(to: format)
        if format == .rich {
            loadRich()
            DispatchQueue.main.async { controller.focus() }
        } else {
            isPreview = false
        }
    }

    /// The formatting bar, or for Markdown the Read/Write switch. For a note written in the other format:
    /// a Convert button and a line saying why the text cannot be typed in.
    private var toolRow: some View {
        HStack(spacing: 10) {
            switch format {
            case .rich:
                if isForeign {
                    convertButton("Convert to Rich Text", help: "Rewrites this note as rich text, exactly as it is shown here. Lines of one paragraph are joined, and nested lists, tables and pictures are simplified. This cannot be undone.")
                } else {
                    formattingBar(marks: controller.marks, kind: controller.kind, perform: controller.perform)
                }
            case .markdown:
                Picker("Mode", selection: $isPreview) {
                    Text("Read").tag(true)
                    Text("Write").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                if isForeign {
                    convertButton("Convert to Markdown", help: "Rewrites this note as Markdown. Blank lines between paragraphs are not kept.")
                } else if !isPhone {
                    // The same buttons as rich text: they add the Markdown marks (**bold**, - item).
                    let state = markdownState
                    formattingBar(marks: state.marks, kind: state.kind, perform: performMarkdown)
                }
            }
            Spacer(minLength: 0)
            // A phone has no room for it here; it goes below.
            if isForeign, !isPhone {
                foreignHint
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
        }
        #if os(macOS)
        .frame(height: 26)
        #else
        .frame(minHeight: 36)
        #endif
    }

    private var foreignHint: some View {
        let hint = format == .rich ? "Written in Markdown" : "Written in rich text"
        return Text(hint)
            .font(.caption)
            .foregroundStyle(.secondary)
            .help(hint)
    }

    private func formattingBar(marks: RichMarks, kind: RichBlock.Kind, perform: @escaping (NoteFormatAction) -> Void) -> some View {
        let bar = FormattingBar(marks: marks, kind: kind, perform: perform)
        #if os(macOS)
        return bar
        #else
        // An iPad can have less room for a note than the bar needs.
        return ScrollView(.horizontal) { bar }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        #endif
    }

    private func convertButton(_ title: String, help: String) -> some View {
        Button(title, action: convert)
            .controlSize(.small)
            .fixedSize()
            .help(help)
    }
}
