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

    init(draft: Binding<Note>, format: Binding<NoteFormat>, controller: RichEditorController) {
        _draft = draft
        _format = format
        self.controller = controller
        _isPreview = State(initialValue: !draft.wrappedValue.body.isEmpty)
    }

    /// The note is written in the other format, so this view only shows it.
    private var isForeign: Bool { (draft.format ?? format) != format }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolRow
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
            Divider()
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
                            .padding(.leading, 24)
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
        .background(WindowReader { window in NoteFormatTarget.shared.setWindow(window, owner: formatOwner) })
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
                    FormattingBar(marks: controller.marks, kind: controller.kind, perform: controller.perform)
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
                } else {
                    // The same buttons as rich text: they add the Markdown marks (**bold**, - item).
                    let state = markdownState
                    FormattingBar(marks: state.marks, kind: state.kind, perform: performMarkdown)
                }
            }
            Spacer(minLength: 0)
            if isForeign {
                let hint = format == .rich ? "Written in Markdown" : "Written in rich text"
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(-1)
                    .help(hint)
            }
        }
        .frame(height: 26)
    }

    private func convertButton(_ title: String, help: String) -> some View {
        Button(title, action: convert)
            .controlSize(.small)
            .fixedSize()
            .help(help)
    }
}

/// What the app's Format menu formats: the note open in the planner, while it can be typed in and its
/// window is the one in front. The open note editor publishes itself here and withdraws when it goes.
@MainActor
@Observable
final class NoteFormatTarget {
    static let shared = NoteFormatTarget()

    private(set) var marks: RichMarks = []
    private(set) var kind: RichBlock.Kind = .paragraph
    private(set) var isAvailable = false

    @ObservationIgnored private var perform: ((NoteFormatAction) -> Void)?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var canFormat = false
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshAvailability() }
            })
        }
    }

    func publish(owner: UUID, canFormat: Bool, marks: RichMarks, kind: RichBlock.Kind, perform: @escaping (NoteFormatAction) -> Void) {
        self.owner = owner
        self.canFormat = canFormat
        self.perform = perform
        if self.marks != marks { self.marks = marks }
        if self.kind != kind { self.kind = kind }
        refreshAvailability()
    }

    func setWindow(_ window: NSWindow?, owner: UUID) {
        guard self.owner == owner else { return }
        self.window = window
        refreshAvailability()
    }

    func withdraw(owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        perform = nil
        canFormat = false
        window = nil
        refreshAvailability()
    }

    func run(_ action: NoteFormatAction) {
        guard isAvailable else { return }
        perform?(action)
    }

    #if DEBUG
    var debugState: String {
        "available \(isAvailable), canFormat \(canFormat), perform \(perform != nil), window \(window.map { "\($0.windowNumber) key \($0.isKeyWindow)" } ?? "none"), key \(NSApp.keyWindow?.windowNumber ?? -1)"
    }
    #endif

    private func refreshAvailability() {
        let available = canFormat && perform != nil && (window?.isKeyWindow ?? false)
        if isAvailable != available { isAvailable = available }
    }
}

/// Tells the Format menu which window the note editor is in.
private struct WindowReader: NSViewRepresentable {
    var onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: NSView {
        var onChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onChange?(window)
        }
    }
}

/// The Format menu in the menu bar. Everything is greyed out unless a note is open to type in.
struct FormatCommands: View {
    private var target = NoteFormatTarget.shared

    var body: some View {
        Group {
            mark("Bold", .bold, "b")
            mark("Italic", .italic, "i")
            mark("Underline", .underline, "u")
            mark("Strikethrough", .strikethrough, "x", shift: true)
            mark("Highlight", .highlight, "h", shift: true)
            mark("Monospaced", .code)
            Divider()
            style("Title", .heading1)
            style("Heading", .heading2)
            style("Subheading", .heading3)
            style("Body", .paragraph)
            Divider()
            style("Bulleted List", .bullet, "7")
            style("Numbered List", .numbered, "9")
            style("Checklist", .todo, "l")
            Button("Tick Checklist Item") { target.run(.toggleCheck) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            style("Quote", .quote)
        }
        .disabled(!target.isAvailable)
    }

    @ViewBuilder
    private func mark(_ title: String, _ mark: RichMarks, _ key: KeyEquivalent? = nil, shift: Bool = false) -> some View {
        let toggle = Toggle(title, isOn: Binding(
            get: { target.isAvailable && target.marks.contains(mark) },
            set: { _ in target.run(.mark(mark)) }
        ))
        if let key {
            toggle.keyboardShortcut(key, modifiers: shift ? [.command, .shift] : .command)
        } else {
            toggle
        }
    }

    @ViewBuilder
    private func style(_ title: String, _ kind: RichBlock.Kind, _ key: KeyEquivalent? = nil) -> some View {
        let isOn = target.isAvailable && (target.kind == kind || (kind == .todo && target.kind == .done))
        let toggle = Toggle(title, isOn: Binding(
            get: { isOn },
            set: { _ in
                // A paragraph style is chosen, not switched off; a list chosen again ends the list.
                let isStyle = [.paragraph, .heading1, .heading2, .heading3].contains(kind)
                if !(isStyle && isOn) { target.run(.kind(kind)) }
            }
        ))
        if let key {
            toggle.keyboardShortcut(key, modifiers: [.command, .shift])
        } else {
            toggle
        }
    }
}
