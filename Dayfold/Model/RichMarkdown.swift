import Foundation

/// Markdown in and out of a `RichDocument`. Import leans on `MarkdownParser` for blocks and on Foundation's
/// Markdown parser for inline styles. Export writes `**bold**`, `*italic*`, `~~strike~~` and `` `code` `` where
/// CommonMark is certain to read them back, and HTML-style tags (`<b>`, `<i>`, `<s>`, `<code>`) where it is not;
/// underline and highlight always travel as `<u>` and `<mark>`.
extension RichDocument {
    init(markdown source: String) {
        var blocks: [RichBlock] = []
        for block in MarkdownParser.blocks(source) {
            switch block {
            case .heading(let level, let text):
                blocks.append(RichBlock(level == 1 ? .heading1 : level == 2 ? .heading2 : .heading3, RichMarkdown.inline(text)))
            case .paragraph(let text): blocks.append(RichBlock(.paragraph, RichMarkdown.inline(text)))
            case .bullet(let text): blocks.append(RichBlock(.bullet, RichMarkdown.inline(text)))
            case .numbered(_, let text): blocks.append(RichBlock(.numbered, RichMarkdown.inline(text)))
            case .check(let done, let text, _): blocks.append(RichBlock(done ? .done : .todo, RichMarkdown.inline(text)))
            case .quote(let text): blocks.append(RichBlock(.quote, RichMarkdown.inline(text)))
            case .code(let text):
                for line in text.components(separatedBy: "\n") {
                    blocks.append(RichBlock(.paragraph, line.isEmpty ? [] : [RichRun(line, .code)]))
                }
            case .divider: blocks.append(RichBlock(.paragraph, "---"))
            }
        }
        self.init(blocks: blocks.map { $0.normalized() })
    }

    var markdown: String {
        var lines: [String] = []
        var previous: RichBlock.Kind?
        var previousWasFence = false
        var number = 0
        var index = 0
        while index < blocks.count {
            let block = blocks[index]
            // Consecutive all-code paragraphs become one fenced block; blank lines between them stay inside it.
            if RichMarkdown.isCodeLine(block) {
                var code: [String] = []
                var end = index
                while end < blocks.count {
                    if RichMarkdown.isCodeLine(blocks[end]) {
                        code.append(blocks[end].text)
                        end += 1
                    } else if blocks[end].kind == .paragraph, blocks[end].runs.isEmpty,
                              let next = blocks[(end + 1)...].first(where: { !($0.kind == .paragraph && $0.runs.isEmpty) }), RichMarkdown.isCodeLine(next) {
                        code.append("")
                        end += 1
                    } else {
                        break
                    }
                }
                index = end
                if previous != nil || previousWasFence { lines.append("") }
                lines.append("```")
                lines.append(contentsOf: code)
                lines.append("```")
                previous = .paragraph
                previousWasFence = true
                number = 0
                continue
            }
            index += 1
            // Markdown has no empty paragraphs or empty list items.
            if block.text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            number = block.kind == .numbered ? number + 1 : 0
            let prefix: String
            switch block.kind {
            case .paragraph: prefix = ""
            case .heading1: prefix = "# "
            case .heading2: prefix = "## "
            case .heading3: prefix = "### "
            case .bullet: prefix = "- "
            case .numbered: prefix = "\(number). "
            case .todo: prefix = "- [ ] "
            case .done: prefix = "- [x] "
            case .quote: prefix = "> "
            }
            // List items and quote lines sit together; everything else is separated by a blank line.
            if let previous {
                let tight = !previousWasFence && ((previous.isListItem && block.kind.isListItem) || (previous == .quote && block.kind == .quote))
                if !tight { lines.append("") }
            }
            lines.append(prefix + RichMarkdown.inline(block.runs, escapingLineStart: block.kind == .paragraph))
            previous = block.kind
            previousWasFence = false
        }
        return lines.joined(separator: "\n")
    }
}

