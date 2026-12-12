import XCTest
@testable import Dayfold

/// The formatting bar and Format menu on a note written in Markdown.
final class MarkdownFormattingTests: XCTestCase {
    /// Applies an action to text with the selection marked by `⟦` and `⟧` (or a lone `|` caret), and
    /// returns the result marked the same way.
    private func run(_ action: NoteFormatAction, _ marked: String) -> String {
        let (text, selection) = parse(marked)
        let result = MarkdownFormatting.apply(action, to: text, selection: selection)
        return show(result.text, result.selection)
    }

    private func parse(_ marked: String) -> (String, Range<Int>) {
        var text = "", start = 0, end = 0
        for character in marked {
            switch character {
            case "⟦": start = text.count
            case "⟧": end = text.count
            case "|": start = text.count; end = text.count
            default: text.append(character)
            }
        }
        return (text, start..<end)
    }

    private func show(_ text: String, _ selection: Range<Int>) -> String {
        var characters = Array(text)
        if selection.isEmpty {
            characters.insert("|", at: selection.lowerBound)
        } else {
            characters.insert("⟧", at: selection.upperBound)
            characters.insert("⟦", at: selection.lowerBound)
        }
        return String(characters)
    }

    func testBoldAndItalicShareStarsAndToggle() {
        XCTAssertEqual(run(.mark(.bold), "Budget is ⟦£2,400⟧ today"), "Budget is **⟦£2,400⟧** today")
        XCTAssertEqual(run(.mark(.bold), "Budget is **⟦£2,400⟧** today"), "Budget is ⟦£2,400⟧ today", "off again")
        XCTAssertEqual(run(.mark(.bold), "Budget is ⟦**£2,400**⟧ today"), "Budget is ⟦£2,400⟧ today", "markers selected too")
        XCTAssertEqual(run(.mark(.italic), "a ⟦word⟧ b"), "a *⟦word⟧* b")
        XCTAssertEqual(run(.mark(.italic), "a **⟦word⟧** b"), "a ***⟦word⟧*** b", "bold and italic")
        XCTAssertEqual(run(.mark(.bold), "a ***⟦word⟧*** b"), "a *⟦word⟧* b", "bold off keeps italic")
        XCTAssertEqual(run(.mark(.italic), "a ***⟦word⟧*** b"), "a **⟦word⟧** b", "italic off keeps bold")
        XCTAssertEqual(run(.mark(.italic), "a **⟦word⟧** b").count, "a ***⟦word⟧*** b".count)
        // Spaces at the ends of the selection stay outside the stars, where Markdown needs them.
        XCTAssertEqual(run(.mark(.bold), "a⟦ word ⟧b"), "a **⟦word⟧** b")
        // A bare caret gets a pair to type into, and an empty pair goes again.
        XCTAssertEqual(run(.mark(.bold), "Note |"), "Note **|**")
        XCTAssertEqual(run(.mark(.bold), "Note **|**"), "Note |")
        // Two separate stretches are not taken for one.
        XCTAssertEqual(run(.mark(.italic), "⟦*a* and *b*⟧"), "*⟦*a* and *b*⟧*")
    }

    func testOtherMarksWrapAsRichTextWritesThem() {
        XCTAssertEqual(run(.mark(.strikethrough), "⟦gone⟧"), "~~⟦gone⟧~~")
        XCTAssertEqual(run(.mark(.underline), "⟦key⟧"), "<u>⟦key⟧</u>")
        XCTAssertEqual(run(.mark(.highlight), "⟦key⟧"), "<mark>⟦key⟧</mark>")
        XCTAssertEqual(run(.mark(.code), "⟦x = 1⟧"), "`⟦x = 1⟧`")
        XCTAssertEqual(run(.mark(.highlight), "<mark>⟦key⟧</mark>"), "⟦key⟧")
        XCTAssertEqual(run(.mark(.underline), "⟦<u>key</u>⟧"), "⟦key⟧")
        // What is written reads back as the same formatting once converted.
        let converted = RichDocument(markdown: "<u>key</u> and <mark>this</mark> and ~~gone~~ and **bold**")
        let marks = converted.blocks.first?.runs.map(\.marks) ?? []
        XCTAssertTrue(marks.contains(.underline))
        XCTAssertTrue(marks.contains(.highlight))
        XCTAssertTrue(marks.contains(.strikethrough))
        XCTAssertTrue(marks.contains(.bold))
    }

