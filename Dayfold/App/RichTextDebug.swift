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
