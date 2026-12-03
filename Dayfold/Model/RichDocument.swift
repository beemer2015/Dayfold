import Foundation

/// Character-level formatting. Stored as an integer so unknown future bits survive a round trip.
struct RichMarks: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int
    static let bold = RichMarks(rawValue: 1 << 0)
    static let italic = RichMarks(rawValue: 1 << 1)
    static let underline = RichMarks(rawValue: 1 << 2)
    static let strikethrough = RichMarks(rawValue: 1 << 3)
    static let highlight = RichMarks(rawValue: 1 << 4)
    static let code = RichMarks(rawValue: 1 << 5)
}

struct RichRun: Codable, Hashable, Sendable {
    var text: String
    var marks: RichMarks = []
    var link: String?

    init(_ text: String, _ marks: RichMarks = [], link: String? = nil) {
        self.text = text
        self.marks = marks
        self.link = link
    }

    private enum CodingKeys: String, CodingKey { case text = "t", marks = "m", link = "l" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        marks = try c.decodeIfPresent(RichMarks.self, forKey: .marks) ?? []
        link = try c.decodeIfPresent(String.self, forKey: .link)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        if !marks.isEmpty { try c.encode(marks, forKey: .marks) }
        try c.encodeIfPresent(link, forKey: .link)
    }
}

struct RichBlock: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case paragraph, heading1, heading2, heading3, bullet, numbered, todo, done, quote

        /// A kind written by a newer build decodes as a plain paragraph instead of failing the whole file.
        init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .paragraph
        }

        var isHeading: Bool { self == .heading1 || self == .heading2 || self == .heading3 }
        var isCheck: Bool { self == .todo || self == .done }
        var isListItem: Bool { self == .bullet || self == .numbered || isCheck }
    }

    var kind: Kind = .paragraph
    var runs: [RichRun] = []

    init(_ kind: Kind = .paragraph, _ runs: [RichRun] = []) {
        self.kind = kind
        self.runs = runs
    }

    init(_ kind: Kind, _ text: String) { self.init(kind, text.isEmpty ? [] : [RichRun(text)]) }

    private enum CodingKeys: String, CodingKey { case kind = "k", runs = "r" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .paragraph
        runs = try c.decodeIfPresent([RichRun].self, forKey: .runs) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if kind != .paragraph { try c.encode(kind, forKey: .kind) }
        if !runs.isEmpty { try c.encode(runs, forKey: .runs) }
    }

    var text: String { runs.map(\.text).joined() }
    var utf16Count: Int { runs.reduce(0) { $0 + $1.text.utf16.count } }

    /// Drops empty runs and joins neighbours that are formatted alike.
    func normalized() -> RichBlock {
        var out: [RichRun] = []
        for run in runs where !run.text.isEmpty {
            if let last = out.last, last.marks == run.marks, last.link == run.link {
                out[out.count - 1].text += run.text
            } else {
                out.append(run)
            }
        }
        return RichBlock(kind, out)
    }

    /// Applies `change` to the marks of every character in `range` (UTF-16 offsets within this block).
    func mappingMarks(in range: NSRange, _ change: (inout RichMarks) -> Void) -> RichBlock {
        var out: [RichRun] = []
        var offset = 0
        for run in runs {
            let ns = run.text as NSString
            let runRange = NSRange(location: offset, length: ns.length)
            offset += ns.length
            let hit = NSIntersectionRange(runRange, range)
            guard hit.length > 0 else { out.append(run); continue }
            let local = NSRange(location: hit.location - runRange.location, length: hit.length)
            if local.location > 0 { out.append(RichRun(ns.substring(to: local.location), run.marks, link: run.link)) }
            var marks = run.marks
            change(&marks)
            out.append(RichRun(ns.substring(with: local), marks, link: run.link))
            if NSMaxRange(local) < ns.length { out.append(RichRun(ns.substring(from: NSMaxRange(local)), run.marks, link: run.link)) }
        }
        return RichBlock(kind, out).normalized()
    }
}

/// A note's formatted content: one block per paragraph. The editor's text is the blocks' text joined by "\n".
struct RichDocument: Codable, Hashable, Sendable {
    var blocks: [RichBlock] = []

    init(blocks: [RichBlock] = []) { self.blocks = blocks }

    /// Plain words as body paragraphs, one per non-empty line. Nothing is read as markup.
    init(plainText: String) {
        let lines = plainText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        self.init(blocks: lines.filter { !$0.isEmpty }.map { RichBlock(.paragraph, $0) })
    }

    private enum CodingKeys: String, CodingKey { case blocks }

    /// Never throws: a value this build cannot read becomes an empty document rather than making the
    /// whole planner file unreadable. `Note.usableRich` then falls back to the Markdown in `body`.
    init(from decoder: Decoder) {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        blocks = (try? c?.decodeIfPresent([RichBlock].self, forKey: .blocks)) ?? []
    }

