import SwiftUI

/// The Notes part of Settings: which editor a new note opens in. One `Section`, to be placed in the
/// general settings form (`SettingsView`, or `GeneralSettingsPane` once Settings has tabs).
struct NotesSettingsSection: View {
    @AppStorage(NoteFormat.defaultsKey) private var notesDefaultFormat = NoteFormat.rich.rawValue

    var body: some View {
        ExplainedSection(title: "Notes", explanation: Self.explanation) {
            Picker("New notes start as", selection: $notesDefaultFormat) {
                ForEach(NoteFormat.allCases) { Text($0.label).tag($0.rawValue) }
            }
        }
    }

    #if os(macOS)
    private static let explanation = "Every note can be shown as rich text or as Markdown from its header, and converted there."
    #else
    private static let explanation = "Every note can be shown as rich text or as Markdown from its ••• menu, and converted."
    #endif
}
