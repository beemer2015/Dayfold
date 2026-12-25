import UIKit

/// The iPhone and iPad note editor's text view, the counterpart of the Mac's of the same name.
///
/// Every key goes through to UITextView. Turning one down in `shouldChangeTextIn` leaves the keyboard with a
/// wrong idea of the text, and its next autocorrections replace words they shouldn't. What an edit means for
/// the paragraphs is worked out beforehand on the `RichDocument` (`planned`), and the text on screen is
/// brought into line afterwards. What the formatting bar, a tick or a paste does is worked out on the
/// document and then shown.
///
/// Undo is the editor's own too. UITextView's knows which characters came and went but not what kind of
/// paragraph they were in, so each step here goes back to the whole document as it was.
///
/// On screen every paragraph ends in a line break, the last one too. The break carries the paragraph's
/// kind, so an empty list item can have its bullet. The very last one isn't part of the note and can't be
/// selected.
final class RichTextView: UITextView {
    static func make() -> RichTextView {
        // Without a container of its own a text view lays out with TextKit 2, which `RichLayoutFragment` needs.
        // (`init(usingTextLayoutManager:)` says so outright, but leaves a Swift subclass's own properties unset.)
        let view = RichTextView(frame: .zero, textContainer: nil)
        assert(view.textLayoutManager != nil)
        view.setUp()
        return view
    }

    /// The text as blocks, always the same as what is on screen.
    private(set) var document = RichDocument(blocks: [RichBlock()])
    /// Called after anything the person did changed the text.
    var onChange: (() -> Void)?
    /// Called when what the formatting bar should show may have changed.
    var onStateChange: (() -> Void)?

    /// What the document will be once UITextView has made the edit it just asked about.
    private var planned: RichDocument?
    /// What to make of it after that, for a key that does something else here than write or delete a character.
    private var amended: RichDocument.Edited?
    /// What kind of edit that is, where the caret was, and whether Undo takes it back together with the one before.
    private var asked: (kind: EditKind, selection: NSRange, joins: Bool)?
    private enum EditKind { case typing, deleting, rewriting }
    private let history = UndoManager()
    /// The typing or deleting in progress, and where the caret has to be for the next key to belong to it.
    private var run: (kind: EditKind, caret: Int)?
    /// True while the keyboard is still working on a word, as in Japanese.
    private var isHalfWritten = false
    private var visibleHeight: CGFloat = 0
    /// The formatting the next typed character gets.
    private var typingMarks: RichMarks = []
    private let layout = LayoutDelegate()
    private let tickTap = TickTap()
    private var isShowing = false

    override var undoManager: UndoManager? { history }

