import XCTest
@testable import Dayfold

/// Voice notes, part 1: the pure helpers, the saved data and the store. Nothing here records or transcribes.
@MainActor
final class VoiceNoteModelTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() async throws {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func makeStore() -> PlannerStore { PlannerStore(fileURL: nil, seed: SavedState(mode: .local)) }

    // MARK: Pure logic

    func testTranscriptPiecesJoinIntoTidyText() {
        XCTAssertEqual(
            VoiceText.joined(["Okay, quick notes.", " First, the intro.", " Second,  mockups. "]),
            "Okay, quick notes. First, the intro. Second, mockups."
        )
        XCTAssertEqual(VoiceText.joined([]), "")
        XCTAssertEqual(VoiceText.joined(["  "]), "")
    }

    func testTranscriptIsAppendedAsItsOwnParagraph() {
        XCTAssertEqual(VoiceText.appending("Hello there.", to: ""), "Hello there.")
        XCTAssertEqual(VoiceText.appending("  Hello.  ", to: "# Title\n\nText\n\n\n"), "# Title\n\nText\n\nHello.")
        XCTAssertEqual(VoiceText.appending("   ", to: "Body\n"), "Body\n")
    }

    func testClock() {
        XCTAssertEqual(VoiceText.clock(0), "0:00")
        XCTAssertEqual(VoiceText.clock(7.9), "0:07")
        XCTAssertEqual(VoiceText.clock(65), "1:05")
        XCTAssertEqual(VoiceText.clock(3723), "1:02:03")
        XCTAssertEqual(VoiceText.clock(-4), "0:00")
        XCTAssertEqual(VoiceText.clock(.nan), "0:00")
    }

    func testLevelMeter() {
        XCTAssertEqual(VoiceMeter.level(decibels: -160), 0)
        XCTAssertEqual(VoiceMeter.level(decibels: -50), 0)
        XCTAssertEqual(VoiceMeter.level(decibels: -25), 0.5, accuracy: 0.0001)
        XCTAssertEqual(VoiceMeter.level(decibels: 0), 1)
        XCTAssertEqual(VoiceMeter.level(decibels: 6), 1)
        XCTAssertEqual(VoiceMeter.level(decibels: -.infinity), 0)
        XCTAssertEqual(VoiceMeter.level(decibels: .nan), 0)
        XCTAssertEqual(VoiceMeter.pushing(0.5, onto: [0.1, 0.2], capacity: 2), [0.2, 0.5])
        XCTAssertEqual(VoiceMeter.pushing(3, onto: [], capacity: 4), [1])
    }

    func testOnlyAudioDeletedInThisRunIsRemoved() {
        XCTAssertEqual(
            VoiceFiles.filesToRemoveAtQuit(seenAttached: ["a.m4a", "b.m4a", "c.m4a"], referenced: ["a.m4a", "z.m4a"]),
            ["b.m4a", "c.m4a"]
        )
        XCTAssertEqual(VoiceFiles.filesToRemoveAtQuit(seenAttached: [], referenced: []), [], "a planner that failed to load costs nothing")
        XCTAssertEqual(VoiceFiles.filesToRemoveAtQuit(seenAttached: ["a.m4a"], referenced: ["a.m4a"]), [])
        XCTAssertEqual(
            VoiceFiles.filesToRemoveAtQuit(seenAttached: ["planner.json", "../planner.json", "x/y.m4a"], referenced: []), [],
            "only plain audio file names"
        )
        let id = UUID()
        XCTAssertEqual(VoiceFiles.fileName(for: id), id.uuidString + ".m4a")
    }

    func testWhichNotesTheStoreMayFile() {
        var waiting = Note(title: "Waiting")
        waiting.recordings = [NoteRecording(fileName: "a.m4a", duration: 1, transcript: "Hi")]
        var done = Note(title: "Done")
        done.recordings = [NoteRecording(fileName: "b.m4a", duration: 1, transcript: "Hi", transcriptInserted: true)]
        var silent = Note(title: "Silent")
        silent.recordings = [NoteRecording(fileName: "c.m4a", duration: 1, transcript: "")]
        let plain = Note(title: "Plain")
        let notes = [waiting, done, silent, plain]
        XCTAssertEqual(VoiceNoteLogic.notesToFile(notes, isOpen: { _ in false }), [waiting.id])
        XCTAssertEqual(VoiceNoteLogic.notesToFile(notes, isOpen: { $0 == waiting.id }), [], "an editor may hold it: hands off")

        var note = Note(title: "T", body: "One")
        note.appendTranscript(" Two. ")
        XCTAssertEqual(note.body, "One\n\nTwo.")
    }

    // MARK: Saved data

    func testNotesSavedBeforeRecordingsStillLoad() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Old","body":"x","icon":"📝","tags":[],"isFavorite":false,"createdAt":700000000,"updatedAt":700000000}"#
        let note = try JSONDecoder().decode(Note.self, from: Data(old.utf8))
        XCTAssertNil(note.recordings)
        XCTAssertEqual(note.title, "Old")

