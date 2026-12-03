import Foundation

/// Voice recordings on notes. Recordings are changed only through these methods, never through an
/// editor's draft (`saveNote` keeps whatever the store has).
extension PlannerStore {
    func recordings(in noteID: UUID) -> [NoteRecording] {
        notes.first { $0.id == noteID }?.recordings ?? []
    }

    /// Every audio file a note still points at.
    var recordingFileNames: Set<String> {
        Set(notes.flatMap { ($0.recordings ?? []).map(\.fileName) })
    }

    /// Adds a recording to a note. If that note is gone, or none was given, the recording gets a new
    /// note of its own, so audio is never dropped. Returns the note it ended up in.
    @discardableResult
    func attach(_ recording: NoteRecording, toNote noteID: UUID?) -> UUID {
        let target: UUID
        if let noteID, notes.contains(where: { $0.id == noteID }) {
            target = noteID
        } else {
            target = addNote(title: VoiceText.noteTitle(for: recording.createdAt)).id
            updateNote(target) { $0.icon = "🎙️" }
        }
        updateNote(target) { $0.recordings = ($0.recordings ?? []) + [recording] }
        return target
    }

    func updateRecording(_ id: UUID, inNote noteID: UUID, _ change: (inout NoteRecording) -> Void) {
        updateNote(noteID, touch: false) { note in
            guard var list = note.recordings, let index = list.firstIndex(where: { $0.id == id }) else { return }
            change(&list[index])
            note.recordings = list
        }
    }

    /// Takes a recording off its note. The audio file stays on disk until the app quits, so Undo works.
    func deleteRecording(_ id: UUID, inNote noteID: UUID) {
        guard let index = recordings(in: noteID).firstIndex(where: { $0.id == id }) else { return }
        let removed = recordings(in: noteID)[index]
        updateNote(noteID) { note in
            note.recordings?.remove(at: index)
            if note.recordings?.isEmpty == true { note.recordings = nil }
        }
        announce("Deleted recording", symbol: "trash") { [weak self] in
            self?.updateNote(noteID) { note in
                var list = note.recordings ?? []
                list.insert(removed, at: min(index, list.count))
                note.recordings = list
            }
        }
    }

    /// TRANSCRIPT HOOK, editor-closed half: puts every waiting transcript straight into the stored note text.
    /// Never call this for a note an editor may be holding a draft of: the draft would overwrite the text
    /// on its next save. `VoiceNotes.filePendingTranscripts()` is the only caller and checks that; an open
    /// editor inserts through its own `insertText` closure instead (see `NoteRecordingsSection`).
    func insertPendingTranscripts(intoNote noteID: UUID) {
        updateNote(noteID) { note in
            guard var list = note.recordings else { return }
            for index in list.indices where !(list[index].transcript ?? "").isEmpty && list[index].transcriptInserted != true {
                note.appendTranscript(list[index].transcript ?? "")
                list[index].transcriptInserted = true
            }
            note.recordings = list
        }
    }
}