    private func setUp() {
        textLayoutManager?.delegate = layout
        backgroundColor = .clear
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        isFindInteractionEnabled = true
        // Formatting is done with Dayfold's own menu and bar, which only offer what notes can keep.
        allowsEditingTextAttributes = false
        // Rich results from Writing Tools could carry tables, which notes can't.
        allowedWritingToolsResultOptions = .plainText
        pasteDelegate = self
        textDragInteraction?.isEnabled = false
        accessibilityLabel = "Note text"
        adjustsFontForContentSizeCategory = false  // done below, for every size the notes use
        setSideMargin(20)
        contentInset.bottom = 8  // between the line being typed and the bar or keyboard below it
        textStorage.setAttributedString(RichTextStyler.attributedString(for: RichTextStyler.lines(of: document)))
        tickTap.attach(to: self)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: RichTextView, _) in view.showAgain() }
        syncTyping()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        let isShorter = height < visibleHeight
        visibleHeight = height
        // Another keyboard can be taller; the line being typed stays above it.
        guard isShorter, isFirstResponder, let caret = selectedTextRange.map({ caretRect(for: $0.end) }), !caret.isNull, !caret.isInfinite else { return }
        scrollRectToVisible(caret.insetBy(dx: 0, dy: -8), animated: false)
    }

    func setSideMargin(_ margin: CGFloat) {
        let side = margin - textContainer.lineFragmentPadding
        let inset = UIEdgeInsets(top: 16, left: side, bottom: 16, right: side)
        if textContainerInset != inset { textContainerInset = inset }
    }

    // MARK: Document in and out

    /// Replaces everything: another note is opened, or the open one was changed from outside the editor
    /// (then `caret` is where the caret was). Can't be undone.
    func load(_ new: RichDocument, caret: Int = 0) {
        let new = new.normalized()
        show(new.blocks.isEmpty ? RichDocument(blocks: [RichBlock()]) : new)
        history.removeAllActions()
        run = nil
        select(NSRange(location: caret, length: 0))
    }

    /// Puts `new` on screen by rewriting only the paragraphs that differ, so a long note stays where it was scrolled to.
    private func show(_ new: RichDocument) {
        let old = RichTextStyler.lines(of: document), lines = RichTextStyler.lines(of: new)
        let (head, tail) = Self.sameEnds(old, lines)
        let range = NSRange(
            location: old.prefix(head).reduce(0) { $0 + $1.length },
            length: old[head..<(old.count - tail)].reduce(0) { $0 + $1.length }
        )
        document = new
        guard range.length > 0 || lines.count - tail > head else { return }
        let text = RichTextStyler.attributedString(for: lines[head..<(lines.count - tail)])
        isShowing = true
        defer { isShowing = false }
        if (textStorage.string as NSString).substring(with: range).isSame(as: text.string) {
            style(range.location, like: text)
        } else {
            inputDelegate?.textWillChange(self)
            textStorage.replaceCharacters(in: range, with: text)
            inputDelegate?.textDidChange(self)
        }
    }

    /// How many paragraphs two versions of the text have in common at the start, and at the end.
    private static func sameEnds(_ old: [RichTextStyler.Line], _ new: [RichTextStyler.Line]) -> (head: Int, tail: Int) {
        let shared = min(old.count, new.count)
        var head = 0
        while head < shared, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < shared - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        return (head, tail)
    }

    /// Gives the characters from `location` on the look they have in `text`. The characters themselves stay.
    private func style(_ location: Int, like text: NSAttributedString) {
        textStorage.beginEditing()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            textStorage.setAttributes(attributes, range: NSRange(location: location + range.location, length: range.length))
        }
        textStorage.endEditing()
    }

    /// Draws everything afresh, for a new text size.
    private func showAgain() {
        let caret = selectedRange
        isShowing = true
        textStorage.setAttributedString(RichTextStyler.attributedString(for: RichTextStyler.lines(of: document)))
        isShowing = false
        select(caret)
    }

    /// `range` without the line break that ends the last paragraph, which isn't part of the note.
    private func withinNote(_ range: NSRange) -> NSRange {
        let end = max(textStorage.length - 1, 0)
        let start = min(range.location, end)
        return NSRange(location: start, length: min(NSMaxRange(range), end) - start)
    }

    private func select(_ range: NSRange) {
        let range = withinNote(range)
        isShowing = true
        if selectedRange != range { selectedRange = range }
        isShowing = false
        syncTyping()
    }

    /// One edit made by Dayfold itself, as one step for Undo.
    private func change(to new: RichDocument, selection: NSRange) {
        let before = document, caret = selectedRange
        guard new != before || selection != caret else { return }
        show(new)
        select(selection)
        run = nil
        history.registerUndo(withTarget: self) { $0.change(to: before, selection: caret) }
        scrollRangeToVisible(selectedRange)
        onChange?()
        onStateChange?()
    }

    private func change(to edited: RichDocument.Edited) {
        change(to: edited.document, selection: NSRange(location: edited.caret, length: 0))
    }

    /// Typing continues in the caret's block, with the formatting of the character before it.
    private func syncTyping() {
        let caret = selectedRange
        typingMarks = document.marks(in: NSRange(location: caret.location, length: 0))
        setTypingAttributes()
    }

    private func setTypingAttributes() {
        guard markedTextRange == nil else { return }
        let index = document.blockIndex(at: selectedRange.location)
        typingAttributes = RichTheme.attributes(
            kind: index.map { document.blocks[$0].kind } ?? .paragraph, marks: typingMarks, ordinal: index.flatMap { document.ordinals[$0] }
        )
    }

    // MARK: Typing

    /// Works out what an edit UITextView is about to make does to the document.
    private func plan(_ text: String, over area: NSRange) {
        planned = nil
        amended = nil
        let caret = selectedRange
        guard NSMaxRange(area) <= textStorage.length, !isWritingToolsActive else {
            asked = (.rewriting, caret, run?.kind == .rewriting)
            return
        }
        let range = withinNote(area)
        // Undo takes back a stretch of typing, or of deleting, in one go. A new line starts the next stretch.
        // An autocorrection changes the word before the caret and belongs to the typing.
        let kind: EditKind = text.isEmpty ? .deleting : .typing
        let isAtCaret = caret.length == 0 && (NSMaxRange(range) == caret.location || range.location == caret.location)
        let goesOn = run.map { $0.kind == kind && $0.caret == caret.location } ?? false
        asked = (kind, caret, goesOn && isAtCaret && text != "\n")
        if text == "\n" {
            // In an empty list item, Return ends the list and there is no new line.
            let edited = document.breakingLine(in: range)
            if edited.document.plainText == document.plainText {
                amended = edited
                return
            }
        } else if text.isEmpty, range == NSRange(location: selectedRange.location - 1, length: 1), selectedRange.length == 0 {
            amended = endingBlockStyle()
        }
        let marks = range.length > 0 ? document.marks(in: NSRange(location: range.location + 1, length: 0)) : typingMarks
        planned = document.typing(text, over: range, marks: marks)
    }

    /// Backspace at the start of a heading, list item or quote turns it into plain text first.
    private func endingBlockStyle() -> RichDocument.Edited? {
        let caret = selectedRange
        guard isEditable, caret.length == 0, markedTextRange == nil, let index = document.blockIndex(at: caret.location),
              document.blocks[index].kind != .paragraph, document.range(ofBlock: index).location == caret.location else { return nil }
        var plain = document
        plain.blocks[index].kind = .paragraph
        return RichDocument.Edited(document: plain, caret: caret.location)
    }

    // The keyboard asks before each of these two (`willChange`). Whatever else types doesn't have to.

    override func insertText(_ text: String) {
        if asked == nil, markedTextRange == nil { plan(text, over: selectedRange) }
        super.insertText(text)
    }

    override func deleteBackward() {
        // At the very start there is no character to delete, so not even the keyboard asks.
        if selectedRange.location == 0, let plain = endingBlockStyle() { return change(to: plain) }
        if asked == nil, markedTextRange == nil, NSMaxRange(selectedRange) > 0 {
            let caret = selectedRange
            plan("", over: caret.length > 0 ? caret : (textStorage.string as NSString).rangeOfComposedCharacterSequence(at: caret.location - 1))
        }
        super.deleteBackward()
    }

    /// Takes in what UITextView's own editing (typing, autocorrection, dictation) left on screen. As a rule
    /// that is what was planned; if not, the document is read from the text.
    private func readBack() {
        let previous = document
        let string = textStorage.string
        if let planned, string.isSame(as: planned.plainText + "\n") || string.isSame(as: planned.plainText) {
            document = planned
        } else {
            document = RichTextStyler.document(from: textStorage)
        }
        planned = nil
        // Half-written text, as in Japanese, is the keyboard's until it is finished.
        guard markedTextRange == nil else { return }
        isShowing = true
        if textStorage.length < (document.plainText as NSString).length + 1 { endLastParagraph() }
        repair(since: previous)
        isShowing = false
        // The caret has already moved past what was typed. The marks chosen for typing stay chosen.
        setTypingAttributes()
    }

    /// Puts back the line break at the very end after an edit that took it along.
    private func endLastParagraph() {
        let caret = selectedRange
        textStorage.append(NSAttributedString(string: "\n"))
        if selectedRange != caret { selectedRange = caret }
    }

    /// Makes what UITextView's own editing changed a step for Undo, or part of the one before.
    private func remember(_ before: RichDocument, hadMarkedText: Bool) {
        let edit = asked ?? (.typing, selectedRange, false)
        asked = nil
        guard document != before else { return }
        // Half-written text, as in Japanese, changes with every key until it is finished.
        if !edit.joins, !hadMarkedText || run == nil {
            history.registerUndo(withTarget: self) { $0.change(to: before, selection: edit.selection) }
            history.setActionName("Typing")
        }
        run = (edit.kind, selectedRange.location)
    }

    /// Text can arrive without saying what it is part of, or with another paragraph's look. The paragraphs
    /// that changed, and the one with the caret, are compared with how they should look.
    private func repair(since previous: RichDocument) {
        let lines = RichTextStyler.lines(of: document)
        let (head, tail) = Self.sameEnds(RichTextStyler.lines(of: previous), lines)
        let caret = document.blockIndex(at: selectedRange.location) ?? 0
        let changed = min(head, caret)..<max(lines.count - tail, caret + 1)
        let text = RichTextStyler.attributedString(for: lines[changed])
        let location = lines[..<changed.lowerBound].reduce(0) { $0 + $1.length }
        guard location + text.length <= textStorage.length else { return }
        var isRight = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, stop in
            textStorage.enumerateAttributes(in: NSRange(location: location + range.location, length: range.length)) { shown, _, _ in
                for key in [NSAttributedString.Key.richKind, .richMarks, .richOrdinal, .link] where (shown[key] as? NSObject) != (attributes[key] as? NSObject) {
                    isRight = false
                }
            }
            if !isRight { stop.pointee = true }
        }
        if !isRight { style(location, like: text) }
    }

    // MARK: Commands

    private var caretKind: RichBlock.Kind {
        document.blockIndex(at: selectedRange.location).map { document.blocks[$0].kind } ?? .paragraph
    }

    /// What the formatting bar should light up for the current selection.
    var selectionState: (marks: RichMarks, kind: RichBlock.Kind) {
        (selectedRange.length > 0 ? document.marks(in: selectedRange) : typingMarks, caretKind)
    }

    func toggle(_ mark: RichMarks) {
        guard isEditable else { return }
        if selectedRange.length > 0 {
            change(to: document.toggling(mark, in: selectedRange), selection: selectedRange)
        } else {
            typingMarks.formSymmetricDifference(mark)
            setTypingAttributes()
        }
        onStateChange?()
    }

    func setKind(_ kind: RichBlock.Kind) {
        guard isEditable else { return }
        change(to: document.settingKind(kind, in: selectedRange), selection: selectedRange)
        onStateChange?()
    }

    func toggleCheck(at blockIndex: Int) {
        guard isEditable else { return }
        change(to: document.togglingCheck(at: blockIndex), selection: selectedRange)
        onStateChange?()
    }

    /// Ticks the checklist item the caret is in.
    func toggleCheckAtCaret() {
        guard let index = document.blockIndex(at: selectedRange.location) else { return }
        toggleCheck(at: index)
    }

    /// Puts blocks in as new paragraphs after the caret's: transcripts, the assistant's words.
    func insert(_ blocks: [RichBlock]) {
        guard isEditable else { return }
        change(to: document.inserting(blocks.map { $0.normalized() }, after: NSMaxRange(selectedRange)))
    }

    /// One formatting command, from the bar or a menu. Choosing the style a paragraph already has
    /// (Title on a title) leaves it alone; choosing its list again ends the list.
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

    // MARK: Copy and paste

    /// Dayfold's own flavour, with everything a note can hold. The same name as on the Mac, so the
    /// clipboard the two share keeps checklists and headings.
    static let blocksPasteboardType = "app.dayfold.rich-blocks"

    override func copy(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        let part = document.excerpt(selectedRange)
        let exported = RichTextStyler.exported(part)
        var item: [String: Any] = ["public.utf8-plain-text": exported.string]
        item[Self.blocksPasteboardType] = try? JSONEncoder().encode(part)
        item["public.rtf"] = try? exported.data(from: NSRange(location: 0, length: exported.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        UIPasteboard.general.setItems([item])
    }

    override func cut(_ sender: Any?) {
        guard isEditable, selectedRange.length > 0 else { return }
        copy(sender)
        let range = selectedRange
        change(to: document.deleting(range), selection: NSRange(location: range.location, length: 0))
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let board = UIPasteboard.general
        if let data = board.data(forPasteboardType: Self.blocksPasteboardType), let pasted = try? JSONDecoder().decode(RichDocument.self, from: data), !pasted.blocks.isEmpty {
            insertPasted(pasted)
        } else if let foreign = Self.richText(on: board) {
            insertPasted(RichTextStyler.foreignDocument(foreign))
        } else if let text = board.string {
            insertPasted(Self.document(plain: text))
        }
    }

    private static func richText(on board: UIPasteboard) -> NSAttributedString? {
        for (type, format) in [("public.rtf", NSAttributedString.DocumentType.rtf), ("com.apple.flat-rtfd", .rtfd)] {
            guard let data = board.data(forPasteboardType: type) else { continue }
            if let text = try? NSAttributedString(data: data, options: [.documentType: format], documentAttributes: nil), text.length > 0 { return text }
        }
        return nil
    }

    /// Plain text, one paragraph for each line, blank ones included.
    private static func document(plain text: String) -> RichDocument {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        return RichDocument(blocks: lines.map { RichBlock(.paragraph, $0) })
    }

    private func insertPasted(_ pasted: RichDocument) {
        change(to: document.pasting(pasted.normalized(), over: selectedRange))
    }

    // MARK: The menu over selected text

    private func formatMenu() -> UIMenu {
        let state = selectionState
        func item(_ title: String, _ symbol: String, _ action: NoteFormatAction) -> UIAction {
            let isOn = switch action {
            case .mark(let mark): state.marks.contains(mark)
            case .kind(let kind): state.kind == kind || (kind == .todo && state.kind == .done)
            case .toggleCheck: false
            }
            return UIAction(title: title, image: UIImage(systemName: symbol), state: isOn ? .on : .off) { [weak self] _ in self?.perform(action) }
        }
        func group(_ items: [UIAction]) -> UIMenu { UIMenu(options: .displayInline, children: items) }
        return UIMenu(title: "Format", children: [
            group([
                item("Bold", "bold", .mark(.bold)), item("Italic", "italic", .mark(.italic)), item("Underline", "underline", .mark(.underline)),
                item("Strikethrough", "strikethrough", .mark(.strikethrough)), item("Highlight", "highlighter", .mark(.highlight)),
                item("Monospaced", "chevron.left.forwardslash.chevron.right", .mark(.code)),
            ]),
            group([
                item("Title", "textformat.size.larger", .kind(.heading1)), item("Heading", "textformat.size", .kind(.heading2)),
                item("Subheading", "textformat.size.smaller", .kind(.heading3)), item("Body", "text.alignleft", .kind(.paragraph)),
            ]),
            group([
                item("Bulleted List", "list.bullet", .kind(.bullet)), item("Numbered List", "list.number", .kind(.numbered)),
                item("Checklist", "checklist", .kind(.todo)), item("Quote", "text.quote", .kind(.quote)),
            ]),
        ])
    }

    /// Only web and mail links open; a note's text can come from anywhere.
    private static func canOpen(_ url: URL) -> Bool { ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") }

    private func link(in range: NSRange) -> URL? {
        guard textStorage.length > 0 else { return nil }
        let link = textStorage.attribute(.link, at: min(range.location, textStorage.length - 1), effectiveRange: nil) as? URL
        return link.flatMap { Self.canOpen($0) ? $0 : nil }
    }

    // MARK: Ticking with a tap

    /// The checklist item whose circle is under `point`, if any.
    fileprivate func checkBlockIndex(at point: CGPoint) -> Int? {
        guard let layoutManager = textLayoutManager, let content = layoutManager.textContentManager else { return nil }
        let inContainer = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard let fragment = layoutManager.textLayoutFragment(for: inContainer) as? RichLayoutFragment, let marker = fragment.markerArea else { return nil }
        let frame = fragment.layoutFragmentFrame
        // Everything left of the words counts, out to the edge of the screen, and a little above and below.
        guard inContainer.x < frame.minX + marker.maxX - 3,
              inContainer.y >= frame.minY + marker.minY - 6, inContainer.y <= frame.minY + marker.maxY + 6 else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        guard let index = document.blockIndex(at: offset), document.blocks[index].kind.isCheck else { return nil }
        return index
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard isEditable, caretKind.isCheck else { return super.accessibilityCustomActions }
            return [UIAccessibilityCustomAction(name: caretKind == .done ? "Untick this item" : "Tick this item") { [weak self] _ in
                self?.toggleCheckAtCaret()
                return true
            }]
        }
        set { super.accessibilityCustomActions = newValue }
    }
}

private extension String {
    /// The same characters, not just text that reads the same.
    func isSame(as other: String) -> Bool { (self as NSString).isEqual(to: other) }
}

// MARK: - What the text view asks

extension RichTextView {
    /// Answers for the editor's `UITextViewDelegate`, kept beside the code they belong to.
    func willChange(_ range: NSRange, to text: String) { plan(text, over: range) }

    func textChanged() {
        guard !isShowing else { return }
        let before = document, hadMarkedText = isHalfWritten, wasAmended = amended != nil
        readBack()
        isHalfWritten = markedTextRange != nil
        if let amended {
            self.amended = nil
            show(amended.document)
            select(NSRange(location: amended.caret, length: 0))
        }
        remember(before, hadMarkedText: hadMarkedText)
        onChange?()
        onStateChange?()
        if wasAmended {
            // The keyboard doesn't notice what changes while it is still busy with the key, so it is told afterwards.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                inputDelegate?.selectionWillChange(self)
                inputDelegate?.textWillChange(self)
                inputDelegate?.textDidChange(self)
                inputDelegate?.selectionDidChange(self)
            }
        }
    }

    func selectionChanged() {
        guard !isShowing else { return }
        // Before a typed character is read back, the document and the caret don't match yet.
        if (document.plainText as NSString).length + 1 == textStorage.length {
            let range = withinNote(selectedRange)
            if range != selectedRange {
                isShowing = true
                selectedRange = range
                isShowing = false
            }
            syncTyping()
        }
        onStateChange?()
    }

    func writingToolsEnded() {
        let before = document
        readBack()
        remember(before, hadMarkedText: false)
        run = nil
        showAgain()
        onChange?()
    }

    func editMenu(for range: NSRange, suggested: [UIMenuElement]) -> UIMenu {
        var items = suggested
        if isEditable { items.insert(formatMenu(), at: min(1, items.count)) }
        if let url = link(in: range) {
            items.insert(UIAction(title: "Open Link", image: UIImage(systemName: "safari")) { _ in UIApplication.shared.open(url) }, at: 0)
        }
        return UIMenu(children: items)
    }

    func primaryAction(for item: UITextItem, default action: UIAction) -> UIAction? {
        guard case .link(let url) = item.content else { return action }
        return Self.canOpen(url) ? action : nil
    }
}