        var with = note
        with.recordings = [NoteRecording(fileName: "a.m4a", duration: 2.5, transcript: "Hi", transcriptInserted: true)]
        XCTAssertEqual(try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(with)), with)

        let minimal = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","fileName":"a.m4a","duration":3,"createdAt":700000000}"#
        let recording = try JSONDecoder().decode(NoteRecording.self, from: Data(minimal.utf8))
        XCTAssertNil(recording.transcript)
        XCTAssertNil(recording.transcriptInserted)
    }

    func testRecordingsRoundTripThroughDisk() throws {
        let url = try makeFolder().appendingPathComponent("planner.json")
        let first = PlannerStore(fileURL: url)
        first.useLocal()
        let note = first.addNote(title: "Ideas")
        first.attach(NoteRecording(fileName: "a.m4a", duration: 3, transcript: "Hi"), toNote: note.id)
        first.flush()
        let second = PlannerStore(fileURL: url)
        XCTAssertNil(second.errorMessage)
        XCTAssertEqual(second.recordings(in: note.id).map(\.fileName), ["a.m4a"])
        XCTAssertEqual(second.recordings(in: note.id).first?.transcript, "Hi")
    }

    func testQuittingStraightAfterAnEditorInsertKeepsTheText() throws {
        let url = try makeFolder().appendingPathComponent("planner.json")
        let first = PlannerStore(fileURL: url)
        first.useLocal()
        let note = first.addNote(title: "Ideas")
        let recording = NoteRecording(fileName: "a.m4a", duration: 3, transcript: "Buy oat milk.")
        first.attach(recording, toNote: note.id)

        // What the editor's insertText closure and the voice strip do, in order, in one turn of the run loop…
        var draft = note
        draft.appendTranscript("Buy oat milk.")
        first.saveNote(draft)
        first.updateRecording(recording.id, inNote: note.id) { $0.transcriptInserted = true }
        // …and the app quits before any timer fires: the store's quit handler writes what is pending.
        first.flush()

        let second = PlannerStore(fileURL: url)
        XCTAssertEqual(second.notes.first?.body, "Buy oat milk.", "marked as inserted and really in the text")
        XCTAssertEqual(second.recordings(in: note.id).first?.transcriptInserted, true)
    }

    // MARK: Store

    func testEditorDraftCannotDropARecording() {
        let store = makeStore()
        let note = store.addNote(title: "Ideas")
        let recording = NoteRecording(fileName: "a.m4a", duration: 3)
        XCTAssertEqual(store.attach(recording, toNote: note.id), note.id)

        var draft = note // taken before the recording existed
        draft.body = "typed"
        store.saveNote(draft)
        XCTAssertEqual(store.notes[0].body, "typed")
        XCTAssertEqual(store.recordings(in: note.id), [recording])

        let stamp = store.notes[0].updatedAt
        store.saveNote(draft)
        XCTAssertEqual(store.notes[0].updatedAt, stamp, "saving an unchanged draft changes nothing")
    }

    func testPendingTranscriptGoesIntoTheTextOnce() {
        let store = makeStore()
        let note = store.addNote(title: "Ideas")
        let recording = NoteRecording(fileName: "a.m4a", duration: 3)
        store.attach(recording, toNote: note.id)
        store.saveNote({ var draft = store.notes[0]; draft.body = "typed"; return draft }())

        store.updateRecording(recording.id, inNote: note.id) { $0.transcript = "Buy oat milk." }
        XCTAssertEqual(VoiceNoteLogic.pendingInsertions(in: store.notes[0]).map(\.id), [recording.id])
        store.insertPendingTranscripts(intoNote: note.id)
        store.insertPendingTranscripts(intoNote: note.id)
        XCTAssertEqual(store.notes[0].body, "typed\n\nBuy oat milk.")
        XCTAssertEqual(store.recordings(in: note.id)[0].transcriptInserted, true)

        store.updateRecording(recording.id, inNote: note.id) {
            $0.transcript = ""
            $0.transcriptInserted = nil
        }
        XCTAssertTrue(VoiceNoteLogic.pendingInsertions(in: store.notes[0]).isEmpty, "an empty transcript is never pending")
    }

    func testDeletingARecordingCanBeUndone() {
        let store = makeStore()
        let note = store.addNote(title: "Ideas")
        let recording = NoteRecording(fileName: "a.m4a", duration: 3)
        store.attach(recording, toNote: note.id)
        store.deleteRecording(recording.id, inNote: note.id)
        XCTAssertNil(store.notes[0].recordings)
        XCTAssertEqual(store.toast?.canUndo, true)
        store.undoLast()
        XCTAssertEqual(store.recordings(in: note.id).map(\.id), [recording.id])
    }

    func testRecordingForAMissingNoteGetsItsOwnNote() {
        let store = makeStore()
        let made = store.attach(NoteRecording(fileName: "b.m4a", duration: 1), toNote: UUID())
        let note = store.notes.first { $0.id == made }
        XCTAssertEqual(note?.title.hasPrefix("Voice note, "), true)
        XCTAssertEqual(note?.icon, "🎙️")
        XCTAssertEqual(store.recordingFileNames, ["b.m4a"])
    }
}
