import SwiftUI

/// What the formatting bar shows and does. One per open note editor.
@MainActor
@Observable
final class RichEditorController {
    private(set) var marks: RichMarks = []
    private(set) var kind: RichBlock.Kind = .paragraph
    @ObservationIgnored fileprivate(set) weak var textView: RichTextView?

    func toggle(_ mark: RichMarks) { textView?.toggle(mark) }
    /// Does what the formatting bar or the Format menu asked for.
    func perform(_ action: NoteFormatAction) { textView?.perform(action) }
    func setKind(_ kind: RichBlock.Kind) { textView?.setKind(kind) }
    func toggleCheck() { textView?.toggleCheckAtCaret() }
    /// Adds whole blocks after the caret's paragraph. Voice-note transcripts and assistant output come in here.
    func insert(_ blocks: [RichBlock]) { textView?.insert(blocks) }
    func focus() { textView?.window?.makeFirstResponder(textView) }
    /// True while the rich editor is on screen and can be typed in. When it is not, change the note
    /// itself (`Note.append(plainText:)`, `Note.append(markdown:)`).
    var canInsert: Bool { textView?.window != nil && textView?.isEditable == true }

    fileprivate func refresh() {
        guard let textView else { return }
        let state = textView.selectionState
        if marks != state.marks { marks = state.marks }
        if kind != state.kind { kind = state.kind }
    }
}

/// The rich note editor: an AppKit text view, because SwiftUI's TextEditor cannot lay out lists or be ticked.
struct RichTextEditor: NSViewRepresentable {
    @Binding var document: RichDocument
    var controller: RichEditorController
    /// False while the note is written in Markdown and is only being looked at here.
    var isEditable = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let (scrollView, textView) = RichTextView.makeScrollable()
        let coordinator = context.coordinator
        textView.delegate = coordinator
        textView.isEditable = isEditable
        textView.onStateChange = { [weak coordinator] in coordinator?.parent.controller.refresh() }
        coordinator.show(document, in: textView)
        controller.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? RichTextView else { return }
        if controller.textView !== textView { controller.textView = textView }
        if textView.isEditable != isEditable { textView.isEditable = isEditable }
        // Only reload for a change that did not come from typing in this view.
        if document != context.coordinator.shown { context.coordinator.show(document, in: textView) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var shown: RichDocument?
        private var isLoading = false
        /// The editor's own undo stack, so loading another note can clear it without touching the window's.
        private let undo = UndoManager()

        private weak var textView: RichTextView?
        private var undoObservers: [NSObjectProtocol] = []

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        init(_ parent: RichTextEditor) {
            self.parent = parent
            super.init()
            // A TextKit 2 text view does not send textDidChange for Undo and Redo, so listen for them here.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                undoObservers.append(NotificationCenter.default.addObserver(forName: name, object: undo, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated {
                        // Undo puts characters back but not always their paragraph's style; show what will be saved.
                        self?.textView?.restyleQuietly()
                        self?.textChanged()
                    }
                })
            }
        }

        deinit { undoObservers.forEach(NotificationCenter.default.removeObserver) }

        func show(_ document: RichDocument, in textView: RichTextView) {
            self.textView = textView
            isLoading = true
            // A reload of the note already on show (something outside the editor changed it) keeps the caret.
            textView.load(document, caret: shown == nil ? 0 : textView.selectedRange().location)
            shown = document
            isLoading = false
            // Not during a SwiftUI update: the bar reads this state.
            DispatchQueue.main.async { [weak self] in self?.parent.controller.refresh() }
        }

        func textDidChange(_ notification: Notification) { textChanged() }

        private func textChanged() {
            guard !isLoading, let textView else { return }
            let document = textView.document
            guard document != shown else { return }
            shown = document
            parent.document = document
            parent.controller.refresh()
        }

        /// Only web and mail links open; a note's text can come from anywhere (a paste, a transcript, the assistant).
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url = link as? URL ?? (link as? String).flatMap { URL(string: $0) }
            let allowed = ["http", "https", "mailto"].contains(url?.scheme?.lowercased() ?? "")
            return !allowed  // true means "handled": nothing happens
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isLoading else { return }
            parent.controller.refresh()
        }
    }
}