    func testLinesBecomeHeadingsListsAndQuotes() {
        XCTAssertEqual(run(.kind(.heading1), "Kit|chen"), "# Kit|chen", "the caret stays on its letter")
        XCTAssertEqual(run(.kind(.heading2), "# Kit|chen"), "## Kit|chen", "one heading for another")
        XCTAssertEqual(run(.kind(.paragraph), "## Kit|chen"), "Kit|chen")
        XCTAssertEqual(run(.kind(.bullet), "⟦one\ntwo⟧\nthree"), "- ⟦one\n- two⟧\nthree", "the selection stays on the words")
        XCTAssertEqual(run(.kind(.bullet), "- ⟦one\n- two⟧"), "⟦one\ntwo⟧", "the same list again turns it off")
        XCTAssertEqual(run(.kind(.numbered), "- ⟦one\n\n- two⟧"), "1. ⟦one\n\n2. two⟧", "blank lines left alone")
        XCTAssertEqual(run(.kind(.todo), "- [x] ⟦done\n- open⟧"), "- [x] ⟦done\n- [ ] open⟧", "ticked stays ticked")
        XCTAssertEqual(run(.kind(.todo), "- [x] ⟦done\n- [ ] open⟧"), "⟦done\nopen⟧")
        XCTAssertEqual(run(.kind(.quote), "Ask |Sam"), "> Ask |Sam")
        XCTAssertEqual(run(.kind(.bullet), "|"), "- |", "an empty line starts a list")
        XCTAssertEqual(run(.kind(.bullet), "first\n⟦second\n⟧third"), "first\n- ⟦second\n⟧third", "a selection ending at a line start")
        XCTAssertEqual(run(.kind(.bullet), "  ⟦indented⟧"), "  - ⟦indented⟧")
    }

    func testTickingAChecklistItem() {
        XCTAssertEqual(run(.toggleCheck, "- [ ] Share| the link"), "- [x] Share| the link")
        XCTAssertEqual(run(.toggleCheck, "- [x] Share| the link"), "- [ ] Share| the link")
        XCTAssertEqual(run(.toggleCheck, "Plain| line"), "Plain| line")
    }

    func testTheBarKnowsWhatTheSelectionHas() {
        func state(_ marked: String) -> (marks: RichMarks, kind: RichBlock.Kind) {
            let (text, selection) = parse(marked)
            return MarkdownFormatting.state(of: text, selection: selection)
        }
        XCTAssertEqual(state("a **⟦b⟧** c").marks, .bold)
        XCTAssertEqual(state("a ***⟦b⟧*** c").marks, [.bold, .italic])
        XCTAssertEqual(state("a *⟦b⟧* c").marks, .italic)
        XCTAssertEqual(state("<mark>⟦b⟧</mark>").marks, .highlight)
        XCTAssertEqual(state("plain ⟦b⟧").marks, [])
        XCTAssertEqual(state("## Head|ing").kind, .heading2)
        XCTAssertEqual(state("- [ ] it|em").kind, .todo)
        XCTAssertEqual(state("- [x] it|em").kind, .done)
        XCTAssertEqual(state("12. it|em").kind, .numbered)
        XCTAssertEqual(state("> quo|te").kind, .quote)
        XCTAssertEqual(state("plain|").kind, .paragraph)
    }

    func testOutOfRangeSelectionsAreSafe() {
        let result = MarkdownFormatting.apply(.mark(.bold), to: "abc", selection: 5..<9)
        XCTAssertEqual(result.text, "abc****")
        XCTAssertEqual(result.selection, 5..<5)
        XCTAssertEqual(MarkdownFormatting.apply(.kind(.bullet), to: "", selection: 0..<0).text, "- ")
    }

    /// A task's notes keep their lines as typed (Reminders has no Markdown), and their marks still show.
    func testTaskNotesKeepTheirLines() {
        let notes = "Bring the **forms**\nCall before 5\n- [ ] Passport photos"
        XCTAssertEqual(MarkdownParser.blocks(notes, keepsLineBreaks: true), [
            .paragraph("Bring the **forms**\nCall before 5"),
            .check(done: false, text: "Passport photos", line: 2),
        ])
        XCTAssertEqual(MarkdownParser.blocks(notes).first, .paragraph("Bring the **forms** Call before 5"))
    }
}
