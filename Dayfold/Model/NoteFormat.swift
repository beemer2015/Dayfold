import Foundation

/// The two ways a note can be written. A note is rich exactly when `Note.rich` holds its content.
enum NoteFormat: String, CaseIterable, Identifiable {
    case rich, markdown

    var id: String { rawValue }
    var label: String { self == .rich ? "Rich Text" : "Markdown" }

    static let defaultsKey = "notesDefaultFormat"

    /// What Settings says new notes start as. Demo runs ignore saved preferences, like `AppState` does.
    static var preferred: NoteFormat {
        guard !CommandLine.arguments.contains("--demo") else { return .rich }
        return NoteFormat(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .rich
    }

    /// `--note-format rich` or `--note-format markdown` (DEBUG builds) opens every note in that editor,
    /// so screenshot runs can show a Markdown note in the rich editor and the other way round.
    static var debugOverride: NoteFormat? {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--note-format"), arguments.indices.contains(index + 1) {
            return NoteFormat(rawValue: arguments[index + 1])
        }
        #endif
        return nil
    }

    /// Which editor a note opens in: its own format, or the preferred one while there is nothing in it yet.
    static func initial(for note: Note, preferred: NoteFormat) -> NoteFormat {
        note.format ?? preferred
    }
}

extension Note {
    /// The rich content, unless it cannot be trusted: an empty document beside a non-empty Markdown body
    /// means the stored value could not be read, and the Markdown is the copy to use.
    var usableRich: RichDocument? {
        guard let rich else { return nil }
        if rich.isBlank, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        return rich
    }

    /// The format the note is written in, or nil while there is nothing in it yet (it then takes the
    /// format of whichever editor is typed in first).
    var format: NoteFormat? {
        if let rich = usableRich { return rich.isBlank ? nil : .rich }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .markdown
    }

    /// What search looks through: the words without any formatting marks.
    var searchText: String { usableRich?.plainText ?? body }

    /// Stores rich content and keeps `body` in step as its Markdown rendering, so search, older builds
    /// and the Markdown view all still have something to read.
    mutating func setRich(_ document: RichDocument) {
        rich = nil  // so that assigning `body` does not rebuild `rich` from the Markdown
        body = document.markdown
        rich = document
    }

    /// Stores Markdown and makes this a Markdown note again.
    mutating func setMarkdown(_ source: String) {
        rich = nil
        body = source
    }

    /// Rewrites the note in the other format. Rich to Markdown keeps everything but blank lines;
    /// Markdown to rich keeps what rich text can show (see `RichDocument.init(markdown:)`).
    mutating func convert(to format: NoteFormat) {
        switch format {
        case .rich: setRich(usableRich ?? RichDocument(markdown: body))
        case .markdown: setMarkdown(body)
        }
    }

    /// Adds Markdown to the end in whichever format the note uses. For assistant output.
    mutating func append(markdown: String) {
        if var document = usableRich {
            document.blocks.append(contentsOf: RichDocument(markdown: markdown).blocks)
            setRich(document)
        } else {
            setMarkdown(body.isEmpty ? markdown : body + "\n\n" + markdown)
        }
    }

    /// Adds plain words to the end, one paragraph per line, with nothing read as markup. For transcripts.
    mutating func append(plainText: String) {
        let paragraphs = RichDocument(plainText: plainText)
        guard !paragraphs.blocks.isEmpty else { return }
        if var document = usableRich {
            document.blocks.append(contentsOf: paragraphs.blocks)
            setRich(document)
        } else {
            setMarkdown(body.isEmpty ? paragraphs.markdown : body + "\n\n" + paragraphs.markdown)
        }
    }

    /// Ticks or unticks the checklist item on a line of `body`, in whichever format the note uses.
    /// The Markdown Read view calls this, so a rich note can be ticked there without being converted.
    mutating func toggleCheck(markdownLine line: Int) {
        if let document = usableRich {
            let lines = MarkdownParser.blocks(body).compactMap { block -> Int? in
                if case .check(_, _, let line) = block { return line }
                return nil
            }
            // Empty items are not written to Markdown, so they are not counted here either.
            let items = document.blocks.indices.filter {
                document.blocks[$0].kind.isCheck && !document.blocks[$0].text.trimmingCharacters(in: .whitespaces).isEmpty
            }
            if let position = lines.firstIndex(of: line), lines.count == items.count {
                setRich(document.togglingCheck(at: items[position]))
                return
            }
        }
        body = MarkdownParser.toggleCheck(in: body, line: line)  // a rich note's `rich` follows `body`
    }

    /// The first line of real text that isn't just the title again, for the notes list.
    var snippet: String {
        if let document = usableRich {
            let line = document.blocks.lazy.map { $0.text.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && $0 != title }
            return line ?? "No text yet"
        }
        // Only as many lines as it takes to find one worth showing are parsed.
        for line in body.split(separator: "\n", maxSplits: 12, omittingEmptySubsequences: true).prefix(12) {
            guard let block = MarkdownParser.blocks(String(line)).first else { continue }
            let source: String
            switch block {
            case .heading(_, let text), .paragraph(let text), .bullet(let text), .numbered(_, let text), .check(_, let text, _), .quote(let text): source = text
            case .code, .divider: continue
            }
            let text = RichMarkdown.inline(source).map(\.text).joined().trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text != title { return text }
        }
        return "No text yet"
    }
}