extension RichTextView: UITextPasteDelegate {
    /// Text dropped here from another app.
    func textPasteConfigurationSupporting(_ supporting: any UITextPasteConfigurationSupporting, performPasteOf attributedString: NSAttributedString, to textRange: UITextRange) -> UITextRange {
        guard isEditable else { return textRange }
        let range = withinNote(NSRange(location: offset(from: beginningOfDocument, to: textRange.start), length: offset(from: textRange.start, to: textRange.end)))
        change(to: document.pasting(Self.document(plain: attributedString.string), over: range))
        return selectedTextRange ?? textRange
    }
}

/// Ticks a checklist item when its circle is tapped, before the text view takes the tap to move the caret.
private final class TickTap: NSObject, UIGestureRecognizerDelegate {
    private weak var view: RichTextView?

    func attach(to view: RichTextView) {
        self.view = view
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let view, let index = view.checkBlockIndex(at: tap.location(in: view)) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        view.toggleCheck(at: index)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view, view.isEditable else { return false }
        return view.checkBlockIndex(at: touch.location(in: view)) != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
}

// MARK: - Bullets, numbers and circles

private final class LayoutDelegate: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        RichLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}

/// Draws a paragraph and, in the space its text is set in by, its bullet, number, tick circle or quote bar.
final class RichLayoutFragment: NSTextLayoutFragment {
    private var attributes: [NSAttributedString.Key: Any]? {
        guard let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0 else { return nil }
        return text.attributes(at: 0, effectiveRange: nil)
    }