    /// Text only, one line per block: what search and list snippets read.
    var plainText: String { blocks.map(\.text).joined(separator: "\n") }

    var isBlank: Bool { blocks.allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

    func normalized() -> RichDocument { RichDocument(blocks: blocks.map { $0.normalized() }) }

    /// Where block `index` sits in `plainText`, in UTF-16 units, without its trailing newline.
    func range(ofBlock index: Int) -> NSRange {
        var location = 0
        for block in blocks.prefix(index) { location += block.utf16Count + 1 }
        return NSRange(location: location, length: blocks[index].utf16Count)
    }

    /// The block holding a UTF-16 offset. An offset on a newline belongs to the block before it.
    func blockIndex(at offset: Int) -> Int? {
        var location = 0
        for (index, block) in blocks.enumerated() {
            let end = location + block.utf16Count
            if offset <= end { return index }
            location = end + 1
        }
        return blocks.isEmpty ? nil : blocks.count - 1
    }

    /// Blocks touched by a selection. An empty selection touches the block the caret is in.
    func blockIndices(in range: NSRange) -> ClosedRange<Int>? {
        guard let first = blockIndex(at: range.location) else { return nil }
        // A selection that ends just after a newline does not include the next block.
        let endOffset = range.length > 0 ? NSMaxRange(range) - 1 : range.location
        let last = max(first, blockIndex(at: endOffset) ?? first)
        return first...last
    }

    /// Marks shared by every character in `range`; for an empty range, the marks typing would continue with.
    func marks(in range: NSRange) -> RichMarks {
        guard let indices = blockIndices(in: range) else { return [] }
        if range.length == 0 {
            let blockRange = self.range(ofBlock: indices.lowerBound)
            let local = range.location - blockRange.location
            var offset = 0
            var result: RichMarks = []
            for run in blocks[indices.lowerBound].runs {
                result = run.marks
                offset += run.text.utf16.count
                if offset >= max(local, 1) { break }
            }
            return result
        }
        var common: RichMarks?
        for index in indices {
            let blockRange = self.range(ofBlock: index)
            var offset = blockRange.location
            for run in blocks[index].runs {
                let runRange = NSRange(location: offset, length: run.text.utf16.count)
                offset += runRange.length
                if NSIntersectionRange(runRange, range).length > 0 { common = common.map { $0.intersection(run.marks) } ?? run.marks }
            }
        }
        return common ?? []
    }

    /// Turns a mark on for the whole range, or off if every character already has it.
    func toggling(_ mark: RichMarks, in range: NSRange) -> RichDocument {
        guard range.length > 0, let indices = blockIndices(in: range) else { return self }
        let turnOn = !marks(in: range).contains(mark)
        var copy = self
        for index in indices {
            let blockRange = self.range(ofBlock: index)
            let hit = NSIntersectionRange(blockRange, range)
            guard hit.length > 0 else { continue }
            let local = NSRange(location: hit.location - blockRange.location, length: hit.length)
            copy.blocks[index] = blocks[index].mappingMarks(in: local) { if turnOn { $0.insert(mark) } else { $0.remove(mark) } }
        }
        return copy
    }

    /// Gives the touched blocks a kind, or turns them back into paragraphs if they all have it already.
    func settingKind(_ kind: RichBlock.Kind, in range: NSRange) -> RichDocument {
        guard let indices = blockIndices(in: range) else { return self }
        func matches(_ block: RichBlock) -> Bool { block.kind == kind || (kind == .todo && block.kind == .done) }
        let allMatch = indices.allSatisfy { matches(blocks[$0]) }
        var copy = self
        for index in indices {
            if allMatch { copy.blocks[index].kind = .paragraph } else if !matches(blocks[index]) { copy.blocks[index].kind = kind }
        }
        return copy
    }

    /// Ticks or unticks a checklist item. Other kinds are left alone.
    func togglingCheck(at index: Int) -> RichDocument {
        guard blocks.indices.contains(index), blocks[index].kind.isCheck else { return self }
        var copy = self
        copy.blocks[index].kind = blocks[index].kind == .todo ? .done : .todo
        return copy
    }

    /// The editor cannot show a list marker on a last line that has no characters, so a document ending
    /// in an empty list item gets an empty paragraph after it. Its newline then carries the item's style.
    func withCarrierParagraph() -> RichDocument {
        guard let last = blocks.last, last.text.isEmpty, last.kind.isListItem || last.kind == .quote else { return self }
        return RichDocument(blocks: blocks + [RichBlock()])
    }

    var checkCounts: (done: Int, total: Int) {
        (blocks.filter { $0.kind == .done }.count, blocks.filter { $0.kind.isCheck }.count)
    }
}
