import SwiftUI

/// The notes list, with a note one step behind it.
struct PhoneNotes: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var search = ""

    /// The open note. `AppState` holds it, because voice notes need to know which one an editor has.
    private var path: Binding<[UUID]> {
        Binding(
            get: { app.selectedNoteID.flatMap { id in store.notes.contains { $0.id == id } ? [id] : nil } ?? [] },
            set: { app.selectedNoteID = $0.last }
        )
    }

    var body: some View {
        let notes = NotesView.matching(search, in: store.notes)
        NavigationStack(path: path) {
            List {
                ForEach(notes) { note in
                    NavigationLink(value: note.id) { NoteListRow(note: note) }
                        .noteSwipes(note, in: store) { store.deleteNote(note.id) }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if notes.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("No Notes", systemImage: "note.text", description: Text("Write one with the button at the top."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .searchable(text: $search, prompt: "Search notes")
            .navigationTitle("Notes")
            .navigationSubtitle(store.notes.count == 1 ? "1 note" : "\(store.notes.count) notes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Note", systemImage: "square.and.pencil") { app.addNote(in: store) }
                }
            }
            .navigationDestination(for: UUID.self) { id in PhoneNote(id: id) }
        }
    }
}

/// One note, filling the screen.
private struct PhoneNote: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let id: UUID

    var body: some View {
        Group {
            if let note = store.notes.first(where: { $0.id == id }) {
                NoteEditor(note: note) {
                    app.selectedNoteID = nil
                    store.deleteNote(id)
                }
                .id(id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .navigationBarTitleDisplayMode(.inline)
        // A page to write on: the tabs come back with the list.
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}
