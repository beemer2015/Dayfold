import SwiftUI

/// What the formatting bar shows and does. One per open note editor. The iPhone and iPad counterpart of
/// the Mac's class of the same name.
@MainActor
@Observable
final class RichEditorController {
    private(set) var marks: RichMarks = []
    private(set) var kind: RichBlock.Kind = .paragraph
    /// True while the note is being typed in, which is when a phone shows the formatting bar.
    fileprivate(set) var isEditing = false
    @ObservationIgnored fileprivate(set) weak var textView: RichTextView?

    func toggle(_ mark: RichMarks) { textView?.toggle(mark) }
    /// Does what the formatting bar or a Format menu asked for.
    func perform(_ action: NoteFormatAction) { textView?.perform(action) }
    func setKind(_ kind: RichBlock.Kind) { textView?.setKind(kind) }
    func toggleCheck() { textView?.toggleCheckAtCaret() }
    /// Adds whole blocks after the caret's paragraph. Voice-note transcripts and assistant output come in here.
    func insert(_ blocks: [RichBlock]) { textView?.insert(blocks) }
    func focus() { textView?.becomeFirstResponder() }
    func endEditing() { textView?.resignFirstResponder() }
    /// True while the rich editor is on screen and can be typed in. When it is not, change the note
    /// itself (`Note.append(plainText:)`, `Note.append(markdown:)`).
    var canInsert: Bool { textView?.window != nil && textView?.isEditable == true }

    fileprivate func refresh() {
        guard let textView else { return }
        let state = textView.selectionState
        if marks != state.marks { marks = state.marks }
        if kind != state.kind { kind = state.kind }
        if isEditing != textView.isFirstResponder { isEditing = textView.isFirstResponder }
    }
}

/// The rich note editor on an iPhone and iPad.
struct RichTextEditor: UIViewRepresentable {
    @Binding var document: RichDocument
    var controller: RichEditorController
    /// False while the note is written in Markdown and is only being looked at here.
    var isEditable = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> RichTextView {
        let textView = RichTextView.make()
        let coordinator = context.coordinator
        textView.delegate = coordinator
        textView.isEditable = isEditable
        textView.setSideMargin(context.environment.isPhoneLayout ? 20 : 24)
        textView.tintColor = UIColor(Color.appAccent)
        textView.onChange = { [weak coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.changed(textView)
        }
        textView.onStateChange = { [weak coordinator] in coordinator?.parent.controller.refresh() }
        coordinator.show(document, in: textView)
        controller.textView = textView
        return textView
    }

    func updateUIView(_ textView: RichTextView, context: Context) {
        context.coordinator.parent = self
        if controller.textView !== textView { controller.textView = textView }
        if textView.isEditable != isEditable { textView.isEditable = isEditable }
        textView.setSideMargin(context.environment.isPhoneLayout ? 20 : 24)
        context.coordinator.take(document, in: textView)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextEditor
        /// What the text view shows.
        private var shown: RichDocument?
        /// What SwiftUI handed over last.
        private var given: RichDocument?
        /// Edits made in the text view that SwiftUI hasn't handed back yet, oldest first.
        private var sent: [RichDocument] = []

        init(_ parent: RichTextEditor) { self.parent = parent }

        func show(_ document: RichDocument, in textView: RichTextView) {
            // A reload of the note already on show (something outside the editor changed it) keeps the caret.
            textView.load(document, caret: shown == nil ? 0 : textView.selectedRange.location)
            shown = document
            given = document
            sent = []
            refreshSoon()
        }

        /// SwiftUI can be a step behind: when an edit changes the bar as well as the text, it first comes by
        /// with the text from before the edit. Only what is neither that nor an edit of this view's own is a
        /// change from outside, which reloads the note.
        func take(_ document: RichDocument, in textView: RichTextView) {
            guard document != given else { return }
            given = document
            if let index = sent.firstIndex(of: document) {
                sent.removeSubrange(...index)
            } else if document != shown {
                show(document, in: textView)
            }
        }

        func changed(_ textView: RichTextView) {
            let document = textView.document
            guard document != shown else { return }
            shown = document
            sent.append(document)
            parent.document = document
        }

        /// Not during a SwiftUI update: the bar reads this state.
        private func refreshSoon() {
            DispatchQueue.main.async { [weak self] in self?.parent.controller.refresh() }
        }

        private func rich(_ textView: UITextView) -> RichTextView { textView as! RichTextView }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            rich(textView).willChange(range, to: text)
            return true
        }

        func textViewDidChange(_ textView: UITextView) { rich(textView).textChanged() }
        func textViewDidChangeSelection(_ textView: UITextView) { rich(textView).selectionChanged() }
        func textViewDidBeginEditing(_ textView: UITextView) { refreshSoon() }
        func textViewDidEndEditing(_ textView: UITextView) { refreshSoon() }
        func textViewWritingToolsDidEnd(_ textView: UITextView) { rich(textView).writingToolsEnded() }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            rich(textView).editMenu(for: range, suggested: suggestedActions)
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            rich(textView).primaryAction(for: textItem, default: defaultAction)
        }
    }
}