enum RichMarkdown {
    /// A paragraph that is nothing but code, and can sit inside a ``` fence.
    static func isCodeLine(_ block: RichBlock) -> Bool {
        block.kind == .paragraph && !block.runs.isEmpty
            && block.runs.allSatisfy { $0.marks == .code && $0.link == nil }
            && !block.text.trimmingCharacters(in: .whitespaces).hasPrefix("```")
    }

    // MARK: Inline Markdown → runs

    private static let tagMarks: [String: RichMarks] = [
        "u": .underline, "ins": .underline, "mark": .highlight, "b": .bold, "strong": .bold,
        "i": .italic, "em": .italic, "s": .strikethrough, "del": .strikethrough, "strike": .strikethrough, "code": .code,
    ]

    static func inline(_ source: String) -> [RichRun] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: source, options: options) else { return [RichRun(source)] }
        var runs: [RichRun] = []
        var depth: [Int: Int] = [:]  // RichMarks raw value → how many of its tags are open
        var tagged: RichMarks { RichMarks(rawValue: depth.filter { $0.value > 0 }.keys.reduce(0, |)) }
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.inlineHTML) {
                // Foundation hands neighbouring tags over as one run ("</u><mark>"), so split them up here.
                var rest = Substring(text)
                while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
                    if open > rest.startIndex { runs.append(RichRun(String(rest[..<open]), tagged)) }
                    var name = rest[rest.index(after: open)..<close]
                    let closing = name.hasPrefix("/")
                    if closing { name = name.dropFirst() }
                    if let mark = tagMarks[name.lowercased()] {
                        depth[mark.rawValue, default: 0] = max(0, depth[mark.rawValue, default: 0] + (closing ? -1 : 1))
                    } else {
                        runs.append(RichRun(String(rest[open...close]), tagged))  // a tag notes don't know: keep it as text
                    }
                    rest = rest[rest.index(after: close)...]
                }
                if !rest.isEmpty { runs.append(RichRun(String(rest), tagged)) }
                continue
            }
            var marks = tagged
            if intent.contains(.stronglyEmphasized) { marks.insert(.bold) }
            if intent.contains(.emphasized) { marks.insert(.italic) }
            if intent.contains(.strikethrough) { marks.insert(.strikethrough) }
            if intent.contains(.code) { marks.insert(.code) }
            // Notes cannot show pictures; an image keeps its address as a link on its description.
            runs.append(RichRun(text, marks, link: (run.link ?? run.imageURL)?.absoluteString))
        }
        return RichBlock(.paragraph, runs).normalized().runs
    }

    // MARK: Runs → inline Markdown

    /// Tags that may stay open across several runs, outermost first.
    private static let wide: [(mark: RichMarks, name: String)] = [(.highlight, "mark"), (.underline, "u")]
    private static let tight: RichMarks = [.bold, .italic, .strikethrough, .code]

    static func inline(_ runs: [RichRun], escapingLineStart: Bool = false) -> String {
        // Spaces at the edges of bold, italic, struck, code or linked text are written outside the markers.
        var pieces: [RichRun] = []
        for run in RichBlock(.paragraph, runs).normalized().runs {
            guard !run.marks.isDisjoint(with: tight) || run.link != nil else { pieces.append(run); continue }
            let text = run.text
            let lead = String(text.prefix { $0 == " " })
            let trail = lead.count == text.count ? "" : String(text.reversed().prefix { $0 == " " })
            let core = String(text.dropFirst(lead.count).dropLast(trail.count))
            let outer = run.marks.subtracting(tight)
            if !lead.isEmpty { pieces.append(RichRun(lead, outer)) }
            if !core.isEmpty { pieces.append(RichRun(core, run.marks, link: run.link)) }
            if !trail.isEmpty { pieces.append(RichRun(trail, outer)) }
        }

        var out = ""
        var open: [Int] = []  // indices into `wide`, outermost first
        var previousUsedDelimiters = false
        for (position, piece) in pieces.enumerated() {
            let wanted = wide.indices.filter { piece.marks.contains(wide[$0].mark) }
            var keep = 0
            while keep < open.count, keep < wanted.count, open[keep] == wanted[keep] { keep += 1 }
            while open.count > keep { out += "</\(wide[open.removeLast()].name)>" }
            for index in wanted.dropFirst(keep) {
                out += "<\(wide[index].name)>"
                open.append(index)
            }

            let marks = piece.marks.intersection(tight)
            var body = escape(piece.text)
            // "!" directly before a link would turn it into an image.
            if body.hasSuffix("!"), pieces.indices.contains(position + 1), pieces[position + 1].link != nil {
                body = body.dropLast() + "\\!"
            }
            if let link = piece.link {
                let plainAddress = !link.contains { " <>()".contains($0) }
                if link == piece.text, plainAddress, link.hasPrefix("http://") || link.hasPrefix("https://") {
                    body = "<\(link)>"
                } else {
                    body = "[\(body)](\(plainAddress ? link : "<" + link.replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E") + ">"))"
                }
            }
            var usedDelimiters = false
            if marks == .code, piece.link == nil, !piece.text.contains("`") {
                body = "`\(piece.text)`"
            } else if !marks.isEmpty {
                // `**` and friends only where CommonMark is sure to pair them up: the text must start with a
                // letter or digit (or follow a space) and end with one (or be followed by a space or the end),
                // must not be a link (Foundation drops emphasis inside link text) and must not touch another delimiter.
                func isWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
                func isSpace(_ character: Character?) -> Bool { character.map(\.isWhitespace) ?? true }
                let next: Character? = pieces.indices.contains(position + 1) ? pieces[position + 1].text.first : nil
                let opens = isWord(piece.text.first) || (!isSpace(piece.text.first) && isSpace(out.last))
                let closes = isWord(piece.text.last) || (!isSpace(piece.text.last) && isSpace(next))
                if !marks.contains(.code), piece.link == nil, opens, closes, !previousUsedDelimiters {
                    // One kind of delimiter at a time: `~~*x*~~` is not read back reliably, `<s>*x*</s>` is.
                    let stars = marks.contains(.bold) ? (marks.contains(.italic) ? "***" : "**") : (marks.contains(.italic) ? "*" : "")
                    if stars.isEmpty {
                        body = "~~" + body + "~~"
                    } else {
                        body = stars + body + stars
                        if marks.contains(.strikethrough) { body = "<s>" + body + "</s>" }
                    }
                    usedDelimiters = true
                } else {
                    let names = [(RichMarks.strikethrough, "s"), (.bold, "b"), (.italic, "i"), (.code, "code")].filter { marks.contains($0.0) }.map(\.1)
                    body = names.map { "<\($0)>" }.joined() + body + names.reversed().map { "</\($0)>" }.joined()
                }
            }
            previousUsedDelimiters = usedDelimiters
            out += body
        }
        while !open.isEmpty { out += "</\(wide[open.removeLast()].name)>" }
        return escapingLineStart ? escapeLineStart(out) : out
    }

    /// Backslash-escapes what Markdown would otherwise read as markup. `_` inside a word and `&` that cannot
    /// start an entity are left alone so ordinary prose stays readable in the Markdown view.
    static func escape(_ text: String) -> String {
        let characters = Array(text)
        func isWord(_ index: Int) -> Bool { characters.indices.contains(index) && (characters[index].isLetter || characters[index].isNumber) }
        var out = ""
        for (index, character) in characters.enumerated() {
            let needsEscape: Bool
            switch character {
            case "\\", "`", "*", "[", "]", "<", "~": needsEscape = true
            case "_": needsEscape = !(isWord(index - 1) && isWord(index + 1))
            case "&": needsEscape = isWord(index + 1) || (characters.indices.contains(index + 1) && characters[index + 1] == "#")
            default: needsEscape = false
            }
            if needsEscape { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// Stops a paragraph that happens to start like a heading, list, quote or fence from turning into one.
    /// A paragraph that is exactly `---` is left alone: that is how a divider is kept.
    private static func escapeLineStart(_ text: String) -> String {
        let line = String(text.drop { $0 == " " || $0 == "\t" })
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
            return digits + "\\" + line.dropFirst(digits.count)
        }
        for marker in ["# ", "## ", "### ", "- ", "> ", "```"] where line.hasPrefix(marker) { return "\\" + line }
        return line
    }
}
