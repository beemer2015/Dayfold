#if DEBUG
import AppKit

/// Rich-text scenes for `--scene notes-…` (see DebugSnapshots.swift). The ones that change notes only
/// run with `--demo`, so they can never touch the person's own notes.
@MainActor
enum RichTextDebug {
    static func apply(scene: String, store: PlannerStore, app: AppState) async {
        let isDemo = CommandLine.arguments.contains("--demo")
        app.selection = .notes
        switch scene {
        case "notes-rich", "notes-rich-selection":
            // The rich editor with every kind of formatting; "-selection" also selects bold text so the bar lights up.
            app.selectedNoteID = store.notes.first { $0.format == .rich }?.id
            guard scene == "notes-rich-selection" else { return }
            try? await Task.sleep(for: .milliseconds(500))
            for window in NSApp.windows {
                guard let textView = window.contentView.flatMap(firstRichTextView) else { continue }
                window.makeFirstResponder(textView)
                textView.setSelectedRange((textView.string as NSString).range(of: "£2,400"))
            }
        case "notes-rich-format":
            // The Format menu and the right-click Format submenu on a rich note (demo only: it edits the note).
            guard isDemo else { return print("RICHTEXT scene needs --demo") }
            app.selectedNoteID = store.notes.first { $0.format == .rich }?.id
            try? await Task.sleep(for: .milliseconds(800))
            guard let window = NSApp.keyWindow, let textView = window.contentView.flatMap(firstRichTextView),
                  let format = NSApp.mainMenu?.item(withTitle: "Format")?.submenu else { return NSLog("RICHFORMAT no editor or menu") }
            window.makeFirstResponder(textView)
            func select(_ text: String) -> NSRange {
                let range = (textView.string as NSString).range(of: text)
                textView.setSelectedRange(range)
                return range
            }
            func choose(_ title: String, in menu: NSMenu) {
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                if let index = menu.items.firstIndex(where: { $0.title == title }) { menu.performActionForItem(at: index) }
            }
            var range = select("Open shelving")
            try? await Task.sleep(for: .milliseconds(300))
            choose("Underline", in: format)
            try? await Task.sleep(for: .milliseconds(300))
            NSLog("RICHFORMAT menu Underline -> marks %d (underline is %d)", textView.document.marks(in: range).rawValue, RichMarks.underline.rawValue)
            range = select("Warm white")
            let click = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            if let click, let menu = textView.menu(for: click), let submenu = menu.item(withTitle: "Format")?.submenu {
                NSLog("RICHFORMAT right-click first item: %@; submenu: %@", menu.items.first?.title ?? "none", submenu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: ", "))
                NSLog("RICHFORMAT selection after menu built: %@ (wanted %@)", NSStringFromRange(textView.selectedRange()), NSStringFromRange(range))
                submenu.update()
                if let quote = submenu.items.first(where: { $0.title == "Quote" }) {
                    NSLog("RICHFORMAT Quote enabled %@, target %@", "\(quote.isEnabled)", "\(quote.target.map { String(describing: type(of: $0)) } ?? "none")")
                }
                range = select("Warm white")
                choose("Quote", in: submenu)
                try? await Task.sleep(for: .milliseconds(300))
                NSLog("RICHFORMAT blocks: %@", textView.document.blocks.map { "\($0.kind.rawValue):\($0.text.prefix(12))" }.joined(separator: " | "))
                let document = textView.document
                let kind = document.blockIndex(at: range.location).map { document.blocks[$0].kind.rawValue } ?? "none"
                NSLog("RICHFORMAT right-click Quote -> %@", kind)
            } else {
                NSLog("RICHFORMAT no Format submenu on right-click")
            }
            range = select("Ideas")
            try? await Task.sleep(for: .milliseconds(300))
            choose("Title", in: format)
            try? await Task.sleep(for: .milliseconds(300))
            let document = textView.document
            NSLog("RICHFORMAT menu Title -> %@", document.blockIndex(at: range.location).map { document.blocks[$0].kind.rawValue } ?? "none")
        case "notes-markdown":
            app.selectedNoteID = store.notes.first { $0.format == .markdown }?.id
        case "notes-converted":
            // A Markdown note after conversion, to compare with "notes-markdown".
            guard isDemo, var note = store.notes.first(where: { $0.format == .markdown }) else { return print("RICHTEXT scene needs --demo") }
            note.convert(to: .rich)
            store.saveNote(note)
            app.selectedNoteID = note.id
        case "notes-empty":
            guard isDemo else { return print("RICHTEXT scene needs --demo") }
            app.selectedNoteID = store.addNote().id
        default:
            app.selectedNoteID = store.notes.first?.id
        }
    }

    private static func firstRichTextView(in view: NSView) -> RichTextView? {
        if let textView = view as? RichTextView { return textView }
        for subview in view.subviews {
            if let found = firstRichTextView(in: subview) { return found }
        }
        return nil
    }
}
#endif
