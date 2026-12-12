import AppKit

/// The note editor's text view: a TextKit 2 NSTextView whose formatting commands go through `RichDocument`.
final class RichTextView: NSTextView {
    /// Builds the text view inside a scroll view, ready to drop into an NSViewRepresentable.
    static func makeScrollable() -> (scrollView: NSScrollView, textView: RichTextView) {
        let textView = RichTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 20, height: 16)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.typingAttributes = RichTextStyler.typingAttributes(for: .paragraph)
        // Writing Tools may only hand back plain words: its rich results could carry tables, and a table
        // style in the storage makes AppKit drop back to TextKit 1, which draws no list markers.
        textView.allowedWritingToolsResultOptions = [.plainText]
        textView.setAccessibilityLabel("Note text")
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        return (scrollView, textView)
    }

    // MARK: Document in and out

    /// The empty last line has no characters to carry a style, so its kind is read from the typing
    /// attributes, and only while the caret is actually there.
    var document: RichDocument {
        guard let storage = textStorage else { return RichDocument() }
        let caret = selectedRange()
        let caretAtEnd = caret.length == 0 && caret.location == storage.length
        return RichTextStyler.document(from: storage, trailing: caretAtEnd ? typingAttributes : nil)
    }

    /// Replaces everything: another note is opened, or the open note was changed from outside the editor
    /// (then `caret` is where the caret was, so it does not jump to the top). Not undoable.
    func load(_ document: RichDocument, caret: Int = 0) {
        let document = document.withCarrierParagraph()
        textStorage?.setAttributedString(RichTextStyler.attributedString(for: document))
        undoManager?.removeAllActions()
        setSelectedRange(NSRange(location: min(max(caret, 0), textStorage?.length ?? 0), length: 0))
        syncTypingAttributes(with: document)
    }

    /// Re-styles the existing text from `document`, which must have the same characters. Undoable.
    func apply(_ document: RichDocument) {
        guard let storage = textStorage else { return }
        let styled = RichTextStyler.attributedString(for: document)
        guard styled.string == storage.string else { return }
        let full = NSRange(location: 0, length: storage.length)
        if full.length > 0 {
            guard shouldChangeText(in: full, replacementString: nil) else { return }
            storage.beginEditing()
            styled.enumerateAttributes(in: full) { attributes, range, _ in storage.setAttributes(attributes, range: range) }
            storage.endEditing()
            didChangeText()
        }
        syncTypingAttributes(with: document)
    }

    /// Typing continues in the caret's block and with the marks of the character before it.
    private func syncTypingAttributes(with document: RichDocument) {
        let caret = selectedRange()
        guard caret.length == 0, let index = document.blockIndex(at: caret.location) else { return }
        let block = document.blocks[index]
        // Reuse the paragraph's own style so a list item keeps its NSTextList (and its numbering).
        var style: NSParagraphStyle?
        if let storage = textStorage {
            if caret.location < storage.length {
                style = storage.attribute(.paragraphStyle, at: caret.location, effectiveRange: nil) as? NSParagraphStyle
            } else if !block.text.isEmpty {
                style = storage.attribute(.paragraphStyle, at: storage.length - 1, effectiveRange: nil) as? NSParagraphStyle
            }
        }
        if let existing = style, RichTextStyler.kind(of: existing) != block.kind { style = nil }
        typingAttributes = RichTheme.attributes(kind: block.kind, marks: document.marks(in: caret), paragraphStyle: style)
    }

    // MARK: Commands

    /// The kind of the paragraph the caret (or the start of the selection) is in, read from that one
    /// paragraph. Used on every key press and caret move, where reading the whole `document` would
    /// make a long note slow to type in.
    var caretKind: RichBlock.Kind {
        guard let storage = textStorage else { return .paragraph }
        let location = selectedRange().location
        func kind(at index: Int) -> RichBlock.Kind {
            RichTextStyler.kind(of: storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)
        }
        if location < storage.length { return kind(at: location) }
        if location > 0, (storage.string as NSString).character(at: location - 1) != 0x0A { return kind(at: location - 1) }
        // The empty last line has no characters; its kind is in the typing attributes while the caret is there.
        return selectedRange().length == 0 ? RichTextStyler.kind(of: typingAttributes[.paragraphStyle] as? NSParagraphStyle) : .paragraph
    }

    /// True when the caret sits before the first character of its paragraph.
    private var caretIsAtParagraphStart: Bool {
        let caret = selectedRange()
        guard caret.length == 0, let storage = textStorage else { return false }
        return caret.location == 0 || (storage.string as NSString).character(at: caret.location - 1) == 0x0A
    }

    /// What the formatting bar should light up for the current selection.
    var selectionState: (marks: RichMarks, kind: RichBlock.Kind) {
        let range = selectedRange()
        let kind = caretKind
        let marks = range.length > 0 ? document.marks(in: range) : RichTextStyler.marks(of: typingAttributes, kind: kind)
        return (marks, kind)
    }

    func toggle(_ mark: RichMarks) {
        guard isEditable else { return }
        let range = selectedRange()
        if range.length > 0 {
            apply(document.toggling(mark, in: range))
        } else {
            let style = typingAttributes[.paragraphStyle] as? NSParagraphStyle
            let kind = RichTextStyler.kind(of: style)
            let marks = RichTextStyler.marks(of: typingAttributes, kind: kind).symmetricDifference(mark)
            typingAttributes = RichTheme.attributes(kind: kind, marks: marks, paragraphStyle: style)
        }
        onStateChange?()
    }

    func setKind(_ kind: RichBlock.Kind) {
        guard isEditable else { return }
        let caret = selectedRange()
        // AppKit drops text lists from the typing attributes of the empty last line, so a list item
        // there needs a newline of its own to carry the style (AppKit does the same on Return).
        if RichTheme.marker(kind) != nil, caret.length == 0, caret.location == (textStorage?.length ?? 0),
           document.blocks.last?.text.isEmpty ?? true {
            insertText(NSAttributedString(string: "\n", attributes: typingAttributes), replacementRange: caret)
            setSelectedRange(caret)
        }
        apply(document.settingKind(kind, in: selectedRange()))
        onStateChange?()
    }

    func toggleCheck(at blockIndex: Int) {
        guard isEditable else { return }
        apply(document.togglingCheck(at: blockIndex))
        onStateChange?()
    }

    /// Puts blocks in as new paragraphs after the caret's block (or at the end): transcripts, assistant output.
    func insert(_ blocks: [RichBlock]) {
        guard isEditable, !blocks.isEmpty, let storage = textStorage else { return }
        let document = self.document
        let caret = selectedRange()
        let index = document.blockIndex(at: NSMaxRange(caret)) ?? max(document.blocks.count - 1, 0)
        let end = document.blocks.isEmpty ? 0 : NSMaxRange(document.range(ofBlock: index))
        let piece = NSMutableAttributedString(attributedString: RichTextStyler.attributedString(for: RichDocument(blocks: blocks)))
        let onEmptyLine = document.blocks.isEmpty || document.blocks[index].text.isEmpty
        if !onEmptyLine { piece.insert(NSAttributedString(string: "\n", attributes: storage.length > 0 ? storage.attributes(at: max(end - 1, 0), effectiveRange: nil) : typingAttributes), at: 0) }
        insertText(piece, replacementRange: NSRange(location: end, length: 0))
    }

    /// Ticks the checklist item the caret is in.
    func toggleCheckAtCaret() {
        let document = self.document
        guard let index = document.blockIndex(at: selectedRange().location) else { return }
        toggleCheck(at: index)
    }

    /// Called after a command changes what the formatting bar should show.
    var onStateChange: (() -> Void)?

    // MARK: Editing behaviour

    override func didChangeText() {
        super.didChangeText()
        // Deleting everything would otherwise leave the next character styled like the last one deleted.
        if textStorage?.length == 0 { typingAttributes = RichTextStyler.typingAttributes(for: .paragraph) }
        if changesParagraphs {
            changesParagraphs = false
            restyleQuietly()
        }
    }

    // MARK: Keeping what is on screen the same as what is saved

    /// Set while an edit that joins or brings in whole paragraphs is under way.
    private var changesParagraphs = false

    /// Deleting or typing over a paragraph break joins two paragraphs. AppKit gives the joined paragraph the
    /// first one's paragraph style but leaves the second one's fonts and colours as they were, and its Undo
    /// does not bring the second one's style back. So the paragraphs' attributes are recorded for Undo first,
    /// and `didChangeText` restyles the result. Pasted paragraphs are restyled the same way.
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let replacementString, let storage = textStorage, affectedCharRange.location != NSNotFound,
           NSMaxRange(affectedCharRange) <= storage.length, undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            let text = storage.string as NSString
            if text.substring(with: affectedCharRange).contains("\n") {
                changesParagraphs = true
                // One character further, so the paragraph after the break (the one that loses its style) is covered.
                let reach = NSRange(location: affectedCharRange.location, length: min(affectedCharRange.length + 1, storage.length - affectedCharRange.location))
                if super.shouldChangeText(in: text.paragraphRange(for: reach), replacementString: nil) { super.didChangeText() }
            } else if replacementString.contains("\n"), replacementString.contains(where: { $0 != "\n" }) {
                changesParagraphs = true  // pasted paragraphs; a bare Return is left to AppKit
            }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    /// Gives every character the look its block and marks call for, without touching the text, the
    /// selection or the undo stack. What is saved is always read from paragraph styles and font traits,
    /// so this only ever changes how the text looks, never what it means.
    func restyleQuietly() {
        guard let storage = textStorage, storage.length > 0, !hasMarkedText() else { return }
        let styled = RichTextStyler.attributedString(for: document)
        guard styled.string == storage.string else { return }
        storage.beginEditing()
        styled.enumerateAttributes(in: NSRange(location: 0, length: styled.length)) { attributes, range, _ in
            storage.setAttributes(attributes, range: range)
        }
        storage.endEditing()
        // Restyling makes new NSTextList objects. Typing into an empty item must join the list that is
        // now in the text, or its number would start again at 1.
        let caret = selectedRange()
        if caret.length == 0, caret.location < storage.length,
           let style = storage.attribute(.paragraphStyle, at: caret.location, effectiveRange: nil) {
            typingAttributes[.paragraphStyle] = style
        }
    }

    /// The text view's own menu, without "Layout Orientation": notes have no vertical text. A note that
    /// can be typed in also gets a Format submenu at the top, with what the formatting bar does.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        for item in menu?.items ?? [] where item.submenu?.items.contains(where: { $0.action == #selector(changeLayoutOrientation(_:)) }) == true {
            menu?.removeItem(item)
        }
        if isEditable, let menu {
            let format = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
            format.submenu = formatMenu()
            menu.insertItem(format, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        return menu
    }

    /// The right-click Format submenu; nil marks a separator.
    static let formatMenuItems: [(title: String, action: NoteFormatAction)?] = [
        ("Bold", .mark(.bold)), ("Italic", .mark(.italic)), ("Underline", .mark(.underline)),
        ("Strikethrough", .mark(.strikethrough)), ("Highlight", .mark(.highlight)), ("Monospaced", .mark(.code)),
        nil,
        ("Title", .kind(.heading1)), ("Heading", .kind(.heading2)), ("Subheading", .kind(.heading3)), ("Body", .kind(.paragraph)),
        nil,
        ("Bulleted List", .kind(.bullet)), ("Numbered List", .kind(.numbered)), ("Checklist", .kind(.todo)), ("Quote", .kind(.quote)),
    ]

    private func formatMenu() -> NSMenu {
        let menu = NSMenu(title: "Format")
        let state = selectionState
        for (index, entry) in Self.formatMenuItems.enumerated() {
            guard let entry else {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: entry.title, action: #selector(formatFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            switch entry.action {
            case .mark(let mark): item.state = state.marks.contains(mark) ? .on : .off
            case .kind(let kind): item.state = state.kind == kind || (kind == .todo && state.kind == .done) ? .on : .off
            case .toggleCheck: break
            }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func formatFromMenu(_ sender: NSMenuItem) {
        guard Self.formatMenuItems.indices.contains(sender.tag), let entry = Self.formatMenuItems[sender.tag] else { return }
        perform(entry.action)
    }

    /// One formatting command, from the bar, the Format menu or the right-click menu. Choosing the style
    /// a paragraph already has (Title on a title) leaves it alone; choosing its list again ends the list.
    func perform(_ action: NoteFormatAction) {
        switch action {
        case .mark(let mark):
            toggle(mark)
        case .kind(let kind):
            let isStyle = [.paragraph, .heading1, .heading2, .heading3].contains(kind)
            if isStyle, caretKind == kind { return }
            setKind(kind)
        case .toggleCheck:
            toggleCheckAtCaret()
        }
    }

    /// Backspace at the start of a heading, list item or quote turns it back into a paragraph first.
    override func deleteBackward(_ sender: Any?) {
        if caretIsAtParagraphStart, caretKind != .paragraph {
            setKind(.paragraph)
            return
        }
        super.deleteBackward(sender)
    }

    /// Lists are one level deep, so Tab must not nest an item (the nesting would be lost on reload).
    override func insertTab(_ sender: Any?) {
        if RichTheme.marker(caretKind) != nil { return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if RichTheme.marker(caretKind) != nil { return }
        super.insertBacktab(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEditable, window?.firstResponder === self, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
        switch (flags, key) {
        case (.command, "b"): toggle(.bold)
        case (.command, "i"): toggle(.italic)
        case (.command, "u"): toggle(.underline)
        case ([.command, .shift], "x"): toggle(.strikethrough)
        case ([.command, .shift], "h"): toggle(.highlight)
        case ([.command, .shift], "7"): setKind(.bullet)
        case ([.command, .shift], "9"): setKind(.numbered)
        case ([.command, .shift], "l"): setKind(.todo)
        case ([.command, .shift], "u"): toggleCheckAtCaret()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func insertNewline(_ sender: Any?) {
        let previousKind = caretKind
        super.insertNewline(sender)
        guard previousKind.isHeading || previousKind == .done else { return }
        var after = document
        guard let index = after.blockIndex(at: selectedRange().location) else { return }
        if previousKind == .done, after.blocks[index].kind == .done {
            after.blocks[index].kind = .todo  // a new item starts unticked
        } else if previousKind.isHeading, after.blocks[index].text.isEmpty {
            after.blocks[index].kind = .paragraph  // body text follows a heading
        } else {
            return
        }
        apply(after)
    }

    // MARK: Copy, paste and drop

    /// Dayfold's own flavour: the selected blocks as JSON. RTF cannot carry the checklist and quote
    /// markers (non-ASCII list markers come back empty) or heading levels, so copying inside Dayfold uses this.
    static let blocksPasteboardType = NSPasteboard.PasteboardType("app.dayfold.rich-blocks")
    // NSTextView still asks for the pre-UTI names ("NeXT Rich Text Format v1.0 pasteboard type"), not `.rtf`.
    private static let rtfTypes: Set<NSPasteboard.PasteboardType> = [.rtf, NSPasteboard.PasteboardType("NeXT Rich Text Format v1.0 pasteboard type")]
    private static let stringTypes: Set<NSPasteboard.PasteboardType> = [.string, NSPasteboard.PasteboardType("NSStringPboardType")]

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        let types = super.writablePasteboardTypes
        return types.isEmpty ? types : [Self.blocksPasteboardType] + types
    }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == Self.blocksPasteboardType else { return super.writeSelection(to: pboard, type: type) }
        guard let storage = textStorage, selectedRange().length > 0,
              let data = try? JSONEncoder().encode(RichTextStyler.document(from: storage.attributedSubstring(from: selectedRange()))) else { return false }
        return pboard.setData(data, forType: type)
    }

    /// Dayfold's blocks, RTF and plain text only: no pictures, files, RTFD or HTML.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [Self.blocksPasteboardType] + super.readablePasteboardTypes.filter { Self.rtfTypes.contains($0) || Self.stringTypes.contains($0) }
    }

    /// Paste and drop both come through here. Rich text from elsewhere is restyled in Dayfold's own fonts
    /// and colours, keeping only the formatting notes support.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == Self.blocksPasteboardType, let data = pboard.data(forType: type), let pasted = try? JSONDecoder().decode(RichDocument.self, from: data) {
            insertPasted(pasted)
            return true
        }
        if Self.rtfTypes.contains(type), let data = pboard.data(forType: .rtf), let foreign = NSAttributedString(rtf: data, documentAttributes: nil) {
            insertPasted(RichTextStyler.foreignDocument(foreign))
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }

    /// A single pasted paragraph joins the block it lands in; several keep their own kinds.
    private func insertPasted(_ pasted: RichDocument) {
        let piece: NSAttributedString
        if pasted.blocks.count == 1, let block = pasted.blocks.first {
            let style = typingAttributes[.paragraphStyle] as? NSParagraphStyle
            let kind = RichTextStyler.kind(of: style)
            let line = NSMutableAttributedString()
            for run in block.runs {
                line.append(NSAttributedString(string: run.text, attributes: RichTheme.attributes(kind: kind, marks: run.marks, link: run.link, paragraphStyle: style)))
            }
            piece = line
        } else {
            piece = RichTextStyler.attributedString(for: pasted)
        }
        insertText(piece, replacementRange: selectedRange())
    }

    // MARK: Ticking with the mouse

    /// The checklist block whose marker sits under `point` (in this view's coordinates), if any.
    func checkBlockIndex(at point: NSPoint) -> Int? {
        guard let layoutManager = textLayoutManager, let content = textContentStorage else { return nil }
        let origin = textContainerOrigin
        let inContainer = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        // Restyling invalidates layout; without this the fragment under a point can be a stale estimate.
        // Only what is on screen is laid out: the whole of a long note would take too long for a click.
        layoutManager.ensureLayout(for: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y))
        guard let fragment = layoutManager.textLayoutFragment(for: inContainer),
              let firstLine = fragment.textLineFragments.first else { return nil }
        let frame = fragment.layoutFragmentFrame
        let line = firstLine.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY)
        // TextKit 2 lays the marker out as a "\t<marker>\t" prefix of the first line. Everything left of
        // the real text on that line is the tick target; a click on the text places the caret as usual.
        let lineText = (firstLine.attributedString.string as NSString).substring(with: firstLine.characterRange)
        var textStart: CGFloat = 36
        if lineText.hasPrefix("\t"), let secondTab = lineText.dropFirst().firstIndex(of: "\t") {
            let prefixLength = lineText.utf16.distance(from: lineText.utf16.startIndex, to: secondTab) + 1
            textStart = firstLine.locationForCharacter(at: firstLine.characterRange.location + prefixLength).x
        }
        guard inContainer.y >= line.minY, inContainer.y <= line.maxY, inContainer.x < frame.minX + textStart else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        let document = self.document
        guard let index = document.blockIndex(at: offset), document.blocks[index].kind.isCheck else { return nil }
        return index
    }

    override func mouseDown(with event: NSEvent) {
        if isEditable, let index = checkBlockIndex(at: convert(event.locationInWindow, from: nil)) {
            toggleCheck(at: index)
            return
        }
        super.mouseDown(with: event)
    }
}
