import SwiftUI

/// A task's notes in the inspector. They are kept as plain text with Markdown marks (`**bold**`,
/// `- [ ] item`), because that is all Apple Reminders can store; Dayfold shows them formatted.
///
/// While the notes are being typed in, a short formatting bar sits under them and the Format menu works
/// on them. Otherwise they are shown formatted, checklist items can be ticked, and a click starts typing.
struct TaskNotesEditor: View {
    @Binding var text: String

    @State private var isEditing = false
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool
    /// Who these notes are to the Format menu.
    @State private var formatOwner = UUID()
    /// Typing ends a moment after the field loses focus, so a click on the bar doesn't hide the bar.
    @State private var endEditing: Task<Void, Never>?
    #if os(macOS)
    /// The window the notes are in, for the Format menu, which only works in the window in front.
    @State private var host = WindowHolder()
    #else
    /// Where the cursor goes once the field has the focus. While iOS is still making the field, it puts
    /// the cursor after the first letter, whatever `selection` says.
    @State private var awaitedSelection: Range<Int>?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isEditing || text.isEmpty {
                TextField("Notes", text: $text, selection: $selection, prompt: Text("Notes"), axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(2...12)
                    .labelsHidden()
                    .focused($isFocused)
            } else {
                MarkdownPreview(source: text, isCompact: true) { line in
                    text = MarkdownParser.toggleCheck(in: text, line: line)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: beginEditing)
                .help("Click to edit the notes")
            }
            if isEditing {
                let state = formatState
                FormattingBar(marks: state.marks, kind: state.kind, perform: perform, isCompact: true)
                    .controlSize(.small)
            }
        }
        #if os(macOS)
        .background(WindowReader { window in
            host.window = window
            NoteFormatTarget.shared.setWindow(window, owner: formatOwner)
        })
        #endif
        .onChange(of: isFocused) { _, focused in
            endEditing?.cancel()
            if focused {
                isEditing = true
                #if os(iOS)
                if let range = awaitedSelection { select(range, in: text) }
                #endif
            } else {
                endEditing = Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    if !Task.isCancelled, !isFocused { isEditing = false }
                }
            }
        }
        .onChange(of: menuState, initial: true) { _, state in publish(state) }
        .onDisappear {
            endEditing?.cancel()
            NoteFormatTarget.shared.withdraw(owner: formatOwner)
        }
        #if DEBUG
        .onAppear {
            DebugScenes.runTaskNotesFormatting(perform: perform, select: select, text: { text }, isEditing: { isEditing })
        }
        #endif
    }

    private func beginEditing() {
        isEditing = true
        select(text.count..<text.count, in: text)
        DispatchQueue.main.async { isFocused = true }
    }

    // MARK: Formatting

    private struct MenuState: Equatable {
        var isFocused: Bool
        var marks: RichMarks
        var kind: RichBlock.Kind
    }

    private var menuState: MenuState {
        let state = formatState
        return MenuState(isFocused: isFocused, marks: state.marks, kind: state.kind)
    }

    /// The Format menu only formats these notes while they are being typed in, so ⌘B in the task's
    /// title does nothing to them; the rest of the time it is left to whatever else is open.
    private func publish(_ state: MenuState) {
        if state.isFocused {
            NoteFormatTarget.shared.publish(owner: formatOwner, canFormat: true, marks: state.marks, kind: state.kind, perform: perform)
            #if os(macOS)
            NoteFormatTarget.shared.setWindow(host.window, owner: formatOwner)
            #endif
        } else {
            NoteFormatTarget.shared.withdraw(owner: formatOwner)
        }
    }

    /// The selection in characters, if the field has one that fits the text.
    private func selectedRange(in text: String) -> Range<Int>? {
        guard let selection, case .selection(let range) = selection.indices,
              range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return nil }
        return text.distance(from: text.startIndex, to: range.lowerBound)..<text.distance(from: text.startIndex, to: range.upperBound)
    }

    private var formatState: (marks: RichMarks, kind: RichBlock.Kind) {
        guard isEditing, let range = selectedRange(in: text) else { return ([], .paragraph) }
        return MarkdownFormatting.state(of: text, selection: range)
    }

    /// Adds or takes away the Markdown marks around the selection, or at the end of the notes when
    /// nothing is selected, and keeps typing where the words went.
    private func perform(_ action: NoteFormatAction) {
        let current = text
        let end = current.count
        let result = MarkdownFormatting.apply(action, to: current, selection: (isEditing ? selectedRange(in: current) : nil) ?? end..<end)
        if result.text != current { text = result.text }
        select(result.selection, in: result.text)
        focusField()
    }

    private func select(_ range: Range<Int>) {
        select(range, in: text)
        focusField()
    }

    /// Shows the field and puts the cursor in it. The field may only just be appearing, so focus is
    /// asked for again once it is there.
    private func focusField() {
        endEditing?.cancel()
        isEditing = true
        isFocused = true
        DispatchQueue.main.async { isFocused = true }
    }

    private func select(_ range: Range<Int>, in text: String) {
        #if os(iOS)
        awaitedSelection = isFocused ? nil : range
        #endif
        let lower = text.index(text.startIndex, offsetBy: min(range.lowerBound, text.count))
        let upper = text.index(text.startIndex, offsetBy: min(range.upperBound, text.count))
        selection = TextSelection(range: lower..<upper)
    }
}

#if os(macOS)
/// Holds the notes' window without keeping it alive.
private final class WindowHolder {
    weak var window: NSWindow?
}
#endif
