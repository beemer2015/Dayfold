import SwiftUI
import XCTest
@testable import Dayfold

/// The note editor on an iPhone and iPad as a person uses it: the whole of it in a window, typed into
/// through the same calls the keyboard makes. The clipboard is left alone.
@MainActor
final class RichTextViewTests: XCTestCase {
    @Observable final class Model {
        var note: RichDocument
        var edits = 0
        init(_ note: RichDocument) { self.note = note }
    }

    private struct Harness: View {
        var model: Model
        var controller: RichEditorController
        var body: some View {
            VStack(spacing: 0) {
                // Shows the controller's state as the formatting bar does, so an edit redraws this as well.
                Text(verbatim: "\(controller.kind.rawValue) \(controller.marks.rawValue)")
                RichTextEditor(document: Binding(get: { model.note }, set: { model.note = $0; model.edits += 1 }), controller: controller)
            }
        }
    }

    private var window: UIWindow?
    private let controller = RichEditorController()

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private func spin(_ time: TimeInterval = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }

    private func open(_ blocks: RichBlock...) throws -> (Model, RichTextView) {
        let model = Model(RichDocument(blocks: blocks))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Harness(model: model, controller: controller))
        window.makeKeyAndVisible()
        self.window = window
        for _ in 0..<40 where controller.textView?.window == nil { spin() }
        let view = try XCTUnwrap(controller.textView)
        view.autocorrectionType = .no
        view.inlinePredictionType = .no
        XCTAssertTrue(view.becomeFirstResponder())
        spin(0.2)
        return (model, view)
    }

    private func caret(_ view: RichTextView, _ location: Int, _ length: Int = 0) {
        view.selectedRange = NSRange(location: location, length: length)
        spin()
    }

    private func ask(_ view: RichTextView, _ range: NSRange, _ text: String) {
        XCTAssertEqual(view.delegate?.textView?(view, shouldChangeTextIn: range, replacementText: text), true, "no key may be turned down")
    }

    /// Types the way the keyboard does: a character at a time, asking before each.
    private func type(_ text: String, in view: RichTextView) {
        for character in text {
            ask(view, view.selectedRange, String(character))
            view.insertText(String(character))
            spin(0.01)
        }
        spin()
    }

    private func delete(_ count: Int = 1, in view: RichTextView) {
        for _ in 0..<count {
            let caret = view.selectedRange
            if caret.length > 0 {
                ask(view, caret, "")
            } else if caret.location > 0 {
                ask(view, (view.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: caret.location - 1), "")
            }
            view.deleteBackward()
            spin(0.01)
        }
        spin()
    }

    /// The note SwiftUI has, the one the view has and what is on screen are the same.
    private func check(_ model: Model, _ view: RichTextView, _ expected: [RichBlock], _ what: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(view.document.blocks, expected, what, file: file, line: line)
        XCTAssertEqual(model.note.blocks, expected, "SwiftUI's copy. \(what)", file: file, line: line)
        let shown = NSMutableAttributedString(attributedString: view.textStorage)
        let right = NSMutableAttributedString(attributedString: RichTextStyler.attributedString(for: RichTextStyler.lines(of: view.document)))
        XCTAssertEqual(shown.string, right.string, "Characters on screen. \(what)", file: file, line: line)
        for key in [NSAttributedString.Key.richKind, .richMarks, .richOrdinal, .link] {
            for index in 0..<min(shown.length, right.length) {
                let a = shown.attribute(key, at: index, effectiveRange: nil) as? NSObject, b = right.attribute(key, at: index, effectiveRange: nil) as? NSObject
                if a != b { return XCTFail("\(key.rawValue) at \(index) is \(String(describing: a)), not \(String(describing: b)). \(what)", file: file, line: line) }
            }
        }
    }

    // MARK: Typing

    func testReturnAndBackspaceInAList() throws {
        let (model, view) = try open(RichBlock(.todo, "One"))
        caret(view, 3)
        type("\nTwo", in: view)
        check(model, view, [RichBlock(.todo, "One"), RichBlock(.todo, "Two")])
        // Backspace at an item's start turns it into plain text; what is typed next all stays.
        caret(view, 4)
        delete(in: view)
        check(model, view, [RichBlock(.todo, "One"), RichBlock(.paragraph, "Two")])
        type("And ", in: view)
        check(model, view, [RichBlock(.todo, "One"), RichBlock(.paragraph, "And Two")])
        // Now it is only a line break away from the one before.
        caret(view, 4)
        delete(in: view)
        check(model, view, [RichBlock(.todo, "OneAnd Two")])
        XCTAssertEqual(view.selectedRange, NSRange(location: 3, length: 0))
    }

    func testReturnInAnEmptyItemEndsTheList() throws {
        let (model, view) = try open(RichBlock(.numbered, "One"), RichBlock(.numbered, "Two"))
        caret(view, 7)
        type("\n", in: view)
        check(model, view, [RichBlock(.numbered, "One"), RichBlock(.numbered, "Two"), RichBlock(.numbered, "")])
        type("\nAfter", in: view)
        check(model, view, [RichBlock(.numbered, "One"), RichBlock(.numbered, "Two"), RichBlock(.paragraph, "After")])
    }

    func testAListsNumbersFollowEveryChange() throws {
        let (model, view) = try open(RichBlock(.numbered, "a"), RichBlock(.numbered, "b"), RichBlock(.numbered, "c"))
        caret(view, 1)
        type("\nnew", in: view)
        check(model, view, ["a", "new", "b", "c"].map { RichBlock(.numbered, $0) })
        // Joining two items renumbers the ones after them.
        caret(view, 1, 1)
        delete(in: view)
        check(model, view, ["anew", "b", "c"].map { RichBlock(.numbered, $0) })
    }

    func testTextThatComesWithoutAskingIsTreatedTheSame() throws {
        let (model, view) = try open(RichBlock(.bullet, "One"))
        caret(view, 3)
        for key in ["\n", "T", "w", "o", "\n", "\n", "E", "🎉"] { view.insertText(key); spin(0.01) }
        view.deleteBackward()
        spin()
        check(model, view, [RichBlock(.bullet, "One"), RichBlock(.bullet, "Two"), RichBlock(.paragraph, "E")])
        caret(view, 4)
        for _ in 0..<2 { view.deleteBackward(); spin(0.01) }
        check(model, view, [RichBlock(.bullet, "OneTwo"), RichBlock(.paragraph, "E")])
        // Two Backspaces in a row are one step.
        view.undoManager?.undo()
        spin()
        check(model, view, [RichBlock(.bullet, "One"), RichBlock(.bullet, "Two"), RichBlock(.paragraph, "E")])
    }

    func testTheFirstLinesKindCanBeTakenOff() throws {
        let (model, view) = try open(RichBlock(.heading1, "Title"))
        caret(view, 0)
        delete(in: view)
        check(model, view, [RichBlock(.paragraph, "Title")])
        view.undoManager?.undo()
        check(model, view, [RichBlock(.heading1, "Title")])
    }

    // MARK: Emoji and other writing systems

    func testEmojiAreTypedAndDeletedWhole() throws {
        let (model, view) = try open(RichBlock(.bullet, "Party"))
        caret(view, 5)
        type(" 🎉👩‍👩‍👧🇯🇵", in: view)
        check(model, view, [RichBlock(.bullet, "Party 🎉👩‍👩‍👧🇯🇵")])
        delete(in: view)
        check(model, view, [RichBlock(.bullet, "Party 🎉👩‍👩‍👧")])
        delete(in: view)
        check(model, view, [RichBlock(.bullet, "Party 🎉")])
        type("\n👍🏽", in: view)
        check(model, view, [RichBlock(.bullet, "Party 🎉"), RichBlock(.bullet, "👍🏽")])
        delete(in: view)
        check(model, view, [RichBlock(.bullet, "Party 🎉"), RichBlock(.bullet, "")])
        // Each stretch comes back in one step.
        for expected in [["Party 🎉", "👍🏽"], ["Party 🎉"], ["Party 🎉👩‍👩‍👧🇯🇵"], ["Party"]] {
            view.undoManager?.undo()
            spin()
            check(model, view, expected.map { RichBlock(.bullet, $0) }, "undone")
        }
        XCTAssertEqual(view.undoManager?.canUndo, false)
    }

    func testEmojiCanBeFormatted() throws {
        let (model, view) = try open(RichBlock(.paragraph, "a 🎉 b"))
        caret(view, 2, 2)
        controller.toggle(.highlight)
        spin()
        check(model, view, [RichBlock(.paragraph, [RichRun("a "), RichRun("🎉", .highlight), RichRun(" b")])])
        XCTAssertEqual(controller.marks, .highlight)
    }

    func testAWordStillBeingWrittenIsOneStep() throws {
        let (model, view) = try open(RichBlock(.todo, "Buy "))
        caret(view, 4)
        for part in ["g", "ぎ", "ぎゅ", "ぎゅう", "牛"] {
            view.setMarkedText(part, selectedRange: NSRange(location: part.utf16.count, length: 0))
            spin(0.02)
        }
        view.unmarkText()
        spin()
        type("乳", in: view)
        check(model, view, [RichBlock(.todo, "Buy 牛乳")])
        while view.undoManager?.canUndo == true { view.undoManager?.undo(); spin() }
        check(model, view, [RichBlock(.todo, "Buy ")])
        view.undoManager?.redo()
        spin()
        XCTAssertTrue(view.document.blocks[0].text.hasPrefix("Buy 牛"))
    }

    // MARK: Undo

    func testUndoAndRedoStepThroughTypingAndKinds() throws {
        let (model, view) = try open(RichBlock(.todo, "One"), RichBlock(.todo, "Two"))
        caret(view, 4)
        delete(in: view)
        type("Not ", in: view)
        controller.setKind(.quote)
        spin()
        let steps: [[RichBlock]] = [
            [RichBlock(.todo, "One"), RichBlock(.todo, "Two")],
            [RichBlock(.todo, "One"), RichBlock(.paragraph, "Two")],
            [RichBlock(.todo, "One"), RichBlock(.paragraph, "Not Two")],
            [RichBlock(.todo, "One"), RichBlock(.quote, "Not Two")],
        ]
        check(model, view, steps[3])
        for step in [2, 1, 0] { view.undoManager?.undo(); spin(); check(model, view, steps[step], "undone to \(step)") }
        XCTAssertEqual(view.undoManager?.canUndo, false)
        for step in [1, 2, 3] { view.undoManager?.redo(); spin(); check(model, view, steps[step], "redone to \(step)") }
        XCTAssertEqual(view.undoManager?.canRedo, false)
    }

    func testUndoAfterDeletingEverythingBringsTheFormattingBack() throws {
        let blocks = [
            RichBlock(.heading1, "Kitchen"),
            RichBlock(.paragraph, [RichRun("Budget is "), RichRun("£2,400", .bold), RichRun(" see "), RichRun("here", [], link: "https://example.com")]),
            RichBlock(.done, "Measure"),
            RichBlock(.quote, "Ask Sam"),
        ]
        let (model, view) = try open(blocks[0], blocks[1], blocks[2], blocks[3])
        view.selectAll(nil)
        spin()
        delete(in: view)
        check(model, view, [RichBlock()])
        type("New start", in: view)
        check(model, view, [RichBlock(.paragraph, "New start")])
        view.undoManager?.undo()
        view.undoManager?.undo()
        spin()
        check(model, view, blocks)
    }

    // MARK: Formatting

    func testBoldGoesOnWhileTyping() throws {
        let (model, view) = try open(RichBlock(.bullet, "Buy "))
        caret(view, 4)
        controller.toggle(.bold)
        spin()
        XCTAssertEqual(controller.marks, .bold)
        type("milk\nnow", in: view)
        check(model, view, [RichBlock(.bullet, [RichRun("Buy "), RichRun("milk", .bold)]), RichBlock(.bullet, [RichRun("now", .bold)])])
        controller.toggle(.bold)
        type(" or later", in: view)
        check(model, view, [RichBlock(.bullet, [RichRun("Buy "), RichRun("milk", .bold)]), RichBlock(.bullet, [RichRun("now", .bold), RichRun(" or later")])])
    }

    func testKindsFromTheBar() throws {
        let (model, view) = try open(RichBlock(.paragraph, "Plan"))
        caret(view, 4)
        controller.perform(.kind(.heading2))
        type("\n", in: view)
        controller.perform(.kind(.todo))
        type("First", in: view)
        check(model, view, [RichBlock(.heading2, "Plan"), RichBlock(.todo, "First")])
        controller.toggleCheck()
        spin()
        check(model, view, [RichBlock(.heading2, "Plan"), RichBlock(.done, "First")])
        // Choosing its list again ends the list; a style chosen twice stays.
        controller.perform(.kind(.todo))
        spin()
        check(model, view, [RichBlock(.heading2, "Plan"), RichBlock(.paragraph, "First")])
        XCTAssertEqual(controller.kind, .paragraph)
        for _ in 0..<2 { controller.perform(.kind(.heading3)) }
        spin()
        check(model, view, [RichBlock(.heading2, "Plan"), RichBlock(.heading3, "First")])
    }

    func testATranscriptGoesInAfterTheCaretsParagraph() throws {
        let (model, view) = try open(RichBlock(.todo, "One"), RichBlock(.todo, "Two"))
        caret(view, 1)
        XCTAssertTrue(controller.canInsert)
        controller.insert([RichBlock(.paragraph, "Said out loud")])
        spin()
        check(model, view, [RichBlock(.todo, "One"), RichBlock(.paragraph, "Said out loud"), RichBlock(.todo, "Two")])
        view.undoManager?.undo()
        spin()
        check(model, view, [RichBlock(.todo, "One"), RichBlock(.todo, "Two")])
    }

    // MARK: The note and the editor

    func testAChangeFromOutsideIsShownAndStartsUndoAfresh() throws {
        let (model, view) = try open(RichBlock(.paragraph, "Mine"))
        caret(view, 4)
        type("!", in: view)
        XCTAssertEqual(view.undoManager?.canUndo, true)
        model.note = RichDocument(blocks: [RichBlock(.heading1, "Theirs"), RichBlock(.bullet, "x")])
        spin(0.2)
        check(model, view, [RichBlock(.heading1, "Theirs"), RichBlock(.bullet, "x")])
        XCTAssertEqual(view.undoManager?.canUndo, false)
    }

    func testANoteIsNotChangedByLookingAtIt() throws {
        let (model, view) = try open(RichBlock(.heading1, "Title"), RichBlock(.numbered, "One"), RichBlock())
        for place in [0, 3, 6, 9, 10] { caret(view, place) }
        view.selectAll(nil)
        spin()
        // The line break that ends the last paragraph isn't part of the note.
        XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 10))
        view.resignFirstResponder()
        spin(0.2)
        XCTAssertEqual(model.edits, 0)
        XCTAssertFalse(controller.isEditing)
    }

    func testALongNoteIsQuickToTypeIn() throws {
        let blocks = (0..<1500).map { RichBlock([.paragraph, .bullet, .todo, .numbered][$0 % 4], "Paragraph \($0) with a few words in it to make it a line or two long on a phone") }
        let model = Model(RichDocument(blocks: blocks))
        let (_, view) = try open(RichBlock())
        view.load(model.note, caret: 0)
        caret(view, 40_000)
        let start = Date()
        for _ in 0..<20 { view.insertText("a") }
        let each = Date().timeIntervalSince(start) / 20
        print("a key in a long note: \((each * 1000).rounded()) ms")
        XCTAssertLessThan(each, 0.1)
    }

    // MARK: The styler

    func testTheTextOnScreenReadsBackAsTheSameNote() {
        let note = RichDocument(blocks: [
            RichBlock(.heading1, "Title"),
            RichBlock(.paragraph, [RichRun("a "), RichRun("bold", .bold), RichRun(" "), RichRun("all", [.bold, .italic, .underline, .strikethrough, .highlight, .code]), RichRun(" "), RichRun("link", [], link: "https://example.com/?q=1")]),
            RichBlock(.todo, ""), RichBlock(.done, "done 🎉"), RichBlock(.bullet, "b"), RichBlock(.numbered, "1"), RichBlock(.numbered, "2"),
            RichBlock(.quote, "said"), RichBlock(),
        ])
        XCTAssertEqual(RichTextStyler.document(from: RichTextStyler.attributedString(for: RichTextStyler.lines(of: note))), note)
    }

    func testTextFromOtherAppsKeepsWhatANoteCanHold() {
        let text = NSMutableAttributedString(string: "Big\n", attributes: [.font: UIFont.boldSystemFont(ofSize: 24)])
        text.append(NSAttributedString(string: "plain ", attributes: [.font: UIFont.systemFont(ofSize: 12)]))
        text.append(NSAttributedString(string: "bold", attributes: [.font: UIFont.boldSystemFont(ofSize: 12), .foregroundColor: UIColor.red]))
        text.append(NSAttributedString(string: " link\r\n", attributes: [.link: URL(string: "https://example.com")!, .underlineStyle: 1]))
        XCTAssertEqual(RichTextStyler.foreignDocument(text), RichDocument(blocks: [
            RichBlock(.heading1, "Big"),
            RichBlock(.paragraph, [RichRun("plain "), RichRun("bold", .bold), RichRun(" link", [], link: "https://example.com")]),
        ]))
    }

    func testOtherAppsGetTheMarkersWrittenOut() {
        let note = RichDocument(blocks: [RichBlock(.numbered, "a"), RichBlock(.numbered, "b"), RichBlock(.done, "c"), RichBlock(.paragraph, "d")])
        XCTAssertEqual(RichTextStyler.exported(note).string, "1.\ta\n2.\tb\n☑\tc\nd")
        XCTAssertEqual(RichTextStyler.exported(RichDocument(blocks: [RichBlock(.bullet, "only words")])).string, "only words")
    }
}