    /// Where the marker goes, in the fragment's own coordinates; nil for a paragraph without one.
    var markerArea: CGRect? {
        // Without the empty line that follows the last line break of all.
        let lines = textLineFragments.filter { $0.characterRange.length > 0 }
        guard let line = lines.first?.typographicBounds else { return nil }
        let kind = RichTextStyler.kind(of: attributes)
        let indent = RichTheme.indent(kind)
        guard indent > 0 else { return nil }
        // A quote's bar runs beside every line; the rest sit beside the first.
        let bottom = kind == .quote ? (lines.last?.typographicBounds.maxY ?? line.maxY) : line.maxY
        return CGRect(x: line.minX - indent, y: line.minY, width: indent, height: bottom - line.minY)
    }

    override var renderingSurfaceBounds: CGRect {
        let bounds = super.renderingSurfaceBounds
        return markerArea.map { bounds.union($0.insetBy(dx: -16, dy: -2)) } ?? bounds
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let area = markerArea, let line = textLineFragments.first else { return }
        let kind = RichTextStyler.kind(of: attributes)
        let font = RichTheme.font(kind: .paragraph, marks: [])
        let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y
        let area2 = area.offsetBy(dx: point.x, dy: point.y)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        switch kind {
        case .bullet, .numbered:
            let text = kind == .bullet ? "•" : "\(attributes?[.richOrdinal] as? Int ?? 1)."
            let string = NSAttributedString(string: text, attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular), .foregroundColor: UIColor.label])
            let width = string.size().width
            let x = kind == .bullet ? area2.minX + (area2.width - width) / 2 - 2 : area2.maxX - width - 7
            string.draw(at: CGPoint(x: x, y: baseline - font.ascender))
        case .todo, .done:
            let side = (font.pointSize * 1.3).rounded()
            let configuration = UIImage.SymbolConfiguration(pointSize: side, weight: .regular)
            let color = kind == .done ? UIColor(AccentChoice.current.color) : UIColor.tertiaryLabel
            guard let image = UIImage(systemName: kind == .done ? "checkmark.circle.fill" : "circle", withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
            let center = baseline - font.capHeight / 2
            image.draw(in: CGRect(x: area2.minX, y: center - side / 2, width: side, height: side))
        case .quote:
            UIColor.tertiaryLabel.setFill()
            UIBezierPath(roundedRect: CGRect(x: area2.minX + 2, y: area2.minY, width: 3, height: area2.height), cornerRadius: 1.5).fill()
        default:
            break
        }
    }
}
