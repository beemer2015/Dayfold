import XCTest
@testable import Dayfold

/// What keys and pasting do to a note on an iPhone and iPad.
final class RichEditingTests: XCTestCase {
    private func document(_ blocks: RichBlock...) -> RichDocument { RichDocument(blocks: blocks) }

    private func caret(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }

    // MARK: Typing

    func testTypingKeepsTheParagraphsKindAndTheChosenMarks() {
        let note = document(RichBlock(.todo, "Buy milk"))
        XCTAssertEqual(note.typing("!", over: caret(8), marks: []), document(RichBlock(.todo, "Buy milk!")))
        XCTAssertEqual(
            note.typing("now ", over: caret(4), marks: .bold),
            document(RichBlock(.todo, [RichRun("Buy "), RichRun("now ", .bold), RichRun("milk")]))
        )
    }

    func testTypingIntoAnEmptyNote() {
        XCTAssertEqual(RichDocument().typing("H", over: caret(0), marks: []), document(RichBlock(.paragraph, "H")))
    }

    func testTypingOverASelectionAcrossParagraphs() {
        let note = document(RichBlock(.heading1, "Title"), RichBlock(.bullet, "One"), RichBlock(.bullet, "Two"))
        // From "Ti|tle" to "Tw|o".
        XCTAssertEqual(note.typing("X", over: NSRange(location: 2, length: 10), marks: []), document(RichBlock(.heading1, "TiXo")))
    }

    func testTypingInsideALinkStaysPartOfIt() {
        let link = "https://example.com"
        let note = document(RichBlock(.paragraph, [RichRun("see "), RichRun("this page", [], link: link), RichRun(" today")]))
        let inside = note.typing("w", over: caret(6), marks: [])
        XCTAssertEqual(inside.blocks[0].runs[1], RichRun("thwis page", [], link: link))
        // Right after its last letter, typing isn't part of the link any more.
        let after = note.typing("!", over: caret(13), marks: [])
        XCTAssertEqual(after.blocks[0].runs, [RichRun("see "), RichRun("this page", [], link: link), RichRun("! today")])
    }

    func testSeveralLinesAtOnceBecomeParagraphs() {
        let note = document(RichBlock(.bullet, "List: "))
        XCTAssertEqual(
            note.typing("one\ntwo", over: caret(6), marks: []),
            document(RichBlock(.bullet, "List: one"), RichBlock(.paragraph, "two"))
        )
    }

    // MARK: Return

    func testReturnCarriesAListOn() {
        let edited = document(RichBlock(.bullet, "Open shelves")).breakingLine(in: caret(4))
        XCTAssertEqual(edited.document, document(RichBlock(.bullet, "Open"), RichBlock(.bullet, " shelves")))
        XCTAssertEqual(edited.caret, 5)
    }

    func testReturnAfterATickedItemStartsAnUntickedOne() {
        XCTAssertEqual(document(RichBlock(.done, "Done")).breakingLine(in: caret(4)).document, document(RichBlock(.done, "Done"), RichBlock(.todo, "")))
    }

    func testReturnAfterAHeadingStartsBodyText() {
        let note = document(RichBlock(.heading2, "Ideas"))
        XCTAssertEqual(note.breakingLine(in: caret(5)).document, document(RichBlock(.heading2, "Ideas"), RichBlock(.paragraph, "")))
        // Splitting a heading leaves two headings.
        XCTAssertEqual(note.breakingLine(in: caret(2)).document, document(RichBlock(.heading2, "Id"), RichBlock(.heading2, "eas")))
    }

    func testReturnInAnEmptyItemEndsTheList() {
        let edited = document(RichBlock(.todo, "One"), RichBlock(.todo, "")).breakingLine(in: caret(4))
        XCTAssertEqual(edited.document, document(RichBlock(.todo, "One"), RichBlock(.paragraph, "")))
        XCTAssertEqual(edited.caret, 4)
    }

    func testReturnOverASelectionReplacesIt() {
        let note = document(RichBlock(.bullet, "One"), RichBlock(.bullet, "Two"))
        XCTAssertEqual(note.breakingLine(in: NSRange(location: 1, length: 4)).document, document(RichBlock(.bullet, "O"), RichBlock(.bullet, "wo")))
        // Over a whole item, the list goes on.
        XCTAssertEqual(note.breakingLine(in: NSRange(location: 4, length: 3)).document, document(RichBlock(.bullet, "One"), RichBlock(.bullet, ""), RichBlock(.bullet, "")))
        // Over everything, two plain lines are left.
        XCTAssertEqual(note.breakingLine(in: NSRange(location: 0, length: 7)).document, document(RichBlock(), RichBlock()))
    }

