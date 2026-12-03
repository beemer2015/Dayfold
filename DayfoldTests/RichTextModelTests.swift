import Foundation
import XCTest
@testable import Dayfold

// Rich-text notes, part 1: the stored model, Markdown in and out, the Note helpers and the planner file.
// No views. Files are written only to the temporary folder, never to the real planner.json.

private func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(ok, what, file: file, line: line)
}

private struct LCG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s } }

@MainActor
final class RichTextModelTests: XCTestCase {
    func testModelMarkdownNoteHelpersAndStore() throws {
        // ---- Markdown → rich
        let kitchen = SampleData.make().notes[0]
        check(kitchen.rich != nil && kitchen.title == "Kitchen refresh", "sample data's first note is rich")
        let doc = kitchen.rich!
        check(doc.blocks.map(\.kind) == [.heading1, .paragraph, .heading2, .done, .done, .todo, .todo, .heading2, .bullet, .bullet, .quote], "block kinds from Markdown")
        check(doc.blocks[1].runs == [RichRun("Budget is "), RichRun("£2,400", .bold), RichRun(", aiming to finish "), RichRun("before the holidays", .highlight), RichRun(".")], "bold and <mark> runs")
        check(doc.blocks[10].runs == [RichRun("Ask Sam about the "), RichRun("electrician", .underline), RichRun(" they used.")], "<u> run")
        check(doc.plainText.hasPrefix("Kitchen refresh\nBudget is £2,400, aiming"), "plain text has no markup")
        check(doc.checkCounts == (2, 4), "check counts")
        check(RichDocument(markdown: doc.markdown) == doc, "rich → Markdown → rich is exact")
        check(doc.markdown == RichDocument(markdown: doc.markdown).markdown, "Markdown export is a fixed point")
        check(kitchen.body == doc.markdown && kitchen.body.contains("Budget is **£2,400**, aiming to finish <mark>before the holidays</mark>."), "body holds the Markdown rendering: \(kitchen.body.components(separatedBy: "\n")[2])")

        let review = RichDocument(markdown: SampleData.make().notes[1].body)
        check(review.blocks.map(\.kind) == [.heading2, .numbered, .numbered, .heading2, .todo, .todo, .paragraph], "numbered list and code block kinds")
        check(review.blocks.last?.runs == [RichRun("rollout: 10% → 50% → 100%", .code)], "a fenced code line becomes a monospaced paragraph")
        check(review.markdown.hasSuffix("```\nrollout: 10% → 50% → 100%\n```"), "and goes back into a fence")
        let fenced = RichDocument(markdown: "```\nlet a = 1\n\n    indented()\n```\nafter")
        check(fenced.blocks.map(\.text) == ["let a = 1", "", "    indented()", "after"] && RichDocument(markdown: fenced.markdown) == fenced, "blank lines and indentation inside a fence survive: \(fenced.markdown.debugDescription)")
        check(RichDocument(markdown: "a\n\n---\n\nb").blocks.map(\.text) == ["a", "---", "b"] && RichDocument(markdown: "a\n\n---\n\nb").markdown == "a\n\n---\n\nb", "a divider stays a --- line")
        check(RichDocument(markdown: "one\ntwo\n\nthree").blocks.map(\.text) == ["one two", "three"], "soft-wrapped lines join into one paragraph")
        check(RichDocument(markdown: "").blocks.isEmpty && RichDocument().markdown == "" && RichDocument().isBlank, "empty in, empty out")

        // ---- inline import details
        check(RichMarkdown.inline("a <mark><u>b</u></mark> c") == [RichRun("a "), RichRun("b", [.highlight, .underline]), RichRun(" c")], "neighbouring tags, which Foundation hands over as one run")
        check(RichMarkdown.inline("<b>x</b> <i>y</i> <s>z</s> <strong>w</strong> <em>v</em> <del>t</del> <code>c</code>").map(\.marks) == [.bold, [], .italic, [], .strikethrough, [], .bold, [], .italic, [], .strikethrough, [], .code], "tag spellings")
        check(RichMarkdown.inline("x <span>y</span> <br> z").map(\.text).joined() == "x <span>y</span> <br> z", "tags notes don't know stay as text")
        check(RichMarkdown.inline("![chart](https://example.com/c.png)") == [RichRun("chart", link: "https://example.com/c.png")], "an image keeps its address as a link")
        check(RichMarkdown.inline("see https://example.com now")[1] == RichRun("https://example.com", link: "https://example.com"), "bare addresses become links")
        check(RichMarkdown.inline("2 * 3 * 4 and snake_case_name and ==x==") == [RichRun("2 * 3 * 4 and snake_case_name and ==x==")], "stray stars, underscores and == are plain text")
        check(RichMarkdown.inline("***both*** ~~gone~~ `code` [site](https://example.com)") == [RichRun("both", [.bold, .italic]), RichRun(" "), RichRun("gone", .strikethrough), RichRun(" "), RichRun("code", .code), RichRun(" "), RichRun("site", link: "https://example.com")], "standard inline Markdown")

        // ---- inline export details
        func md(_ runs: [RichRun]) -> String { RichMarkdown.inline(runs) }
        check(md([RichRun("plain "), RichRun("bold", .bold), RichRun(" and "), RichRun("both", [.bold, .italic]), RichRun("ital", .italic)]) == "plain **bold** and ***both***<i>ital</i>", "touching styles: the second one uses tags")
        check(md([RichRun("£2,400", .bold), RichRun(" (ok)", .italic)]) == "**£2,400** *(ok)*", "punctuation at the edges is fine next to spaces: \(md([RichRun("£2,400", .bold), RichRun(" (ok)", .italic)]))")
        check(md([RichRun("un"), RichRun("believ", .bold), RichRun("able")]) == "un**believ**able", "bold inside a word")
        check(md([RichRun("a"), RichRun("(b)", .bold), RichRun("c")]) == "a<b>(b)</b>c", "punctuation edges inside a word need tags")
        check(md([RichRun("x", [.bold, .strikethrough]), RichRun(" "), RichRun("y", .strikethrough)]) == "<s>**x**</s> ~~y~~", "strike with bold uses one kind of delimiter")
        check(md([RichRun("bold ", .bold), RichRun("then")]) == "**bold** then", "edge spaces move outside the markers")
        check(md([RichRun("hi bold", [.highlight, .bold]), RichRun(" lit", .highlight)]) == "<mark>**hi bold** lit</mark>", "highlight spans runs")
        check(md([RichRun("x = 1", .code), RichRun(" "), RichRun("a`b", .code), RichRun(" "), RichRun("c", [.code, .bold])]) == "`x = 1` <code>a\\`b</code> <b><code>c</code></b>", "code spans: \(md([RichRun("x = 1", .code), RichRun(" "), RichRun("a`b", .code), RichRun(" "), RichRun("c", [.code, .bold])]))")
        check(md([RichRun("site", .bold, link: "https://example.com")]) == "<b>[site](https://example.com)</b>", "emphasis goes outside a link")
        check(md([RichRun("https://example.com", link: "https://example.com")]) == "<https://example.com>", "a link that is its own text")
        check(md([RichRun("wow!"), RichRun("site", link: "https://e.com/a_(b)")]) == "wow\\![site](<https://e.com/a_(b)>)", "no accidental image; brackets in an address")
        check(RichMarkdown.escape("2 * 3, snake_case, _x_, <u>, [a], back\\slash, ~~, Tom & Jerry, &amp; a`b") == "2 \\* 3, snake_case, \\_x\\_, \\<u>, \\[a\\], back\\\\slash, \\~\\~, Tom & Jerry, \\&amp; a\\`b", "escaping leaves ordinary prose alone: \(RichMarkdown.escape("2 * 3, snake_case, _x_, <u>, [a], back\\slash, ~~, Tom & Jerry, &amp; a`b"))")
        let tricky = RichDocument(blocks: ["# not a heading", "1. not a list", "- not a bullet", "> not a quote", "```not a fence", "  # indented"].map { RichBlock(.paragraph, $0) } + [RichBlock(.bullet, "[ ] not a checkbox"), RichBlock(.bullet, ""), RichBlock(.todo, "   "), RichBlock(.numbered, "one"), RichBlock(.numbered, "two"), RichBlock(.paragraph, "gap"), RichBlock(.numbered, "again")])
        let trickyBack = RichDocument(markdown: tricky.markdown)
        check(trickyBack.blocks.map(\.kind) == [.paragraph, .paragraph, .paragraph, .paragraph, .paragraph, .paragraph, .bullet, .numbered, .numbered, .paragraph, .numbered] && trickyBack.blocks.map(\.text) == ["# not a heading", "1. not a list", "- not a bullet", "> not a quote", "```not a fence", "# indented", "[ ] not a checkbox", "one", "two", "gap", "again"], "paragraphs that look like blocks stay paragraphs; empty items are dropped")
        check(tricky.markdown.contains("1. one\n2. two\n\ngap\n\n1. again"), "numbering restarts after a break")

        // ---- model operations
        let d2 = RichDocument(blocks: [RichBlock(.paragraph, "Hello world"), RichBlock(.todo, "Buy milk"), RichBlock(.paragraph, "")])
        check(d2.plainText == "Hello world\nBuy milk\n" && d2.range(ofBlock: 1) == NSRange(location: 12, length: 8), "plain text and block ranges")
        check(d2.blockIndex(at: 11) == 0 && d2.blockIndex(at: 12) == 1 && d2.blockIndex(at: 21) == 2 && RichDocument().blockIndex(at: 0) == nil, "block index at offsets")
        let bolded = d2.toggling(.bold, in: NSRange(location: 6, length: 9))
        check(bolded.blocks[0].runs == [RichRun("Hello "), RichRun("world", .bold)] && bolded.blocks[1].runs == [RichRun("Buy", .bold), RichRun(" milk")], "toggle bold across blocks")
        check(bolded.toggling(.bold, in: NSRange(location: 6, length: 9)) == d2, "toggle bold off again")
        check(bolded.toggling(.bold, in: NSRange(location: 0, length: 11)).blocks[0].runs == [RichRun("Hello world", .bold)], "a partly bold selection turns all bold")
        check(bolded.marks(in: NSRange(location: 6, length: 5)) == .bold && bolded.marks(in: NSRange(location: 0, length: 11)) == [] && bolded.marks(in: NSRange(location: 11, length: 0)) == .bold, "marks in a selection and at the caret")
        check(d2.togglingCheck(at: 1).blocks[1].kind == .done && d2.togglingCheck(at: 1).togglingCheck(at: 1) == d2 && d2.togglingCheck(at: 0) == d2 && d2.togglingCheck(at: 9) == d2, "toggle check")
        check(d2.settingKind(.bullet, in: NSRange(location: 3, length: 12)).blocks.map(\.kind) == [.bullet, .bullet, .paragraph], "set kind over a selection")
        check(d2.settingKind(.todo, in: NSRange(location: 14, length: 0)).blocks[1].kind == .paragraph, "the same kind again turns it back into a paragraph")
        check(d2.settingKind(.heading1, in: NSRange(location: 0, length: 12)).blocks.map(\.kind) == [.heading1, .todo, .paragraph], "a selection ending just after a newline leaves the next block alone")
        check(RichBlock(.paragraph, [RichRun("a", .bold), RichRun(""), RichRun("b", .bold), RichRun("c")]).normalized().runs == [RichRun("ab", .bold), RichRun("c")], "normalising joins like runs")
        check(RichDocument(blocks: [RichBlock(.bullet, "a"), RichBlock(.bullet, "")]).withCarrierParagraph().blocks.count == 3 && d2.withCarrierParagraph() == d2, "carrier paragraph only after a trailing empty item")

        // ---- Codable
        let json = String(data: try JSONEncoder().encode(doc), encoding: .utf8)!
        check(try JSONDecoder().decode(RichDocument.self, from: Data(json.utf8)) == doc, "codable round trip (\(json.utf8.count) bytes of JSON for \(kitchen.body.utf8.count) bytes of Markdown)")
        let lenient = #"{"blocks":[{"k":"callout","r":[{"t":"hi","m":4096,"zzz":1}]},{}],"future":true}"#
        let l = try JSONDecoder().decode(RichDocument.self, from: Data(lenient.utf8))
        check(l.blocks.count == 2 && l.blocks[0].kind == .paragraph && l.blocks[0].text == "hi" && l.blocks[0].runs[0].marks.rawValue == 4096 && l.blocks[1].runs.isEmpty, "unknown kinds, marks and keys decode leniently")
        check(try JSONDecoder().decode(RichDocument.self, from: Data(#"{"blocks":"nonsense"}"#.utf8)).blocks.isEmpty, "a document this build cannot read decodes as empty, without throwing")
        let oldNote = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Old","body":"- [ ] x","icon":"📝","tags":[],"isFavorite":false,"createdAt":0,"updatedAt":0}"#
        let n = try JSONDecoder().decode(Note.self, from: Data(oldNote.utf8))
        check(n.rich == nil && n.body == "- [ ] x", "a note saved before rich text existed decodes")
        check(!String(data: try JSONEncoder().encode(Note(title: "T")), encoding: .utf8)!.contains("rich"), "nil rich is left out of the JSON")

        // ---- Note helpers
        var note = Note(title: "Plan", body: "# Plan\n\nSome **bold** idea with <mark>marks</mark>")
        check(NoteFormat.initial(for: note, preferred: .rich) == .markdown && NoteFormat.initial(for: Note(title: "New"), preferred: .rich) == .rich && NoteFormat.initial(for: Note(title: "New"), preferred: .markdown) == .markdown, "a Markdown note opens as Markdown; an empty one follows the preference")
        check(note.snippet == "Some bold idea with marks" && note.searchText == note.body, "Markdown note: snippet without markup")
        note.setRich(RichDocument(markdown: note.body))
        check(note.rich != nil && note.usableRich == note.rich && NoteFormat.initial(for: note, preferred: .markdown) == .rich, "setRich makes it a rich note")
        check(note.searchText == "Plan\nSome bold idea with marks" && note.snippet == "Some bold idea with marks" && note.body == "# Plan\n\nSome **bold** idea with <mark>marks</mark>", "rich note: search text, snippet and Markdown body")
        note.append(markdown: "- [ ] follow up")
        check(note.rich?.blocks.last == RichBlock(.todo, "follow up") && note.body.hasSuffix("\n\n- [ ] follow up"), "append to a rich note")
        note.setMarkdown(note.body)
        check(note.rich == nil, "setMarkdown makes it a Markdown note again")
        note.append(markdown: "tail")
        check(note.body.hasSuffix("- [ ] follow up\n\ntail"), "append to a Markdown note")
        var broken = Note(title: "B", body: "still here"); broken.rich = RichDocument()
        check(broken.usableRich == nil && broken.searchText == "still here" && NoteFormat.initial(for: broken, preferred: .rich) == .markdown, "an empty rich value beside real Markdown is ignored")
        check(Note(title: "E").snippet == "No text yet", "empty note snippet")

        // ---- the store: old files load, rich notes survive a save and reload (in a scratch folder, never the real container)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("planner.json")
        let old = ##"{"mode":"local","local":{"events":[],"tasks":[],"folders":[],"calendars":[]},"notes":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Old","body":"# Old\n- [ ] x","icon":"📝","tags":[],"isFavorite":false,"createdAt":0,"updatedAt":0}],"habits":[],"taskMeta":{}}"##
        try Data(old.utf8).write(to: url)
        let first = PlannerStore(fileURL: url)
        check(first.errorMessage == nil && first.notes.count == 1 && first.notes[0].rich == nil && first.notes[0].body == "# Old\n- [ ] x", "an older planner.json loads with its Markdown note untouched")
        var converted = first.notes[0]
        converted.setRich(RichDocument(markdown: converted.body).togglingCheck(at: 1))
        first.saveNote(converted)
        first.flush()
        let second = PlannerStore(fileURL: url)
        check(second.errorMessage == nil && second.notes[0].rich?.blocks == [RichBlock(.heading1, "Old"), RichBlock(.done, "x")] && second.notes[0].body == "# Old\n\n- [x] x", "a converted note survives save and reload")
        // a future build's file: unknown block kind and an unreadable rich value must not make the file unreadable
        let future = ##"{"mode":"local","local":{"events":[],"tasks":[],"folders":[],"calendars":[]},"notes":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"A","body":"kept","icon":"📝","tags":[],"isFavorite":false,"createdAt":0,"updatedAt":0,"rich":{"blocks":[{"k":"table","r":[{"t":"cell"}]}]}},{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","title":"B","body":"kept too","icon":"📝","tags":[],"isFavorite":false,"createdAt":0,"updatedAt":0,"rich":{"blocks":17}}],"habits":[],"taskMeta":{}}"##
        try Data(future.utf8).write(to: url)
        let third = PlannerStore(fileURL: url)
        check(third.errorMessage == nil && third.notes.count == 2 && third.notes[0].usableRich?.blocks == [RichBlock(.paragraph, "cell")] && third.notes[1].usableRich == nil && third.notes[1].searchText == "kept too", "a file from a newer build still loads")
    }

    /// Rich → Markdown → rich on 1,000 random documents built from characters Markdown cares about.
    func testMarkdownRoundTripFuzz() {
        var rng = LCG(s: 42)
        let words = ["alpha", "beta", "2", "*", "_", "`", "<", ">", "[", "]", "\\", "~", "~~", "=", "==", "#", "-", "1.", "&", "&amp;", "!", "|", "é", "日本", "😀", "a*b", "snake_case", "<u>", "</mark>", "<b>", "**", "(x)", "x`y", "```", ".", ":", "+", "- [ ]", "\"q\"", "---", ">", "x\u{2028}y", "a\tb", "$5", "(", ")", "'"]
        func text() -> String {
            let n = Int.random(in: 1...4, using: &rng)
            return (0..<n).map { _ in words.randomElement(using: &rng)! }.joined(separator: Bool.random(using: &rng) ? " " : "")
        }
        func marks() -> RichMarks {
            var m: RichMarks = []
            for bit in [RichMarks.bold, .italic, .underline, .strikethrough, .highlight, .code] where Int.random(in: 0..<4, using: &rng) == 0 { m.insert(bit) }
            return m
        }
        func block() -> RichBlock {
            let kind = RichBlock.Kind.allCases.randomElement(using: &rng)!
            let n = Int.random(in: 1...5, using: &rng)
            var runs: [RichRun] = []
            let allCode = kind == .paragraph && Int.random(in: 0..<6, using: &rng) == 0
            for i in 0..<n {
                var t = text()
                if i > 0, Bool.random(using: &rng) { t = " " + t }
                if i < n - 1, Bool.random(using: &rng) { t += " " }
                let r = Int.random(in: 0..<12, using: &rng)
                let link = r == 0 ? "https://example.com/a_b?c=d&e=f" : r == 1 ? "https://example.com/x_(y)" : nil
                if r == 2 { runs.append(RichRun("https://example.com/self", marks(), link: "https://example.com/self")); continue }
                runs.append(RichRun(t, allCode ? .code : marks(), link: allCode ? nil : link))
            }
            return RichBlock(kind, runs).normalized()
        }
        /// Per-character view that ignores how runs are split. Spaces only keep underline and highlight.
        func flat(_ b: RichBlock) -> [String] {
            var out: [String] = []
            for r in b.runs { for ch in r.text { out.append(ch == " " ? " |\(r.marks.intersection([.underline, .highlight]).rawValue)" : "\(ch)|\(r.marks.rawValue)|\(r.link ?? "")") } }
            while out.first?.hasPrefix(" |") == true || out.first?.hasPrefix("\t|") == true { out.removeFirst() }
            while out.last?.hasPrefix(" |") == true || out.last?.hasPrefix("\t|") == true { out.removeLast() }
            return out
        }
        func show(_ b: RichBlock) -> String { "\(b.kind) " + b.runs.map { "\($0.text.debugDescription)/\($0.marks.rawValue)\($0.link == nil ? "" : "/L")" }.joined(separator: ",") }
        var bad = 0, total = 0
        var categories: [String: Int] = [:]
        func fail(_ why: String, _ doc: RichDocument, _ md: String, _ back: RichDocument) {
            bad += 1
            categories[why, default: 0] += 1
            if categories[why]! <= 5 { print("[\(why)]\n   doc: ", doc.blocks.map(show), "\n   md:  ", md.debugDescription, "\n   back:", back.blocks.map(show)) }
        }
        for _ in 0..<1000 {
            let count = Int.random(in: 1...5, using: &rng)
            let doc = RichDocument(blocks: (0..<count).map { _ in block() }.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
            let md = doc.markdown
            let back = RichDocument(markdown: md)
            total += 1
            // Edge whitespace on a space inside wide marks can differ; compare per block.
            if back.blocks.count != doc.blocks.count { fail("blockcount", doc, md, back); continue }
            var why: String?
            for (a, b) in zip(doc.blocks, back.blocks) {
                if a.kind != b.kind { why = "kind"; break }
                let codeLine = RichMarkdown.isCodeLine(a)
                if codeLine ? a.text != b.text : a.text.trimmingCharacters(in: .whitespaces) != b.text.trimmingCharacters(in: .whitespaces) { why = "text"; break }
                if flat(a) != flat(b) { why = "marks"; break }
            }
            if let why { fail(why, doc, md, back); continue }
            // Second export must be a fixed point.
            if back.markdown != RichDocument(markdown: back.markdown).markdown { fail("unstable", doc, md, back) }
        }
        XCTAssertEqual(bad, 0, "\(bad) of \(total) random documents did not survive rich → Markdown → rich: \(categories)")
    }
}
