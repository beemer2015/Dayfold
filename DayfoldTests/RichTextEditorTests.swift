import AppKit
import SwiftUI
import XCTest
@testable import Dayfold

// Rich-text notes, part 2: the text view and the editor around it. Everything runs with nobody at the
// keyboard: text views live in windows that are never put on screen, mouse and key presses are made-up
// events, and copy and paste uses a pasteboard of its own, never the clipboard.

private func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(ok, what, file: file, line: line)
}

private func spin(_ time: TimeInterval = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }

/// The copy and paste checks use a pasteboard with a name of their own. If the sandboxed test host is
/// not allowed one, they are left out rather than falling back to the clipboard.
private func privatePasteboardWorks() -> Bool {
    let board = NSPasteboard(name: NSPasteboard.Name("dayfold-tests-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    board.clearContents()
    return board.setString("x", forType: .string) && board.string(forType: .string) == "x"
}

@MainActor @Observable private final class Model { var doc: RichDocument; var edits = 0; init(_ d: RichDocument) { doc = d } }

private struct Harness: View {
    var model: Model
    var controller: RichEditorController
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { FormattingBar(marks: controller.marks, kind: controller.kind, perform: controller.perform); Spacer(minLength: 0) }.padding(.horizontal, 24).padding(.vertical, 8)
            Divider()
            RichTextEditor(document: Binding(get: { model.doc }, set: { model.doc = $0; model.edits += 1 }), controller: controller)
                .overlay(alignment: .topLeading) {
                    if model.doc.isBlank { Text("Start writing…").foregroundStyle(.tertiary).padding(.leading, 25).padding(.top, 16).allowsHitTesting(false) }
                }
        }
        .frame(width: 640, height: 420)
    }
}

private func ms(_ body: () -> Void) -> Double { let t = CFAbsoluteTimeGetCurrent(); body(); return (CFAbsoluteTimeGetCurrent() - t) * 1000 }
private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let v = view as? T { return v }
    for sub in view.subviews { if let v = find(type, in: sub) { return v } }
    return nil
}

@MainActor private func fresh(_ doc: RichDocument, undo: UndoManager? = nil) -> (NSWindow, RichTextView) {
    let (scroll, tv) = RichTextView.makeScrollable()
    scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 420)
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = scroll
    tv.load(doc); window.makeFirstResponder(tv); scroll.layoutSubtreeIfNeeded(); spin(0.1)
    return (window, tv)
}

/// True when every character on screen has the font, colour and paragraph kind its block and marks call for.
@MainActor private func looksLikeModel(_ tv: RichTextView) -> Bool {
    let storage = tv.textStorage!
    let styled = RichTextStyler.attributedString(for: tv.document)
    guard styled.string == storage.string else { return false }
    for i in 0..<storage.length {
        let a = storage.attributes(at: i, effectiveRange: nil), b = styled.attributes(at: i, effectiveRange: nil)
        guard (a[.font] as? NSFont) == (b[.font] as? NSFont), (a[.foregroundColor] as? NSColor) == (b[.foregroundColor] as? NSColor),
              RichTextStyler.kind(of: a[.paragraphStyle] as? NSParagraphStyle) == RichTextStyler.kind(of: b[.paragraphStyle] as? NSParagraphStyle) else {
            print("   mismatch at \(i) '\((storage.string as NSString).substring(with: NSRange(location: i, length: 1)))': \(String(describing: a[.font])) vs \(String(describing: b[.font]))")
            return false
        }
    }
    return true
}

@MainActor @Observable private final class NoteModel { var draft: Note; var format: NoteFormat; init(_ d: Note, _ f: NoteFormat) { draft = d; format = f } }
private struct BodyHarness: View {
    @Bindable var model: NoteModel
    var controller: RichEditorController
    var body: some View { NoteBodyEditor(draft: $model.draft, format: $model.format, controller: controller).frame(width: 640, height: 420) }
}

@MainActor
final class RichTextEditorTests: XCTestCase {
    // MARK: The text view

    func testTextView() {
        let doc = RichDocument(blocks: [
            RichBlock(.heading1, "Kitchen refresh"),
            RichBlock(.paragraph, [RichRun("Budget is "), RichRun("£2,400", .bold), RichRun(", "), RichRun("italic", .italic), RichRun(", "), RichRun("underline", .underline), RichRun(", "), RichRun("struck", .strikethrough), RichRun(", "), RichRun("highlight", .highlight), RichRun(", "), RichRun("code()", .code), RichRun(", "), RichRun("bold italic", [.bold, .italic]), RichRun(" and a "), RichRun("link", link: "https://example.com"), RichRun(".")]),
            RichBlock(.heading2, "To do"),
            RichBlock(.done, "Measure the worktop"),
            RichBlock(.todo, [RichRun("Get "), RichRun("two", .bold), RichRun(" quotes for fitting, which is a long line that should wrap and hang under the text not the tick")]),
            RichBlock(.todo, "Order cabinet handles"),
            RichBlock(.heading3, "Ideas"),
            RichBlock(.bullet, "Open shelving by the window"),
            RichBlock(.bullet, "Warm white under-cabinet lights"),
            RichBlock(.numbered, "First"), RichBlock(.numbered, "Second"),
            RichBlock(.paragraph, "A paragraph between two numbered lists"),
            RichBlock(.numbered, "Starts again at one"),
            RichBlock(.quote, "Ask Sam about the electrician they used."),
            RichBlock(.paragraph, ""),
            RichBlock(.paragraph, "Last line"),
        ])

        // Pure round trip through the styler, no view involved.
        let styled = RichTextStyler.attributedString(for: doc)
        check(styled.string == doc.plainText, "styled string equals plainText")
        check(RichTextStyler.document(from: styled) == doc, "styler → extractor round trip is exact")

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let (scroll, tv) = RichTextView.makeScrollable()
            scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 520)
            let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.backgroundColor = .windowBackgroundColor
            window.contentView = scroll
            tv.drawsBackground = true; tv.backgroundColor = .textBackgroundColor
            tv.load(doc)
            scroll.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard appearance == .aqua else { continue }

            check(tv.textLayoutManager != nil, "text view is TextKit 2")
            check(tv.document == doc, "document read back from the live text view equals what was loaded")

