import Foundation

/// One formatting command from the bar, the Format menu or a shortcut, for either kind of note.
enum NoteFormatAction: Hashable {
    /// Bold, italic and the rest: on for the selection, or off if it already has it.
    case mark(RichMarks)
    /// Title, heading, list, quote: for every line the selection touches. Choosing a list the lines
    /// already are turns them back into plain text.
    case kind(RichBlock.Kind)
    /// Ticks or unticks the checklist item at the caret.
    case toggleCheck
}

/// Formatting for a note written in Markdown: the same commands as the rich editor, done by adding or
/// removing the marks Markdown uses (`**bold**`, `- ` for a bullet), written the way `RichMarkdown`
/// writes them so a note converted later keeps its formatting.
///
/// Positions are counted in characters (`Character`), as `String` counts them.
enum MarkdownFormatting {
    struct Result: Equatable {
        var text: String
        var selection: Range<Int>
    }

    static func apply(_ action: NoteFormatAction, to text: String, selection: Range<Int>) -> Result {
        let characters = Array(text)
        let selection = clamp(selection, to: characters.count)
        switch action {
        case .mark(let mark): return toggle(mark, in: characters, selection: selection)
        case .kind(let kind): return setKind(kind, in: characters, selection: selection)
        case .toggleCheck: return toggleCheck(in: characters, selection: selection)
        }
    }

    /// What the selection has, for lighting up the bar's buttons.
    static func state(of text: String, selection: Range<Int>) -> (marks: RichMarks, kind: RichBlock.Kind) {
        let characters = Array(text)
        let selection = clamp(selection, to: characters.count)
        var marks: RichMarks = []
        for mark in [RichMarks.bold, .italic, .underline, .strikethrough, .highlight, .code]
        where has(mark, in: characters, selection: selection) {
            marks.insert(mark)
        }
        let line = lineRange(containing: selection.lowerBound, in: characters)
        return (marks, prefix(of: Array(characters[line])).kind)
    }

    // MARK: Marks

    /// The opening and closing text for each mark, as `RichMarkdown` writes them. Bold and italic share
    /// stars and are handled together.
    private static func delimiters(_ mark: RichMarks) -> (open: String, close: String)? {
        switch mark {
        case .strikethrough: ("~~", "~~")
        case .underline: ("<u>", "</u>")
        case .highlight: ("<mark>", "</mark>")
        case .code: ("`", "`")
        default: nil
        }
    }

    private static func isStars(_ mark: RichMarks) -> Bool { mark == .bold || mark == .italic }

    private static func has(_ mark: RichMarks, in characters: [Character], selection: Range<Int>) -> Bool {
        let inner = trimmed(selection, in: characters)
        if isStars(mark) {
            let count = starsAround(inner, in: characters)
            return mark == .bold ? count >= 2 : count % 2 == 1
        }
        guard let (open, close) = delimiters(mark) else { return false }
        return wrapped(inner, in: characters, open: Array(open), close: Array(close)) != nil
    }

    private static func toggle(_ mark: RichMarks, in characters: [Character], selection: Range<Int>) -> Result {
        var characters = characters
        var inner = trimmed(selection, in: characters)

        if isStars(mark) {
            // Stars just inside the selection ("**word**" selected whole) count as around it.
            let inside = starsInside(inner, in: characters)
            if inside > 0 { inner = (inner.lowerBound + inside)..<(inner.upperBound - inside) }
            let before = min(run("*", endingAt: inner.lowerBound, in: characters), 3)
            let after = min(run("*", startingAt: inner.upperBound, in: characters), 3)
            let count = min(before, after)
            let isBold = count >= 2, isItalic = count % 2 == 1
            let wantsBold = mark == .bold ? !isBold : isBold
            let wantsItalic = mark == .italic ? !isItalic : isItalic
            let wanted = (wantsBold ? 2 : 0) + (wantsItalic ? 1 : 0)
            // Take away or add stars right next to the text, on both sides alike.
            characters.removeSubrange(inner.upperBound..<(inner.upperBound + count))
            characters.insert(contentsOf: Array(repeating: "*", count: wanted), at: inner.upperBound)
            characters.removeSubrange((inner.lowerBound - count)..<inner.lowerBound)
            characters.insert(contentsOf: Array(repeating: "*", count: wanted), at: inner.lowerBound - count)
            let start = inner.lowerBound - count + wanted
            return Result(text: String(characters), selection: start..<(start + inner.count))
        }

        guard let (openText, closeText) = delimiters(mark) else {
            return Result(text: String(characters), selection: selection)
        }
        let open = Array(openText), close = Array(closeText)
        if let outer = wrapped(inner, in: characters, open: open, close: close) {
            // Already marked: take the marks away, inside or around the selection.
            let body = (outer.lowerBound + open.count)..<(outer.upperBound - close.count)
            characters.removeSubrange(body.upperBound..<outer.upperBound)
            characters.removeSubrange(outer.lowerBound..<body.lowerBound)
            let start = outer.lowerBound
            return Result(text: String(characters), selection: start..<(start + body.count))
        }
        characters.insert(contentsOf: close, at: inner.upperBound)
        characters.insert(contentsOf: open, at: inner.lowerBound)
        let start = inner.lowerBound + open.count
        return Result(text: String(characters), selection: start..<(start + inner.count))
    }

