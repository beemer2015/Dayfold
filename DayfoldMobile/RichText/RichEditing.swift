import Foundation

/// What typing, Return, deleting and pasting do to a document, for the iPhone and iPad note editor.
/// Offsets are UTF-16, in `plainText`.
extension RichDocument {
    struct Edited: Equatable {
        var document: RichDocument
        var caret: Int
    }

    /// Typing `text` over `range`. A line break starts a new paragraph; the rest joins the block it lands in.
    func typing(_ text: String, over range: NSRange, marks: RichMarks) -> RichDocument {
        if text == "\n" { return breakingLine(in: range).document }
        if text.isEmpty {
            let rest = deleting(range)
            // With everything gone, a note of several paragraphs doesn't keep the first one's kind.
            return blocks.count > 1 && rest.plainText.isEmpty ? RichDocument(blocks: [RichBlock()]) : rest
        }
        if text.contains("\n") {
            // Several lines at once: dictation, or a text replacement.
            let lines = text.components(separatedBy: "\n").map { RichBlock(.paragraph, $0.isEmpty ? [] : [RichRun($0, marks)]) }
            return pasting(RichDocument(blocks: lines), over: range).document
        }
        var copy = blocks.isEmpty ? RichDocument(blocks: [RichBlock()]) : deleting(range)
        guard let index = copy.blockIndex(at: range.location) else { return copy }
        let (head, tail) = copy.blocks[index].split(at: range.location - copy.range(ofBlock: index).location)
        // Inside a link, or in place of one, the text stays part of it.
        let replaced = excerpt(range).blocks.flatMap(\.runs)
        let link = replaced.isEmpty
            ? head.runs.last?.link.flatMap { $0 == tail.runs.first?.link ? $0 : nil }
            : replaced[0].link.flatMap { link in replaced.allSatisfy { $0.link == link } ? link : nil }
        copy.blocks[index] = RichBlock(head.kind, head.runs + [RichRun(text, marks, link: link)] + tail.runs).normalized()
        return copy
    }

    /// Return over `range`. A list carries on, a ticked item is followed by an unticked one, body text
    /// follows a heading, and Return in an empty list item ends the list.
    func breakingLine(in range: NSRange) -> Edited {
        guard !blocks.isEmpty else { return Edited(document: RichDocument(blocks: [RichBlock(), RichBlock()]), caret: 1) }
        var copy = typing("", over: range, marks: [])
        let caret = range.location
        guard let index = copy.blockIndex(at: caret) else { return Edited(document: copy, caret: caret) }
        let block = copy.blocks[index]
        if range.length == 0, block.text.isEmpty, block.kind != .paragraph {
            copy.blocks[index].kind = .paragraph
            return Edited(document: copy, caret: caret)
        }
        let (head, tail) = block.split(at: caret - copy.range(ofBlock: index).location)
        var next = tail
        if block.kind == .done { next.kind = .todo }
        if block.kind.isHeading, tail.text.isEmpty { next.kind = .paragraph }
        copy.blocks.replaceSubrange(index...index, with: [head, next])
        return Edited(document: copy, caret: caret + 1)
    }

    /// Takes the characters in `range` out. Paragraphs that are joined by it keep the first one's kind.
    func deleting(_ range: NSRange) -> RichDocument {
        guard range.length > 0, let first = blockIndex(at: range.location), let last = blockIndex(at: NSMaxRange(range)) else { return self }
        var copy = self
        let head = blocks[first].split(at: range.location - self.range(ofBlock: first).location).head
        let tail = blocks[last].split(at: NSMaxRange(range) - self.range(ofBlock: last).location).tail
        copy.blocks.replaceSubrange(first...last, with: [RichBlock(head.kind, head.runs + tail.runs).normalized()])
        return copy
    }

    /// Pastes over `range`. One pasted paragraph joins the block it lands in; several keep their own kinds.
    func pasting(_ pasted: RichDocument, over range: NSRange) -> Edited {
        guard !pasted.blocks.isEmpty else { return Edited(document: self, caret: NSMaxRange(range)) }
        var copy = blocks.isEmpty ? RichDocument(blocks: [RichBlock()]) : deleting(range)
        guard let index = copy.blockIndex(at: range.location) else { return Edited(document: copy, caret: range.location) }
        let (head, tail) = copy.blocks[index].split(at: range.location - copy.range(ofBlock: index).location)
        let length = pasted.plainText.utf16.count
        if pasted.blocks.count == 1 {
            copy.blocks[index] = RichBlock(head.kind, head.runs + pasted.blocks[0].runs + tail.runs).normalized()
        } else {
            var middle = pasted.blocks
            // The first pasted line joins what is before the caret, and what was after it joins the last.
            if !head.text.isEmpty { middle[0] = RichBlock(head.kind, head.runs + middle[0].runs).normalized() }
            middle[middle.count - 1] = RichBlock(middle[middle.count - 1].kind, middle[middle.count - 1].runs + tail.runs).normalized()
            copy.blocks.replaceSubrange(index...index, with: middle)
        }
        return Edited(document: copy, caret: range.location + length)
    }

    /// Puts whole paragraphs in after the one at `offset`, or in its place if that one is empty.
    func inserting(_ added: [RichBlock], after offset: Int) -> Edited {
        guard !added.isEmpty else { return Edited(document: self, caret: offset) }
        var copy = self
        guard let index = blockIndex(at: offset) else {
            copy.blocks = added
            return Edited(document: copy, caret: copy.plainText.utf16.count)
        }
        let replacesEmpty = blocks[index].text.isEmpty
        copy.blocks.replaceSubrange(replacesEmpty ? index..<(index + 1) : (index + 1)..<(index + 1), with: added)
        let last = (replacesEmpty ? index : index + 1) + added.count - 1
        return Edited(document: copy, caret: NSMaxRange(copy.range(ofBlock: last)))
    }

    /// The characters in `range`, as blocks of their own.
    func excerpt(_ range: NSRange) -> RichDocument {
        guard range.length > 0, let first = blockIndex(at: range.location), let last = blockIndex(at: NSMaxRange(range)) else { return RichDocument() }
        var part = Array(blocks[first...last])
        // From the end, so that the first cut doesn't move the second.
        part[part.count - 1] = part[part.count - 1].split(at: NSMaxRange(range) - self.range(ofBlock: last).location).head
        part[0] = part[0].split(at: range.location - self.range(ofBlock: first).location).tail
        return RichDocument(blocks: part)
    }

    /// The place of each block in its numbered list, for the blocks that are in one.
    var ordinals: [Int?] {
        var number = 0
        return blocks.map { block in
            number = block.kind == .numbered ? number + 1 : 0
            return number > 0 ? number : nil
        }
    }
}

extension RichBlock {
    /// Everything before and after a UTF-16 offset within the block, both of its kind.
    func split(at offset: Int) -> (head: RichBlock, tail: RichBlock) {
        var head: [RichRun] = [], tail: [RichRun] = []
        var position = 0
        for run in runs {
            let text = run.text as NSString
            let cut = min(max(offset - position, 0), text.length)
            position += text.length
            if cut > 0 { head.append(RichRun(text.substring(to: cut), run.marks, link: run.link)) }
            if cut < text.length { tail.append(RichRun(text.substring(from: cut), run.marks, link: run.link)) }
        }
        return (RichBlock(kind, head).normalized(), RichBlock(kind, tail).normalized())
    }
}
