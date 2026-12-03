import Foundation

/// Turns the HTML that Apple Notes hands out for a note into Dayfold's rich text. It keeps
/// headings, lists, bold, italic, underline, strikethrough, monospaced text and links; pictures,
/// drawings and other attachments are left behind, because Notes does not include them in a form
/// Dayfold can store.
enum NotesHTML {
    /// - Parameter title: The note's name. Notes repeats it as the first line of the body, so a
    ///   first line equal to it is dropped.
    static func document(from html: String, droppingTitle title: String? = nil) -> RichDocument {
        var builder = Builder()
        var index = html.startIndex
        while index < html.endIndex {
            guard let open = html[index...].firstIndex(of: "<") else {
                builder.text(String(html[index...]))
                break
            }
            if open > index { builder.text(String(html[index..<open])) }
            if html[open...].hasPrefix("<!--") {
                index = html[open...].range(of: "-->")?.upperBound ?? html.endIndex
                continue
            }
            guard let close = html[open...].firstIndex(of: ">") else {
                builder.text(String(html[open...]))
                break
            }
            builder.tag(String(html[html.index(after: open)..<close]))
            index = html.index(after: close)
        }
        return builder.finish(droppingTitle: title)
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[amp...]
            guard let semi = tail.firstIndex(of: ";"), tail.distance(from: amp, to: semi) <= 10 else {
                out += "&"
                rest = tail.dropFirst()
                continue
            }
            let name = String(tail[tail.index(after: amp)..<semi])
            if let character = entity(name) {
                out.append(character)
                rest = tail[tail.index(after: semi)...]
            } else {
                out += "&"
                rest = tail.dropFirst()
            }
        }
        return out + rest
    }

    private static func entity(_ name: String) -> Character? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        default: break
        }
        guard name.hasPrefix("#") else { return nil }
        let digits = name.dropFirst()
        let code = digits.hasPrefix("x") || digits.hasPrefix("X") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return code.flatMap(Unicode.Scalar.init).map(Character.init)
    }

    private struct Builder {
        private var blocks: [RichBlock] = []
        private var runs: [RichRun] = []
        /// Open inline tags, innermost last, each with the formatting it adds.
        private var inline: [(tag: String, marks: RichMarks, link: String?)] = []
        /// Open lists, innermost last: true for a numbered list.
        private var lists: [Bool] = []
        private var itemKind: RichBlock.Kind?
        private var headingLevel = 0
        private var quoteDepth = 0
        /// Inside `<style>`, `<script>` or `<head>`, whose text is never shown.
        private var hiddenDepth = 0

        private static let marksForTag: [String: RichMarks] = [
            "b": .bold, "strong": .bold, "i": .italic, "em": .italic, "u": .underline,
            "s": .strikethrough, "strike": .strikethrough, "del": .strikethrough, "tt": .code, "code": .code,
        ]

        mutating func text(_ raw: String) {
            guard hiddenDepth == 0 else { return }
            // HTML treats any run of spaces, tabs and line breaks as one space.
            var collapsed = ""
            var lastWasSpace = runs.isEmpty || runs.last?.text.last == " "
            for character in NotesHTML.decodeEntities(raw) {
                let isSpace = character.isWhitespace || character == "\u{00A0}"
                if isSpace {
                    if !lastWasSpace { collapsed.append(" ") }
                } else {
                    collapsed.append(character)
                }
                lastWasSpace = isSpace
            }
            guard !collapsed.isEmpty else { return }
            let marks = inline.reduce(into: RichMarks()) { $0.formUnion($1.marks) }
            runs.append(RichRun(collapsed, marks, link: inline.last { $0.link != nil }?.link))
        }

        mutating func tag(_ content: String) {
            let isClosing = content.hasPrefix("/")
            let body = isClosing ? content.dropFirst() : Substring(content)
            let name = String(body.prefix { $0.isLetter || $0.isNumber }).lowercased()
            guard !name.isEmpty else { return }

            if ["style", "script", "head", "title"].contains(name) {
                hiddenDepth = max(0, hiddenDepth + (isClosing ? -1 : 1))
                return
            }
            guard hiddenDepth == 0 else { return }

            if let marks = Self.marksForTag[name] {
                isClosing ? closeInline(name) : inline.append((name, marks, nil))
                return
            }

            switch name {
            case "a":
                isClosing ? closeInline(name) : inline.append((name, [], Self.attribute("href", in: String(body))))
            case "br":
                // A break after text ends the line; a break on its own is an empty line.
                if hasText { flush() } else { runs = []; blocks.append(RichBlock()) }
            case "div", "p", "tr", "table":
                flush()
            case "h1", "h2", "h3", "h4", "h5", "h6":
                flush()
                headingLevel = isClosing ? 0 : min(3, Int(name.dropFirst()) ?? 3)
            case "ul", "ol":
                flush()
                if isClosing { _ = lists.popLast() } else { lists.append(name == "ol") }
            case "li":
                flush()
                itemKind = isClosing ? nil : (lists.last == true ? .numbered : .bullet)
            case "blockquote":
                flush()
                quoteDepth = max(0, quoteDepth + (isClosing ? -1 : 1))
            case "td", "th":
                if !isClosing, hasText { text(" | ") }
            default:
                break
            }
        }

        mutating func finish(droppingTitle title: String?) -> RichDocument {
            flush()
            var result: [RichBlock] = []
            for block in blocks {
                // Never more than one empty line in a row, and none at the start.
                if block.text.isEmpty, result.last?.text.isEmpty ?? true { continue }
                result.append(block)
            }
            if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
               result.first?.text.trimmingCharacters(in: .whitespaces) == title {
                result.removeFirst()
                while result.first?.text.isEmpty == true { result.removeFirst() }
            }
            while result.last?.text.isEmpty == true { result.removeLast() }
            return RichDocument(blocks: result)
        }

        private var hasText: Bool { runs.contains { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

        private mutating func closeInline(_ name: String) {
            if let index = inline.lastIndex(where: { $0.tag == name }) { inline.remove(at: index) }
        }

        private mutating func flush() {
            defer { runs = [] }
            guard hasText else { return }
            // Drop the space HTML leaves at the end of a line.
            while let last = runs.last, last.text.hasSuffix(" ") {
                runs[runs.count - 1].text.removeLast()
                if runs[runs.count - 1].text.isEmpty { runs.removeLast() }
            }
            let kind: RichBlock.Kind
            switch headingLevel {
            case 1: kind = .heading1
            case 2: kind = .heading2
            case 3: kind = .heading3
            default: kind = itemKind ?? (quoteDepth > 0 ? .quote : .paragraph)
            }
            blocks.append(RichBlock(kind, runs).normalized())
        }

        private static func attribute(_ name: String, in tag: String) -> String? {
            guard let start = tag.range(of: name + "=", options: .caseInsensitive)?.upperBound, start < tag.endIndex else { return nil }
            let quote = tag[start]
            guard quote == "\"" || quote == "'" else {
                return NotesHTML.decodeEntities(String(tag[start...].prefix { !$0.isWhitespace }))
            }
            let valueStart = tag.index(after: start)
            guard let end = tag[valueStart...].firstIndex(of: quote) else { return nil }
            return NotesHTML.decodeEntities(String(tag[valueStart..<end]))
        }
    }
}