    /// The marked stretch, markers included, if the selection sits just inside a pair or covers one.
    private static func wrapped(_ inner: Range<Int>, in characters: [Character], open: [Character], close: [Character]) -> Range<Int>? {
        let start = inner.lowerBound - open.count, end = inner.upperBound + close.count
        if start >= 0, end <= characters.count,
           Array(characters[start..<inner.lowerBound]) == open, Array(characters[inner.upperBound..<end]) == close {
            return start..<end
        }
        if inner.count >= open.count + close.count,
           Array(characters[inner.lowerBound..<(inner.lowerBound + open.count)]) == open,
           Array(characters[(inner.upperBound - close.count)..<inner.upperBound]) == close,
           // "`a` and `b`" is two marked stretches, not one.
           !String(characters[(inner.lowerBound + open.count)..<(inner.upperBound - close.count)]).contains(String(open)) {
            return inner
        }
        return nil
    }

    /// Stars at both ends of a selection that wrap all of it ("**word**"), not two separate stretches.
    private static func starsInside(_ inner: Range<Int>, in characters: [Character]) -> Int {
        let inside = min(leading("*", in: characters, range: inner), trailing("*", in: characters, range: inner), 3)
        guard inside > 0, inner.count > inside * 2 else { return 0 }
        let body = characters[(inner.lowerBound + inside)..<(inner.upperBound - inside)]
        return body.contains("*") ? 0 : inside
    }

    /// How many stars sit on both sides of a stretch, at most three.
    private static func starsAround(_ inner: Range<Int>, in characters: [Character]) -> Int {
        let inside = starsInside(inner, in: characters)
        if inside > 0 { return inside }
        return min(run("*", endingAt: inner.lowerBound, in: characters), run("*", startingAt: inner.upperBound, in: characters), 3)
    }

    /// The selection without spaces at either end: Markdown does not read `** word**` as bold.
    private static func trimmed(_ selection: Range<Int>, in characters: [Character]) -> Range<Int> {
        var start = selection.lowerBound, end = selection.upperBound
        while start < end, characters[start].isWhitespace { start += 1 }
        while end > start, characters[end - 1].isWhitespace { end -= 1 }
        guard start == end else { return start..<end }
        return start..<start
    }

    private static func run(_ character: Character, endingAt index: Int, in characters: [Character]) -> Int {
        var count = 0
        while index - count - 1 >= 0, characters[index - count - 1] == character { count += 1 }
        return count
    }

    private static func run(_ character: Character, startingAt index: Int, in characters: [Character]) -> Int {
        var count = 0
        while index + count < characters.count, characters[index + count] == character { count += 1 }
        return count
    }

    private static func leading(_ character: Character, in characters: [Character], range: Range<Int>) -> Int {
        var count = 0
        while range.lowerBound + count < range.upperBound, characters[range.lowerBound + count] == character { count += 1 }
        return count
    }

    private static func trailing(_ character: Character, in characters: [Character], range: Range<Int>) -> Int {
        var count = 0
        while range.upperBound - count - 1 >= range.lowerBound, characters[range.upperBound - count - 1] == character { count += 1 }
        return count
    }

    // MARK: Lines

    /// What a line starts with: its indent, the Markdown for its kind, and the kind.
    private struct LinePrefix {
        var indent: Int
        var length: Int
        var kind: RichBlock.Kind
    }