            // --- formatting commands
            let ns = tv.string as NSString
            tv.setSelectedRange(ns.range(of: "Budget"))
            tv.toggle(.bold)
            check(tv.document.blocks[1].runs.first == RichRun("Budget", .bold), "toggle bold on selection")
            check(tv.selectionState.marks.contains(.bold), "selection state reports bold")
            tv.toggle(.highlight)
            check(tv.document.blocks[1].runs.first == RichRun("Budget", [.bold, .highlight]), "highlight on top of bold")
            tv.undoManager?.undo(); tv.undoManager?.undo()
            check(tv.document == doc, "undo twice restores the original (undoManager: \(tv.undoManager != nil))")

            tv.setSelectedRange(NSRange(location: ns.range(of: "Open shelving").location + 3, length: 0))
            tv.setKind(.todo)
            check(tv.document.blocks[7].kind == .todo && tv.document.blocks[8].kind == .bullet, "caret-only setKind changes one block")
            tv.setKind(.todo)
            check(tv.document.blocks[7].kind == .paragraph, "same kind again → paragraph")
            tv.setKind(.bullet)
            check(tv.document == doc, "back to bullet restores the document")

            // --- ticking: hit test geometry and synthetic mouse down
            let tlm = tv.textLayoutManager!, tcs = tv.textContentStorage!
            tlm.ensureLayout(for: tlm.documentRange)
            var todoPoint = NSPoint.zero, textPoint = NSPoint.zero
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
                let offset = tcs.offset(from: tcs.documentRange.location, to: fragment.rangeInElement.location)
                if offset == doc.range(ofBlock: 4).location, let line = fragment.textLineFragments.first {
                    let frame = fragment.layoutFragmentFrame
                    print("   todo fragment frame:", frame, "first line bounds:", line.typographicBounds, "lines:", fragment.textLineFragments.count, "glyphOrigin:", line.glyphOrigin)
                    let origin = tv.textContainerOrigin
                    todoPoint = NSPoint(x: origin.x + frame.minX + 14, y: origin.y + frame.minY + line.typographicBounds.midY)  // on the ○
                    textPoint = NSPoint(x: origin.x + frame.minX + 60, y: todoPoint.y)  // on the words
                }
                return true
            }
            check(tv.checkBlockIndex(at: todoPoint) == 4, "gutter point hits the todo block (point \(todoPoint))")
            check(tv.checkBlockIndex(at: textPoint) == nil, "point on the text does not hit")
            let bulletY = todoPoint.y + 120
            check(tv.checkBlockIndex(at: NSPoint(x: todoPoint.x, y: bulletY)) == nil, "gutter of a non-check block does not hit")
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: tv.convert(todoPoint, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if tv.checkBlockIndex(at: todoPoint) != nil { tv.mouseDown(with: event) }
            check(tv.document.blocks[4].kind == .done, "mouseDown on the marker ticks the item")
            check(tv.document.blocks[4].runs.contains { $0.marks.contains(.bold) } && !tv.document.blocks[4].runs.contains { $0.marks.contains(.strikethrough) }, "ticked item keeps its bold run and gains no stored strikethrough")
            let tickedColour = tv.textStorage!.attribute(.foregroundColor, at: doc.range(ofBlock: 4).location, effectiveRange: nil) as? NSColor
            check(tickedColour == NSColor.secondaryLabelColor && tv.textStorage!.attribute(.strikethroughStyle, at: doc.range(ofBlock: 4).location, effectiveRange: nil) == nil, "ticked item is drawn dimmed, not struck")
            if tv.checkBlockIndex(at: todoPoint) != nil { tv.mouseDown(with: event) }
            check(tv.document == doc, "second mouseDown unticks")

            // --- Return behaviour
            window.makeFirstResponder(tv)
            func caret(afterBlock i: Int) { let r = tv.document.range(ofBlock: i); tv.setSelectedRange(NSRange(location: NSMaxRange(r), length: 0)) }
            caret(afterBlock: 0); tv.insertNewline(nil); tv.insertText("after heading", replacementRange: tv.selectedRange())
            check(tv.document.blocks[1] == RichBlock(.paragraph, "after heading"), "Return at end of heading starts a body paragraph: \(tv.document.blocks[1])")
            caret(afterBlock: 4); tv.insertNewline(nil); tv.insertText("new task", replacementRange: tv.selectedRange())
            check(tv.document.blocks[5] == RichBlock(.todo, "new task"), "Return after a done item starts an unticked item: \(tv.document.blocks[5])")
            caret(afterBlock: 6); tv.insertNewline(nil); tv.insertText("next", replacementRange: tv.selectedRange())
            check(tv.document.blocks[7] == RichBlock(.todo, "next"), "Return after a todo continues the checklist")
            tv.insertNewline(nil)
            check(tv.document.blocks[8].kind == .todo && tv.document.blocks[8].text.isEmpty, "Return makes an empty item")
            tv.insertNewline(nil)
            print("   after Return on empty item:", tv.document.blocks[7...9].map { "\($0.kind):\($0.text)" })
            check(tv.document.blocks[8].kind == .paragraph, "Return on an empty item ends the list")

            // --- typing into an empty document and at the very end
            tv.load(RichDocument(blocks: [RichBlock(.paragraph, "")]))
            tv.setKind(.heading2)
            check(tv.document.blocks == [RichBlock(.heading2, "")], "heading on an empty document is held in typing attributes")
            tv.insertText("Title", replacementRange: tv.selectedRange())
            check(tv.document.blocks == [RichBlock(.heading2, "Title")], "typed heading")
            tv.load(RichDocument(blocks: [RichBlock(.paragraph, "")]))
            tv.setKind(.todo)
            check(tv.document.blocks == [RichBlock(.todo, ""), RichBlock(.paragraph, "")], "list kind on an empty document adds a carrier line: \(tv.document.blocks.map { "\($0.kind)" })")
            tv.insertText("first", replacementRange: tv.selectedRange())
            tv.insertNewline(nil)
            check(tv.document.blocks == [RichBlock(.todo, "first"), RichBlock(.todo, ""), RichBlock(.paragraph, "")], "typed + Return: \(tv.document.blocks.map { "\($0.kind):\($0.text)" })")
            tv.toggle(.bold); tv.insertText("b", replacementRange: tv.selectedRange())
            check(tv.document.blocks[1] == RichBlock(.todo, [RichRun("b", .bold)]), "toggle bold with no selection applies to typed text")
            tv.toggleCheckAtCaret()
            check(tv.document.blocks[1].kind == .done, "toggleCheckAtCaret")
            // a document that ends in an empty list item survives load
            tv.load(RichDocument(blocks: [RichBlock(.bullet, "a"), RichBlock(.bullet, "")]))
            check(tv.document.blocks == [RichBlock(.bullet, "a"), RichBlock(.bullet, ""), RichBlock(.paragraph, "")], "load keeps a trailing empty list item")
            // caret elsewhere: trailing empty line is a plain paragraph whatever the typing attributes say
            tv.load(RichDocument(blocks: [RichBlock(.heading1, "H"), RichBlock(.paragraph, "")]))
            tv.setSelectedRange(NSRange(location: 1, length: 0))
            check(tv.document.blocks == [RichBlock(.heading1, "H"), RichBlock(.paragraph, "")], "trailing line is not coloured by typing attributes elsewhere")
            // select all + delete
            tv.selectAll(nil); tv.delete(nil)
            print("   after select all + delete:", tv.document.blocks)
            check(tv.document.blocks == [RichBlock(.paragraph, "")], "select all + delete leaves one empty paragraph")
            tv.insertText("fresh", replacementRange: tv.selectedRange())
            check(tv.document.blocks == [RichBlock(.paragraph, "fresh")], "typing after deleting everything is body text")

            // --- copy and paste through a private pasteboard (never the user's clipboard)
            if privatePasteboardWorks() {
                let board = NSPasteboard(name: NSPasteboard.Name("dayfold-probe-\(UUID().uuidString)"))
                defer { board.releaseGlobally() }
                tv.load(doc)
                tv.selectAll(nil)
                check(tv.writeSelection(to: board, types: tv.writablePasteboardTypes), "selection written as RTF")
                let (_, other) = RichTextView.makeScrollable()
                other.load(RichDocument(blocks: [RichBlock(.paragraph, "")]))
                check(other.readablePasteboardTypes.count == 3 && board.types?.contains(RichTextView.blocksPasteboardType) == true && board.data(forType: .rtf) != nil, "Dayfold blocks, RTF and plain text are accepted: \(other.readablePasteboardTypes.map(\.rawValue))")
                check(other.readSelection(from: board), "RTF read back the way Paste does it")
                let pasted = other.document
                for (a, b) in zip(doc.blocks, pasted.blocks) where a != b { print("   COPY DIFF want:", a, "\n             got:", b) }
                check(pasted == doc, "copy all + paste into an empty note reproduces the document (\(pasted.blocks.count) vs \(doc.blocks.count) blocks)")
                // the same text arriving as RTF only (as if copied in another app): lists, bold and headings survive; ticks and quotes become bullets
                let rtfOnly = NSPasteboard(name: NSPasteboard.Name("dayfold-probe-\(UUID().uuidString)"))
                defer { rtfOnly.releaseGlobally() }
                rtfOnly.declareTypes([.rtf], owner: nil)
                rtfOnly.setData(board.data(forType: .rtf), forType: .rtf)
                other.load(RichDocument(blocks: [RichBlock(.paragraph, "")]))
                check(other.readSelection(from: rtfOnly), "RTF-only pasteboard is read")
                let viaRTF = other.document
                let expectedViaRTF = RichDocument(blocks: doc.blocks.map { $0.kind.isCheck || $0.kind == .quote ? RichBlock(.bullet, $0.runs) : $0 })
                for (a, b) in zip(expectedViaRTF.blocks, viaRTF.blocks) where a != b { print("   RTF DIFF want:", a, "\n            got:", b) }
                check(viaRTF == expectedViaRTF, "RTF paste keeps headings, bullets, numbers and inline marks")
                // one pasted paragraph joins the block it lands in
                tv.setSelectedRange((tv.string as NSString).range(of: "£2,400"))
                _ = tv.writeSelection(to: board, types: tv.writablePasteboardTypes)
                other.load(RichDocument(blocks: [RichBlock(.bullet, "item"), RichBlock(.heading2, "Head")]))
                other.setSelectedRange(NSRange(location: 0, length: 0))
                _ = other.readSelection(from: board)
                check(other.document.blocks[0] == RichBlock(.bullet, [RichRun("£2,400", .bold), RichRun("item")]), "a pasted phrase at the start of a bullet stays in the bullet: \(other.document.blocks[0])")
                other.setSelectedRange(NSRange(location: (other.string as NSString).length, length: 0))
                _ = other.readSelection(from: board)
                check(other.document.blocks[1] == RichBlock(.heading2, "Head£2,400"), "pasted into a heading it takes the heading's look: \(other.document.blocks[1])")
                check(other.readSelection(from: board, type: NSPasteboard.PasteboardType("NSStringPboardType")) && other.document.blocks[1].text == "Head£2,400£2,400", "plain text paste still works")
            }

            // --- speed on a long note
            let big = RichDocument(blocks: (0..<3000).map { i in RichBlock(i % 7 == 0 ? .bullet : i % 3 == 0 ? .todo : .paragraph, [RichRun("Line \(i) with "), RichRun("some bold", .bold), RichRun(" and a bit more text to make it realistic.")]) })
            var t = Date(); let bigStyled = RichTextStyler.attributedString(for: big); let tStyle = Date().timeIntervalSince(t)
            t = Date(); let bigBack = RichTextStyler.document(from: bigStyled); let tRead = Date().timeIntervalSince(t)
            t = Date(); let bigMarkdown = big.markdown; let tExport = Date().timeIntervalSince(t)
            t = Date(); _ = RichDocument(markdown: bigMarkdown); let tImport = Date().timeIntervalSince(t)
            t = Date(); tv.load(big); let tLoad = Date().timeIntervalSince(t)
            tv.setSelectedRange(NSRange(location: 40, length: 0))
            t = Date(); tv.insertText("x", replacementRange: tv.selectedRange()); _ = tv.document; let tType = Date().timeIntervalSince(t)
            tv.setSelectedRange(NSRange(location: 40, length: 10))
            t = Date(); tv.toggle(.bold); let tBold = Date().timeIntervalSince(t)
            check(bigBack == big, "3000-block round trip")
            print(String(format: "   3000 blocks (%d chars): style %.0f ms, read back %.0f ms, export md %.0f ms, import md %.0f ms, load into view %.0f ms, one keystroke + read %.0f ms, toggle bold %.0f ms", bigStyled.length, tStyle * 1000, tRead * 1000, tExport * 1000, tImport * 1000, tLoad * 1000, tType * 1000, tBold * 1000))
        }

        // --- paste sanitising
        let foreign = NSMutableAttributedString(string: "Red Times bold\r\n", attributes: [.font: NSFont(name: "Times-Bold", size: 18)!, .foregroundColor: NSColor.red])
        let ps = NSMutableParagraphStyle(); ps.textLists = [NSTextList(markerFormat: .hyphen, options: 0)]
        foreign.append(NSAttributedString(string: "list item", attributes: [.font: NSFont(name: "Helvetica", size: 12)!, .paragraphStyle: ps, .underlineStyle: 1]))
        let clean = RichTextStyler.sanitized(foreign)
        check(RichTextStyler.document(from: clean) == RichDocument(blocks: [RichBlock(.heading2, "Red Times bold"), RichBlock(.bullet, [RichRun("list item", .underline)])]), "foreign text is reduced to supported formatting; large bold text becomes a heading: \(RichTextStyler.document(from: clean).blocks)")
        check((clean.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == NSColor.labelColor && (clean.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) == RichTheme.font(kind: .heading2, marks: []), "foreign colour and font are replaced")
    }

    // MARK: The editor inside a SwiftUI host

    func testEditorInSwiftUIHost() {
        let md = "# Kitchen refresh\n\nBudget is **£2,400**, aiming to finish <mark>before the holidays</mark>.\n\n## To do\n- [x] Measure the worktop\n- [ ] Get two quotes for fitting\n\n## Ideas\n- Open shelving by the window\n1. First\n2. Second\n\n> <u>Ask Sam</u> about the electrician they used."
        let original = RichDocument(markdown: md)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let model = Model(original)
            let controller = RichEditorController()
            let host = NSHostingView(rootView: Harness(model: model, controller: controller))
            host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.layoutSubtreeIfNeeded(); spin(0.5)
            guard let tv = find(RichTextView.self, in: host) else { check(false, "RichTextView is in the hosting view"); return }
            if appearance == .aqua {
                check(tv.frame.width > 500 && tv.enclosingScrollView!.frame.height > 300, "editor is laid out: \(tv.enclosingScrollView!.frame)")
                check(model.edits == 0 && model.doc == original, "showing a document writes nothing back")
                check(controller.kind == .heading1, "controller reports the caret's block kind after load: \(controller.kind)")
                check(tv.undoManager != nil && tv.undoManager !== window.undoManager, "the editor has its own undo manager, not the window's")
                // typing flows to the binding
                window.makeFirstResponder(tv)
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
                tv.insertText("!", replacementRange: tv.selectedRange())
                spin(0.1)
                check(model.edits == 1 && model.doc.blocks.last?.text.hasSuffix("used.!") == true, "typing updates the binding once (edits: \(model.edits))")
                check(model.doc.markdown.contains("> <u>Ask Sam</u> about the electrician they used.!"), "Markdown projection follows")
                print("   canUndo:", tv.undoManager?.canUndo as Any, "level:", tv.undoManager?.groupingLevel as Any, "allowsUndo:", tv.allowsUndo, "delegate:", tv.delegate != nil)
                tv.undoManager?.undo(); spin(0.1)
                print("   after undo:", tv.string.suffix(12).debugDescription, "edits:", model.edits)
                check(model.doc.blocks.last?.text.hasSuffix("used.") == true && model.edits == 2, "undo reaches the binding too (edits: \(model.edits))")
                check(model.doc.markdown.hasSuffix("they used."), "and the Markdown projection")
                tv.undoManager?.redo(); spin(0.1)
                check(model.doc.blocks.last?.text.hasSuffix("used.!") == true && model.edits == 3, "redo too (edits: \(model.edits))")
                // selection drives the bar state
                tv.setSelectedRange((tv.string as NSString).range(of: "£2,400")); spin(0.1)
                check(controller.marks == .bold && controller.kind == .paragraph, "selection on bold text lights Bold: \(controller.marks) \(controller.kind)")
                // a bar action goes through the controller
                controller.toggle(.italic); spin(0.1)
                check(model.doc.blocks[1].runs.contains(RichRun("£2,400", [.bold, .italic])) && controller.marks == [.bold, .italic], "controller.toggle formats the selection and refreshes state")
                // key equivalents
                func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
                    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
                }
                check(tv.performKeyEquivalent(with: key("u", 32, .command)), "⌘U handled"); spin(0.05)
                check(controller.marks.contains(.underline), "⌘U underlines")
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: "Get two").location, length: 0))
                check(tv.performKeyEquivalent(with: key("U", 32, [.command, .shift])), "⇧⌘U handled")
                check(model.doc.blocks[4].kind == .done, "⇧⌘U ticks the caret's item")
                check(tv.performKeyEquivalent(with: key("&", 26, [.command, .shift])), "⇧⌘7 handled")
                check(model.doc.blocks[4].kind == .bullet, "⇧⌘7 makes a bullet: \(model.doc.blocks[4].kind)")
                check(!tv.performKeyEquivalent(with: key("k", 40, .command)), "⌘K is left for the app")
                // backspace at start of a block clears its kind; tab does not nest
                tv.deleteBackward(nil)
                check(model.doc.blocks[4].kind == .paragraph && model.doc.blocks[4].text == "Get two quotes for fitting", "Backspace at the start of an item makes it a paragraph")
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: "Open shelving").location, length: 0))
                tv.insertTab(nil)
                check(model.doc.blocks.first { $0.text.contains("Open shelving") } == RichBlock(.bullet, "Open shelving by the window"), "Tab in a list item changes nothing")
                // insert blocks (transcripts)
                let before = model.doc.blocks.count
                controller.insert([RichBlock(.paragraph, "Transcript line"), RichBlock(.todo, "Follow up")]); spin(0.1)
                let i = model.doc.blocks.firstIndex { $0.text == "Transcript line" }
                check(model.doc.blocks.count == before + 2 && i != nil && model.doc.blocks[i! + 1] == RichBlock(.todo, "Follow up") && model.doc.blocks[i! - 1].text.contains("Open shelving"), "insert adds blocks after the caret's paragraph")
                // an outside change reloads the view; equal value does not
                var changed = model.doc; changed.blocks[0] = RichBlock(.heading1, "Renamed outside")
                let editsBefore = model.edits
                model.doc = changed; spin(0.3)
                check(tv.string.hasPrefix("Renamed outside\n") && model.edits == editsBefore, "external change is shown without echoing back")
                tv.setSelectedRange((tv.string as NSString).range(of: "£2,400")); spin(0.1)
            }
            if appearance == .darkAqua {
                model.doc = RichDocument(); spin(0.3)
            }
        }
    }

    // MARK: Screen and saved text stay the same; looking never converts; long notes; links

    func testEditingRulesReadOnlyViewAndConversion() throws {
        var fellBack = 0
        let token = NotificationCenter.default.addObserver(forName: NSTextView.didSwitchToNSLayoutManagerNotification, object: nil, queue: nil) { note in
            if note.object is RichTextView { fellBack += 1 }  // only the note editor; the host app has text views of its own
        }
        defer { NotificationCenter.default.removeObserver(token) }

        // ================= model: body and rich cannot drift
        var note = Note(title: "N", body: "# Plan\n\n- [ ] one\n- [x] two")
        check(note.format == .markdown && Note(title: "E").format == nil, "format: Markdown note, and nil for an empty note")
        note.body += "\n\nmore"
        check(note.rich == nil && note.format == .markdown, "writing body on a Markdown note leaves it Markdown")
        let spaced = RichDocument(blocks: [RichBlock(.heading1, "Plan"), RichBlock(.paragraph, ""), RichBlock(.todo, "one"), RichBlock(.todo, ""), RichBlock(.done, "two"), RichBlock(.paragraph, ""), RichBlock(.paragraph, "end")])
        note.setRich(spaced)
        check(note.rich == spaced && note.body == "# Plan\n\n- [ ] one\n- [x] two\n\nend" && note.format == .rich, "setRich stores the document as given (blank lines kept) and writes the Markdown: \(note.body.debugDescription)")
        note.body += "\n\nTranscript words"   // what code that knows nothing about rich text does
        check(note.format == .rich && note.rich?.blocks.last == RichBlock(.paragraph, "Transcript words") && note.rich?.markdown == note.body, "assigning body on a rich note rebuilds rich from it; the note stays rich")
        note.setRich(spaced)
        note.toggleCheck(markdownLine: 2)
        check(note.rich?.blocks.map(\.kind) == [.heading1, .paragraph, .done, .todo, .done, .paragraph, .paragraph] && note.rich?.blocks.count == 7 && note.body.contains("- [x] one"), "toggleCheck(markdownLine:) on a rich note ticks the right item and keeps blank lines and the empty item")
        note.toggleCheck(markdownLine: 3)
        check(note.rich?.blocks[4].kind == .todo && note.body.contains("- [ ] two"), "and the second item, counted past the empty one")
        note.toggleCheck(markdownLine: 99)
        check(note.rich?.blocks.count == 7, "a line that is not a checklist item changes nothing")
        var mdNote = Note(title: "M", body: "- [ ] a\n* [x] b")
        mdNote.toggleCheck(markdownLine: 1)
        check(mdNote.body == "- [ ] a\n* [ ] b" && mdNote.rich == nil, "toggleCheck on a Markdown note edits the source in place")
        mdNote.append(plainText: "5 * 3 is *not* markup\n\n# nor is this")
        check(mdNote.rich == nil && RichDocument(markdown: mdNote.body).blocks.suffix(2).map(\.text) == ["5 * 3 is *not* markup", "# nor is this"] && RichDocument(markdown: mdNote.body).blocks.suffix(2).allSatisfy { $0.kind == .paragraph && $0.runs.allSatisfy { $0.marks.isEmpty } }, "append(plainText:) to a Markdown note escapes what would be markup: \(mdNote.body.debugDescription)")
        note.append(plainText: " 5 * 3 is *not* markup \n")
        check(note.rich?.blocks.last == RichBlock(.paragraph, "5 * 3 is *not* markup") && note.rich?.blocks.count == 8, "append(plainText:) to a rich note adds plain paragraphs and keeps the rest")
        var emptyAppend = Note(title: "E"); emptyAppend.append(plainText: "  \n"); emptyAppend.append(plainText: "hello")
        check(emptyAppend.body == "hello" && emptyAppend.rich == nil, "append(plainText:) ignores blank text; an empty note takes Markdown")
        var conv = Note(title: "C", body: "# T\n\n* a\n  * nested\n\n1. x")
        conv.convert(to: .rich)
        check(conv.format == .rich && conv.rich?.blocks.map(\.kind) == [.heading1, .bullet, .bullet, .numbered] && conv.body == "# T\n\n- a\n- nested\n1. x", "convert(to: .rich) (nested list flattened, as documented): \(conv.body.debugDescription)")
        conv.convert(to: .markdown)
        check(conv.format == .markdown && conv.rich == nil && conv.body == "# T\n\n- a\n- nested\n1. x", "convert(to: .markdown) keeps the Markdown rendering")
        var blank = Note(title: "B"); blank.setRich(RichDocument(blocks: [RichBlock()]))
        check(blank.format == nil && NoteFormat.initial(for: blank, preferred: .markdown) == .markdown, "a rich note with nothing in it has no format yet")
        var broken = Note(title: "X", body: "still here"); broken.rich = RichDocument()
        check(broken.format == .markdown && broken.usableRich == nil, "an unreadable rich value beside real Markdown: a Markdown note")
        check(RichDocument(plainText: "a\r\n\n  b  \nc").blocks == [RichBlock(.paragraph, "a"), RichBlock(.paragraph, "b"), RichBlock(.paragraph, "c")], "RichDocument(plainText:)")

        // the store: a rich note changed by code that only writes body survives save and reload as a consistent rich note
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("planner.json")
        let store = PlannerStore(fileURL: url)
        var stored = store.addNote(title: "Voice"); stored.setRich(spaced); store.saveNote(stored)
        var later = store.notes[0]; later.body = later.body + "\n\nBuy oat milk."; store.saveNote(later); store.flush()
        let reloaded = PlannerStore(fileURL: url)
        check(reloaded.errorMessage == nil && reloaded.notes[0].format == .rich && reloaded.notes[0].rich?.blocks.last?.text == "Buy oat milk." && reloaded.notes[0].rich?.markdown == reloaded.notes[0].body, "store: body-only write on a rich note reloads consistent")

        // ================= text view: display follows the model after joins, and Undo restores kinds
        do {
            let original = RichDocument(blocks: [RichBlock(.paragraph, "abc"), RichBlock(.heading1, "Title"), RichBlock(.paragraph, "end")])
            let (_, tv) = fresh(original)
            tv.setSelectedRange(NSRange(location: 3, length: 0)); tv.deleteForward(nil); spin(0.05)
            check(tv.document.blocks.map(\.text) == ["abcTitle", "end"] && looksLikeModel(tv), "forward delete joining a heading onto a paragraph: screen matches what is saved (\(tv.document.blocks[0].runs.map { "\($0.text)/\($0.marks.rawValue)" }))")
            tv.undoManager?.undo(); spin(0.05)
            check(tv.document == original && looksLikeModel(tv), "one Undo brings the heading back as a heading: \(tv.document.blocks.map { "\($0.kind.rawValue):\($0.text)" })")
            tv.undoManager?.redo(); spin(0.05)
            check(tv.document.blocks.map(\.text) == ["abcTitle", "end"], "Redo joins again: \(tv.document.blocks.map { "\($0.kind.rawValue):\($0.text)" })")
            tv.restyleQuietly()
            check(looksLikeModel(tv), "and after the restyle the editor does on redo, screen matches")
        }
        do {
            let (_, tv) = fresh(RichDocument(blocks: [RichBlock(.heading2, "Head"), RichBlock(.paragraph, [RichRun("body "), RichRun("bold", .bold)])]))
            tv.setSelectedRange(NSRange(location: 5, length: 0)); tv.deleteBackward(nil); spin(0.05)
            check(tv.document == RichDocument(blocks: [RichBlock(.heading2, "Headbody bold")]) && looksLikeModel(tv), "Backspace joining a paragraph onto a heading: all heading font")
            tv.insertText("!", replacementRange: tv.selectedRange())
            check(tv.document.blocks[0].text == "Head!body bold" && looksLikeModel(tv), "typing at the join continues in the heading font")
        }
        do {
            let (_, tv) = fresh(RichDocument(blocks: [RichBlock(.done, "ticked"), RichBlock(.paragraph, "body text"), RichBlock(.numbered, "one"), RichBlock(.numbered, "two")]))
            tv.setSelectedRange(NSRange(location: 7, length: 0)); tv.deleteBackward(nil); spin(0.05)
            check(tv.document.blocks.map(\.kind) == [.done, .numbered, .numbered] && looksLikeModel(tv), "joining a paragraph onto a ticked item: dimmed like the item")
        }
        do {
            let original = RichDocument(blocks: [RichBlock(.heading1, "Title"), RichBlock(.paragraph, "abc"), RichBlock(.bullet, "item")])
            let (_, tv) = fresh(original)
            tv.setSelectedRange(NSRange(location: 3, length: 5)); tv.insertText("X", replacementRange: tv.selectedRange()); spin(0.05)
            check(tv.document.blocks.first == RichBlock(.heading1, "TitXc") && looksLikeModel(tv), "typing over a selection that spans a heading's end: screen matches")
            tv.undoManager?.undo(); spin(0.05); tv.restyleQuietly()
            check(tv.document == original && looksLikeModel(tv), "one Undo restores both paragraphs and their kinds: \(tv.document.blocks.map { "\($0.kind.rawValue):\($0.text)" })")
        }
        if privatePasteboardWorks() {  // paste two paragraphs into the middle of a heading, through the private pasteboard type
            let (_, tv) = fresh(RichDocument(blocks: [RichBlock(.heading1, "TitleRest"), RichBlock(.paragraph, "after")]))
            let board = NSPasteboard(name: NSPasteboard.Name("dayfold-critic-\(UUID().uuidString)")); defer { board.releaseGlobally() }
            board.clearContents()
            board.setData(try JSONEncoder().encode(RichDocument(blocks: [RichBlock(.paragraph, "a"), RichBlock(.bullet, "b")])), forType: RichTextView.blocksPasteboardType)
            tv.setSelectedRange(NSRange(location: 5, length: 0))
            check(tv.readSelection(from: board, type: RichTextView.blocksPasteboardType), "paste read")
            spin(0.05)
            check(tv.document.blocks.map(\.text) == ["Titlea", "bRest", "after"] && looksLikeModel(tv), "pasting paragraphs into a heading: screen matches (\(tv.document.blocks.map { "\($0.kind.rawValue):\($0.text)" }))")
        }
        do {  // numbering still continues on Return; nothing fights AppKit's own list handling
            let (_, tv) = fresh(RichDocument(blocks: [RichBlock(.numbered, "one"), RichBlock(.numbered, "two")]))
            tv.setSelectedRange(NSRange(location: 7, length: 0)); tv.insertNewline(nil); tv.insertText("three", replacementRange: tv.selectedRange()); spin(0.05)
            let lists = (0..<3).map { i -> NSTextList? in (tv.textStorage!.attribute(.paragraphStyle, at: tv.document.range(ofBlock: i).location, effectiveRange: nil) as? NSParagraphStyle)?.textLists.last }
            check(tv.document.blocks.prefix(3).map(\.kind) == [.numbered, .numbered, .numbered] && lists[0] != nil && lists[0] === lists[1] && lists[1] === lists[2], "Return continues the same numbered list")
            tv.insertNewline(nil); tv.insertNewline(nil); spin(0.05)
            check(tv.document.blocks.map(\.kind) == [.numbered, .numbered, .numbered, .paragraph, .paragraph] && tv.document.markdown == "1. one\n2. two\n3. three", "Return on the empty item ends the list: \(tv.document.blocks.map(\.kind.rawValue))")
        }

        do {  // a restyle while the caret sits on an empty numbered item must not start a new list
            let (_, tv) = fresh(RichDocument(blocks: [RichBlock(.numbered, "one"), RichBlock(.numbered, "two")]))
            tv.setSelectedRange(NSRange(location: 7, length: 0)); tv.insertNewline(nil)
            tv.restyleQuietly()   // what happens after Undo or Redo
            tv.insertText("three", replacementRange: tv.selectedRange()); spin(0.05)
            let lists = (0..<3).map { i -> NSTextList? in (tv.textStorage!.attribute(.paragraphStyle, at: tv.document.range(ofBlock: i).location, effectiveRange: nil) as? NSParagraphStyle)?.textLists.last }
            check(tv.document.blocks.prefix(3).map(\.text) == ["one", "two", "three"] && lists[0] != nil && lists[0] === lists[1] && lists[1] === lists[2], "typing into an empty item after a restyle joins the same list")
        }
        do {  // text from other apps
            let page = NSMutableAttributedString(string: "plain ", attributes: [.backgroundColor: NSColor.white, .font: NSFont(name: "Helvetica", size: 12)!])
            page.append(NSAttributedString(string: "grey", attributes: [.backgroundColor: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1)]))
            page.append(NSAttributedString(string: " dark", attributes: [.backgroundColor: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1)]))
            page.append(NSAttributedString(string: " marked", attributes: [.backgroundColor: NSColor(srgbRed: 1, green: 0.98, blue: 0, alpha: 1)]))
            page.append(NSAttributedString(string: " link", attributes: [.link: URL(string: "https://example.com")!, .underlineStyle: NSUnderlineStyle.single.rawValue]))
            page.append(NSAttributedString(string: " under", attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]))
            let runs = RichTextStyler.foreignDocument(page).blocks[0].runs
            check(runs == [RichRun("plain grey dark"), RichRun(" marked", .highlight), RichRun(" link", link: "https://example.com"), RichRun(" under", .underline)], "pasted page backgrounds are not highlighting, a real colour is; a link's own underline is dropped: \(runs.map { "\($0.text)/\($0.marks.rawValue)" })")
            if let html = NSAttributedString(html: Data("<ul><li>Web one</li><li>Web <b>two</b></li></ul>".utf8), documentAttributes: nil) {
                let blocks = RichTextStyler.foreignDocument(html).blocks.filter { !$0.text.isEmpty }
                check(blocks == [RichBlock(.bullet, "Web one"), RichBlock(.bullet, [RichRun("Web "), RichRun("two", .bold)])], "a list whose markers are written into the text loses them: \(blocks.map { "\($0.kind.rawValue):\($0.text.debugDescription)" })")
            }
            let own = RichTextStyler.attributedString(for: RichDocument(blocks: [RichBlock(.paragraph, [RichRun("lit", .highlight)])]))
            check(RichTextStyler.document(from: own).blocks[0].runs == [RichRun("lit", .highlight)] && RichTextStyler.foreignDocument(own).blocks[0].runs == [RichRun("lit", .highlight)], "Dayfold's own highlight is still read, both ways")
        }

        // ================= read-only (a Markdown note being looked at)
        do {
            let doc = RichDocument(blocks: [RichBlock(.paragraph, "Hello world"), RichBlock(.todo, "tick me"), RichBlock(.paragraph, "end")])
            let (window, tv) = fresh(doc)
            var todoPoint = NSPoint.zero
            let tlm = tv.textLayoutManager!, tcs = tv.textContentStorage!
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
                if tcs.offset(from: tcs.documentRange.location, to: fragment.rangeInElement.location) == doc.range(ofBlock: 1).location, let line = fragment.textLineFragments.first {
                    let frame = fragment.layoutFragmentFrame
                    todoPoint = NSPoint(x: tv.textContainerOrigin.x + frame.minX + 14, y: tv.textContainerOrigin.y + frame.minY + line.typographicBounds.midY)
                }
                return true
            }
            // invalidate layout the way a formatting command does, then hit-test without laying out the whole document
            tv.setSelectedRange(NSRange(location: 0, length: 5)); tv.toggle(.bold); tv.toggle(.bold)
            check(tv.checkBlockIndex(at: todoPoint) == 1, "marker hit test right after a restyle, laying out only what is visible")
            tv.isEditable = false
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: tv.convert(todoPoint, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            tv.toggle(.bold); tv.setKind(.bullet); tv.toggleCheck(at: 1); tv.toggleCheckAtCaret(); tv.insert([RichBlock(.paragraph, "x")])
            tv.insertText("typed", replacementRange: tv.selectedRange())
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11)!
            check(!tv.performKeyEquivalent(with: key), "read-only: ⌘B is not taken")
            check(tv.document == doc, "read-only: no command, key or typing changes the document")
            check(tv.isSelectable, "read-only text can still be selected and copied")
            tv.isEditable = true
            tv.mouseDown(with: event)
            check(tv.document.blocks[1].kind == .done, "editable again: mouseDown on the marker ticks")
            let menuEvent = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 100, y: 300), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let titles = tv.menu(for: menuEvent)?.items.map(\.title) ?? []
            check(!titles.isEmpty && !titles.contains("Layout Orientation") && titles.contains("Paste"), "context menu has no Layout Orientation: \(titles.filter { !$0.isEmpty })")
            check(tv.allowedWritingToolsResultOptions == [.plainText], "Writing Tools limited to plain text")
        }

        // ================= hit test in a long note that is scrolled: only the visible part is laid out
        do {
            var blocks: [RichBlock] = []
            for i in 0..<3000 { blocks.append(RichBlock(i % 3 == 0 ? .todo : .paragraph, "Line \(i) with some words in it to make it long enough to wrap around at least once in this narrow view")) }
            let (_, tv) = fresh(RichDocument(blocks: blocks)); spin(0.3)
            tv.scroll(NSPoint(x: 0, y: 20_000)); spin(0.3)
            let visible = tv.visibleRect
            var hits = 0, agree = 0
            let cold = ms { _ = tv.checkBlockIndex(at: NSPoint(x: 34, y: visible.midY)) }
            let document = tv.document
            var y = visible.minY + 2
            while y < visible.maxY - 2 {
                if let index = tv.checkBlockIndex(at: NSPoint(x: 34, y: y)) {
                    hits += 1
                    let character = tv.characterIndexForInsertion(at: NSPoint(x: 200, y: y))
                    if document.blockIndex(at: character) == index { agree += 1 }
                }
                y += 3
            }
            check(hits > 5 && agree == hits, "scrolled long note: \(hits) gutter points hit a checklist item and all agree with where AppKit puts the caret on that line (first call \(String(format: "%.1f", cold)) ms)")
            tv.setSelectedRange(NSRange(location: 100, length: 4)); tv.toggle(.bold)
            let afterRestyle = ms { _ = tv.checkBlockIndex(at: NSPoint(x: 34, y: tv.visibleRect.midY)) }
            check(afterRestyle < 100, "click right after a restyle of a 3,000-paragraph note costs \(String(format: "%.1f", afterRestyle)) ms (was about 160 ms laying out everything)")
        }

        // ================= link policy
        do {
            let coordinator = RichTextEditor(document: .constant(RichDocument()), controller: RichEditorController()).makeCoordinator()
            let (_, tv) = fresh(RichDocument())
            func swallowed(_ link: Any) -> Bool { coordinator.textView(tv, clickedOnLink: link, at: 0) }
            check(!swallowed(URL(string: "https://example.com")!) && !swallowed("http://example.com") && !swallowed(URL(string: "mailto:a@example.com")!), "web and mail links are left for the text view to open")
            check(swallowed(URL(string: "file:///etc/passwd")!) && swallowed("javascript:alert(1)") && swallowed(URL(string: "x-apple.systempreferences:com.apple.preference")!) && swallowed("not a url") && swallowed(42), "anything else is swallowed")
        }

        // ================= NoteBodyEditor: looking never converts; conversion is explicit; outside changes show up
        do {
            let markdown = "# Kitchen\n\nBudget is **£2,400**.\n\n* nested parent\n  * child\n\n- [ ] Get quotes"
            let model = NoteModel(Note(title: "K", body: markdown), .rich)
            let controller = RichEditorController()
            let host = NSHostingView(rootView: BodyHarness(model: model, controller: controller))
            host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded(); spin(0.5)
            guard let tv = find(RichTextView.self, in: host) else { check(false, "RichTextView is in the hosting view"); return }
            check(tv.string.hasPrefix("Kitchen\nBudget is £2,400.") && !tv.isEditable && tv.isSelectable, "a Markdown note in the rich view: shown formatted, not editable")
            check(!controller.canInsert, "controller.canInsert is false while the view is read-only")
            window.makeFirstResponder(tv)
            tv.insertText("typed", replacementRange: NSRange(location: 0, length: 0)); tv.toggleCheck(at: 4); controller.toggle(.bold); controller.insert([RichBlock(.paragraph, "x")]); spin(0.2)
            check(model.draft.body == markdown && model.draft.rich == nil, "typing, ticking and commands there change nothing: the note is byte for byte the same")
            // something else appends to the draft (a transcript): the read-only view follows, the note stays Markdown
            model.draft.append(plainText: "Buy oat milk."); spin(0.3)
            check(tv.string.hasSuffix("Get quotes\nBuy oat milk.") && model.draft.rich == nil && model.draft.body == markdown + "\n\nBuy oat milk.", "an outside change to a Markdown note shows in the rich view; still Markdown")
            // explicit conversion (what the Convert button does)
            model.draft.convert(to: .rich); spin(0.3)
            check(model.draft.format == .rich && tv.isEditable && controller.canInsert, "after conversion the same view is editable")
            let converted = model.draft.rich
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            tv.insertText("!", replacementRange: tv.selectedRange()); spin(0.2)
            check(model.draft.rich != converted && model.draft.rich?.blocks.last?.text == "Buy oat milk.!" && model.draft.body.hasSuffix("Buy oat milk.!") && model.draft.rich?.markdown == model.draft.body, "typing now edits the rich note and its Markdown rendering")
            let caret = tv.selectedRange()
            check(caret.location == (tv.string as NSString).length, "typing did not reload the view (caret still at the end)")
            // a transcript arriving while the rich editor is open goes through the controller: undoable, caret kept
            controller.insert(RichDocument(plainText: "Second transcript").blocks)
            check(model.draft.rich?.blocks.last?.text == "Second transcript" && model.draft.body.hasSuffix("Second transcript"), "controller.insert adds a paragraph, and the draft has it by the time insert returns")
            spin(0.2)
            // an outside change to an open rich note (the assistant rewrites it): the view reloads
            tv.setSelectedRange(NSRange(location: 9, length: 0))
            model.draft.append(markdown: "## Added outside"); spin(0.3)
            check(tv.string.hasSuffix("Added outside") && tv.document.blocks.last?.kind == .heading2 && model.draft.rich?.blocks.last?.kind == .heading2, "an outside change to an open rich note is shown")
            check(tv.selectedRange() == NSRange(location: 9, length: 0), "and the caret stays where it was: \(tv.selectedRange())")
            // code that only knows Markdown (the voice feature appends a transcript with a plain `draft.body = …`)
            model.draft.body = model.draft.body + "\n\nRaw body write."; spin(0.3)
            check(tv.string.hasSuffix("Raw body write.") && model.draft.rich?.blocks.last?.text == "Raw body write." && model.draft.searchText.contains("Raw body write."), "a plain assignment to body on an open rich note reaches rich, search and the editor")
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            tv.insertText("?", replacementRange: tv.selectedRange()); spin(0.2)
            check(model.draft.body.hasSuffix("Raw body write.?") && model.draft.body.contains("Added outside"), "and the next key press keeps it")
            let bodyBefore = model.draft.body
            spin(0.3)
            check(model.draft.body == bodyBefore, "and showing it wrote nothing back")
            // the Markdown view of a rich note never writes either
            model.format = .markdown; spin(0.3)
            check(model.draft.body == bodyBefore && model.draft.format == .rich, "switching to the Markdown view changes nothing")
            model.format = .rich; spin(0.3)
            let tv2 = find(RichTextView.self, in: host)
            check(tv2?.isEditable == true && tv2?.string.hasSuffix("Raw body write.?") == true && model.draft.body == bodyBefore, "and back: the rich editor shows the note again, unchanged")
        }
        do {  // an empty note takes the format of the editor it is first typed in
            let model = NoteModel(Note(title: "New"), .rich)
            let controller = RichEditorController()
            let host = NSHostingView(rootView: BodyHarness(model: model, controller: controller))
            host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded(); spin(0.5)
            let tv = find(RichTextView.self, in: host)!
            check(tv.isEditable && model.draft.format == nil, "an empty note is editable in the rich view")
            window.makeFirstResponder(tv); tv.insertText("Hi", replacementRange: tv.selectedRange()); spin(0.2)
            check(model.draft.format == .rich && model.draft.body == "Hi", "typing makes it a rich note")
            tv.selectAll(nil); tv.deleteBackward(nil); spin(0.2)
            check(model.draft.format == nil && model.draft.body == "", "deleting everything leaves it without a format again")
        }
        check(fellBack == 0, "no text view dropped back to TextKit 1 during any of this")
    }
}