    // MARK: Deleting

    func testJoiningParagraphsKeepsTheFirstOnesKind() {
        let note = document(RichBlock(.heading1, "Title"), RichBlock(.todo, [RichRun("a "), RichRun("bold", .bold)]))
        XCTAssertEqual(
            note.typing("", over: NSRange(location: 5, length: 1), marks: []),
            document(RichBlock(.heading1, [RichRun("Titlea "), RichRun("bold", .bold)]))
        )
    }

    func testDeletingEverythingLeavesOnePlainLine() {
        let note = document(RichBlock(.heading1, "Title"), RichBlock(.bullet, "One"))
        XCTAssertEqual(note.typing("", over: NSRange(location: 0, length: 9), marks: []), document(RichBlock()))
        // The only paragraph of a note keeps its kind, so a list can be started before anything is typed.
        XCTAssertEqual(document(RichBlock(.bullet, "O")).typing("", over: NSRange(location: 0, length: 1), marks: []), document(RichBlock(.bullet, "")))
    }

    func testOffsetsCountEmojiAsTheTextViewDoes() {
        let note = document(RichBlock(.bullet, "🎉 party 👩‍👩‍👧"), RichBlock(.bullet, "next"))
        let length = "🎉 party 👩‍👩‍👧".utf16.count
        XCTAssertEqual(note.typing("!", over: caret(2), marks: []).blocks[0].text, "🎉! party 👩‍👩‍👧")
        XCTAssertEqual(note.typing("", over: NSRange(location: length, length: 1), marks: []).blocks.map(\.text), ["🎉 party 👩‍👩‍👧next"])
    }

    // MARK: Pasting and inserting

    func testPastingOneParagraphJoinsTheLine() {
        let edited = document(RichBlock(.todo, "Buy today")).pasting(document(RichBlock(.heading1, [RichRun("milk ", .bold)])), over: caret(4))
        XCTAssertEqual(edited.document, document(RichBlock(.todo, [RichRun("Buy "), RichRun("milk ", .bold), RichRun("today")])))
        XCTAssertEqual(edited.caret, 9)
    }

    func testPastingSeveralParagraphsKeepsTheirKinds() {
        let pasted = document(RichBlock(.bullet, "a"), RichBlock(.done, "b"))
        let edited = document(RichBlock(.paragraph, "start end")).pasting(pasted, over: caret(6))
        XCTAssertEqual(edited.document, document(RichBlock(.paragraph, "start a"), RichBlock(.done, "bend")))
        XCTAssertEqual(edited.caret, 9)
        XCTAssertEqual(document(RichBlock()).pasting(pasted, over: caret(0)).document, pasted)
    }

    func testInsertingParagraphsTakesAnEmptyLinesPlace() {
        let added = [RichBlock(.paragraph, "Transcript")]
        let edited = document(RichBlock(.paragraph, "Before"), RichBlock()).inserting(added, after: 7)
        XCTAssertEqual(edited.document, document(RichBlock(.paragraph, "Before"), RichBlock(.paragraph, "Transcript")))
        XCTAssertEqual(edited.caret, 17)
        XCTAssertEqual(document(RichBlock(.todo, "Item")).inserting(added, after: 2).document, document(RichBlock(.todo, "Item"), RichBlock(.paragraph, "Transcript")))
    }

    func testCopyingAPart() {
        let note = document(RichBlock(.heading1, "Title"), RichBlock(.bullet, [RichRun("one "), RichRun("two", .italic)]))
        XCTAssertEqual(note.excerpt(NSRange(location: 3, length: 9)), document(RichBlock(.heading1, "le"), RichBlock(.bullet, [RichRun("one "), RichRun("tw", .italic)])))
        XCTAssertEqual(note.excerpt(NSRange(location: 1, length: 2)), document(RichBlock(.heading1, "it")))
    }

    func testNumbersStartAgainAfterABreak() {
        let kinds: [RichBlock.Kind] = [.numbered, .numbered, .paragraph, .numbered, .bullet]
        XCTAssertEqual(RichDocument(blocks: kinds.map { RichBlock($0, "x") }).ordinals, [1, 2, nil, 1, nil])
    }
}
