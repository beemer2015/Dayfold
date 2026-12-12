import Foundation

/// The block-level Markdown that notes render: headings, lists, checklists, quotes, code and rules.
enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(String)
    case numbered(number: Int, text: String)
    /// `line` is the zero-based source line, so the preview can toggle it.
    case check(done: Bool, text: String, line: Int)
    case quote(String)
    case code(String)
    case divider
}

enum MarkdownParser {
    /// `keepsLineBreaks` keeps each line of a paragraph on its own line, as a task's plain notes (and
    /// Reminders) show them, rather than joining them the way Markdown does.
    static func blocks(_ source: String, keepsLineBreaks: Bool = false) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: keepsLineBreaks ? "\n" : " ")))
                paragraph = []
            }
        }

        let lines = source.components(separatedBy: "\n")
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("```") {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(rawLine)
                continue
            }

            if line.isEmpty {
                flush()
            } else if let check = checkItem(line) {
                flush()
                blocks.append(.check(done: check.done, text: check.text, line: index))
            } else if line.hasPrefix("### ") {
                flush()
                blocks.append(.heading(level: 3, text: String(line.dropFirst(4))))
            } else if line.hasPrefix("## ") {
                flush()
                blocks.append(.heading(level: 2, text: String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                flush()
                blocks.append(.heading(level: 1, text: String(line.dropFirst(2))))
            } else if line == "---" || line == "***" {
                flush()
                blocks.append(.divider)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else if line.hasPrefix("> ") {
                flush()
                blocks.append(.quote(String(line.dropFirst(2))))
            } else if let item = numberedItem(line) {
                flush()
                blocks.append(.numbered(number: item.number, text: item.text))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        return blocks
    }

    /// Flips the checkbox on a zero-based source line, leaving everything else untouched.
    static func toggleCheck(in source: String, line: Int) -> String {
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(line) else { return source }
        if let range = lines[line].range(of: "[ ]") {
            lines[line].replaceSubrange(range, with: "[x]")
        } else if let range = lines[line].range(of: "[x]", options: .caseInsensitive) {
            lines[line].replaceSubrange(range, with: "[ ]")
        }
        return lines.joined(separator: "\n")
    }

    private static func checkItem(_ line: String) -> (done: Bool, text: String)? {
        for marker in ["- ", "* "] where line.hasPrefix(marker) {
            let rest = line.dropFirst(2)
            if rest.hasPrefix("[ ] ") { return (false, String(rest.dropFirst(4))) }
            if rest.lowercased().hasPrefix("[x] ") { return (true, String(rest.dropFirst(4))) }
        }
        return nil
    }

    private static func numberedItem(_ line: String) -> (number: Int, text: String)? {
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        return (number, String(rest.dropFirst(2)))
    }
}
