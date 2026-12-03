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
                    TextEditor(text: Binding(get: { draft.body }, set: { if $0 != draft.body { draft.setMarkdown($0) } }))
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                }
            }
        }
        .onAppear { if format == .rich { loadRich() } }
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
                    FormattingBar(controller: controller)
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