    private static func prefix(of line: [Character]) -> LinePrefix {
        var indent = 0
        while indent < line.count, line[indent] == " " || line[indent] == "\t" { indent += 1 }
        let rest = String(line[indent...])
        let fixed: [(String, RichBlock.Kind)] = [
            ("### ", .heading3), ("## ", .heading2), ("# ", .heading1),
            ("- [ ] ", .todo), ("- [x] ", .done), ("- [X] ", .done),
            ("* [ ] ", .todo), ("* [x] ", .done), ("- ", .bullet), ("* ", .bullet), ("+ ", .bullet), ("> ", .quote),
        ]
        for (marker, kind) in fixed where rest.hasPrefix(marker) {
            return LinePrefix(indent: indent, length: marker.count, kind: kind)
        }
        if rest == ">" { return LinePrefix(indent: indent, length: 1, kind: .quote) }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let after = rest.dropFirst(digits.count)
            if after.hasPrefix(". ") || after.hasPrefix(") ") {
                return LinePrefix(indent: indent, length: digits.count + 2, kind: .numbered)
            }
        }
        return LinePrefix(indent: indent, length: 0, kind: .paragraph)
    }

    private static func marker(for kind: RichBlock.Kind, number: Int) -> String {
        switch kind {
        case .paragraph: ""
        case .heading1: "# "
        case .heading2: "## "
        case .heading3: "### "
        case .bullet: "- "
        case .numbered: "\(number). "
        case .todo: "- [ ] "
        case .done: "- [x] "
        case .quote: "> "
        }
    }

    /// The line holding a position, without its line break.
    private static func lineRange(containing index: Int, in characters: [Character]) -> Range<Int> {
        var start = min(index, characters.count)
        while start > 0, characters[start - 1] != "\n" { start -= 1 }
        var end = min(index, characters.count)
        while end < characters.count, characters[end] != "\n" { end += 1 }
        return start..<end
    }

    /// Rewrites the lines a selection touches, each through `change`, and keeps the selection on the
    /// same words.
    private static func rewriteLines(
        in characters: [Character], selection: Range<Int>,
        _ change: (_ lines: [(range: Range<Int>, prefix: LinePrefix)]) -> [String?]
    ) -> Result {
        let first = lineRange(containing: selection.lowerBound, in: characters)
        // A selection that ends at the very start of a line does not take that line in.
        var lastIndex = selection.upperBound
        if selection.count > 0, lastIndex > first.upperBound, characters[lastIndex - 1] == "\n" { lastIndex -= 1 }
        var lines: [Range<Int>] = [first]
        while lines[lines.count - 1].upperBound < lastIndex, lines[lines.count - 1].upperBound < characters.count {
            lines.append(lineRange(containing: lines[lines.count - 1].upperBound + 1, in: characters))
        }
        let prefixes = lines.map { prefix(of: Array(characters[$0])) }
        let markers = change(Array(zip(lines, prefixes)).map { (range: $0.0, prefix: $0.1) })

        var output: [Character] = Array(characters[..<lines[0].lowerBound])
        var mapped: [(old: Range<Int>, oldPrefix: Int, newStart: Int, newPrefix: Int)] = []
        for (index, line) in lines.enumerated() {
            if index > 0 { output.append("\n") }
            let old = prefixes[index]
            let replacement = markers[index].map(Array.init)
            let lineStart = output.count
            let keptIndent = Array(characters[line.lowerBound..<(line.lowerBound + old.indent)])
            if let replacement {
                output += keptIndent + replacement
                output += characters[(line.lowerBound + old.indent + old.length)..<line.upperBound]
                mapped.append((line, old.indent + old.length, lineStart, keptIndent.count + replacement.count))
            } else {
                output += characters[line]
                mapped.append((line, old.indent + old.length, lineStart, old.indent + old.length))
            }
        }
        output += characters[lines[lines.count - 1].upperBound...]

        let shift = output.count - characters.count
        func map(_ position: Int) -> Int {
            guard let entry = mapped.first(where: { position >= $0.old.lowerBound && position <= $0.old.upperBound }) else {
                // Before the lines nothing moved; after them everything moved by the same amount.
                return position < lines[0].lowerBound ? position : position + shift
            }
            let column = max(0, position - entry.old.lowerBound - entry.oldPrefix)
            return entry.newStart + entry.newPrefix + column
        }
        let start = map(selection.lowerBound)
        let end = max(start, map(selection.upperBound))
        return Result(text: String(output), selection: start..<end)
    }

    private static func setKind(_ kind: RichBlock.Kind, in characters: [Character], selection: Range<Int>) -> Result {
        rewriteLines(in: characters, selection: selection) { lines in
            func isBlank(_ line: (range: Range<Int>, prefix: LinePrefix)) -> Bool {
                characters[line.range].allSatisfy(\.isWhitespace)
            }
            // Blank lines between the chosen ones are left as they are, unless one is all there is.
            let chosen = lines.count == 1 ? lines.indices.map { $0 } : lines.indices.filter { !isBlank(lines[$0]) }
            func same(_ other: RichBlock.Kind) -> Bool {
                other == kind || (kind == .todo && other == .done)
            }
            let turnsOff = kind != .paragraph && chosen.allSatisfy { same(lines[$0].prefix.kind) }
            var number = 0
            return lines.indices.map { index -> String? in
                guard chosen.contains(index) else { return nil }
                if turnsOff || kind == .paragraph { return "" }
                if kind == .numbered { number += 1 }
                // A ticked item stays ticked when the lines become a checklist.
                let target = kind == .todo && lines[index].prefix.kind == .done ? .done : kind
                return marker(for: target, number: number)
            }
        }
    }

    private static func toggleCheck(in characters: [Character], selection: Range<Int>) -> Result {
        rewriteLines(in: characters, selection: selection) { lines in
            lines.map { line in
                switch line.prefix.kind {
                case .todo: marker(for: .done, number: 0)
                case .done: marker(for: .todo, number: 0)
                default: nil
                }
            }
        }
    }

    private static func clamp(_ range: Range<Int>, to count: Int) -> Range<Int> {
        let lower = min(max(0, range.lowerBound), count)
        return lower..<min(max(lower, range.upperBound), count)
    }
}
