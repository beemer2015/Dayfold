import XCTest
@testable import Dayfold

@MainActor
private final class FakeCapture: AudioCapturing {
    var permission: MicrophonePermission
    var grantsWhenAsked = true
    var hasInputDevice = true
    var duration: TimeInterval = 4
    var failsToStart = false
    /// Readings that come back empty although recording is under way, and whether the recorder has died.
    var emptyReadings = 0
    var hasStoppedByItself = false
    private(set) var asked = 0
    private var url: URL?

    init(permission: MicrophonePermission = .granted) { self.permission = permission }

    func requestPermission() async -> Bool {
        asked += 1
        permission = grantsWhenAsked ? .granted : .denied
        return grantsWhenAsked
    }

    func start(writingTo url: URL) throws {
        if failsToStart { throw CaptureError() }
        try Data("not real audio".utf8).write(to: url)
        self.url = url
    }

    func sample() -> (elapsed: TimeInterval, level: Double)? {
        if emptyReadings > 0 {
            emptyReadings -= 1
            return nil
        }
        return url == nil || hasStoppedByItself ? nil : (1.5, 0.4)
    }

    @discardableResult
    func stop() -> TimeInterval {
        url = nil
        return duration
    }
}

private struct FakeTranscriber: SpeechTranscribing {
    var result: Result<String, TranscriptionFailure> = .success("Buy oat milk.")
    func readiness(for locale: Locale) async -> TranscriptionReadiness { .ready }
    func transcribe(fileAt url: URL, locale: Locale) async throws -> String { try result.get() }
}

/// Stands in for "which note is selected in the window".
@MainActor
private final class Selection {
    var noteID: UUID?
}

/// Voice notes, part 2: the controller, with a pretend microphone and a pretend transcriber.
@MainActor
final class VoiceNotesTests: XCTestCase {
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

    private func makeVoice(
        _ store: PlannerStore, capture: FakeCapture? = nil, transcriber: FakeTranscriber = FakeTranscriber(), selection: Selection? = nil
    ) throws -> VoiceNotes {
        VoiceNotes(
            store: store, directory: try makeFolder(), directoryIsTemporary: true, capture: capture ?? FakeCapture(),
            transcriber: transcriber, isNoteOpen: { [selection] id in selection?.noteID == id }
        )
    }

    private func files(in folder: URL?) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []).sorted()
    }

    // MARK: Recording

    func testMicrophonePermissionStates() async throws {
        let store = makeStore()
        let capture = FakeCapture(permission: .denied)
        let voice = try makeVoice(store, capture: capture)

        await voice.startRecording(into: nil)
        XCTAssertFalse(voice.isRecording)
        XCTAssertEqual(voice.problem, .microphoneDenied)
        XCTAssertEqual(capture.asked, 0, "already denied: don't ask again")

        capture.permission = .undetermined
        capture.grantsWhenAsked = false
        await voice.startRecording(into: nil)
        XCTAssertEqual(voice.problem, .microphoneDenied)
        XCTAssertEqual(capture.asked, 1)

        capture.permission = .undetermined
        capture.grantsWhenAsked = true
        await voice.startRecording(into: nil)
        XCTAssertTrue(voice.isRecording)
        XCTAssertNil(voice.problem)

        voice.cancelRecording()
        XCTAssertFalse(voice.isRecording)
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertEqual(files(in: voice.directory), [])

        // A start that fails is explained by whether a microphone exists at all.
        capture.failsToStart = true
        capture.hasInputDevice = false
        await voice.startRecording(into: nil)
        XCTAssertEqual(voice.problem, .noMicrophone)
        XCTAssertFalse(voice.isRecording)

        capture.hasInputDevice = true
        await voice.startRecording(into: nil)
        guard case .failed = voice.problem else { return XCTFail("expected a failure message") }
        XCTAssertFalse(voice.isRecording)
        XCTAssertEqual(files(in: voice.directory), [])
    }

    func testRecordingIsOffWithoutAFolder() async {
        let voice = VoiceNotes(store: makeStore(), directory: nil, capture: FakeCapture(), transcriber: FakeTranscriber())
        await voice.startRecording(into: nil)
        XCTAssertFalse(voice.isRecording)
        XCTAssertNotNil(voice.problem)
    }

    func testRecordStopAttachTranscribe() async throws {
        let store = makeStore()
        let voice = try makeVoice(store)
        let note = store.addNote(title: "Ideas")

        await voice.startRecording(into: note.id)
        XCTAssertEqual(voice.recordingNoteID, note.id)
        voice.tick()
        XCTAssertEqual(voice.elapsed, 1.5)
        XCTAssertEqual(voice.levels, [0.4])
        await voice.startRecording(into: nil)
        XCTAssertEqual(voice.recordingNoteID, note.id, "a second start is ignored")

        XCTAssertEqual(voice.stopRecording(), note.id)
        let recording = try XCTUnwrap(store.recordings(in: note.id).first)
        XCTAssertEqual(recording.duration, 4)
        XCTAssertTrue(voice.hasAudio(recording))

        await voice.waitForTranscriptions()
        XCTAssertEqual(store.recordings(in: note.id).first?.transcript, "Buy oat milk.")
        XCTAssertEqual(store.notes.first { $0.id == note.id }?.body, "Buy oat milk.")
        XCTAssertTrue(voice.transcriptStates.isEmpty)
    }

    func testARecorderThatIsSlowToReportIsNotTakenForDead() async throws {
        let store = makeStore()
        let capture = FakeCapture()
        let voice = try makeVoice(store, capture: capture)
        let note = store.addNote(title: "Ideas")

        // A few empty readings straight after starting: still recording, no complaint.
        capture.emptyReadings = VoiceNoteLogic.missedSamplesBeforeStop - 1
        await voice.startRecording(into: note.id)
        for _ in 0..<VoiceNoteLogic.missedSamplesBeforeStop - 1 { voice.tick() }
        XCTAssertTrue(voice.isRecording)
        XCTAssertNil(voice.problem)
        voice.tick()
        XCTAssertEqual(voice.elapsed, 1.5, "readings resume")

        // A recorder that really has stopped: after enough empty readings the audio is kept and the person is told.
        capture.hasStoppedByItself = true
        for _ in 0..<VoiceNoteLogic.missedSamplesBeforeStop - 1 { voice.tick() }
        XCTAssertTrue(voice.isRecording)
        voice.tick()
        XCTAssertFalse(voice.isRecording)
        XCTAssertEqual(store.recordings(in: note.id).count, 1)
        XCTAssertEqual(voice.problem, .failed("Recording stopped unexpectedly. What was captured has been kept."))
        await voice.waitForTranscriptions()

        // One that died before anything was captured leaves nothing behind and says so.
        capture.duration = 0
        capture.hasStoppedByItself = false
        await voice.startRecording(into: note.id)
        capture.hasStoppedByItself = true
        for _ in 0..<VoiceNoteLogic.missedSamplesBeforeStop { voice.tick() }
        XCTAssertFalse(voice.isRecording)
        XCTAssertEqual(store.recordings(in: note.id).count, 1)
        XCTAssertEqual(voice.problem, .failed("Recording stopped unexpectedly, and nothing had been captured."))
    }

    func testASlipOfTheFingerIsThrownAway() async throws {
        let store = makeStore()
        let capture = FakeCapture()
        capture.duration = 0.2
        let voice = try makeVoice(store, capture: capture)
        let note = store.addNote(title: "Ideas")
        await voice.startRecording(into: note.id)
        XCTAssertNil(voice.stopRecording())
        XCTAssertTrue(store.recordings(in: note.id).isEmpty)
        XCTAssertEqual(files(in: voice.directory), [])
    }

    func testMenuBarRecordingMakesAVoiceNote() async throws {
        let store = makeStore()
        let voice = try makeVoice(store)
        await voice.startRecording(into: nil)
        let made = try XCTUnwrap(voice.stopRecording())
        await voice.waitForTranscriptions()
        let note = try XCTUnwrap(store.notes.first { $0.id == made })
        XCTAssertEqual(voice.lastSavedNoteID, made)
        XCTAssertEqual(note.body, "Buy oat milk.")
        XCTAssertEqual(note.recordings?.count, 1)
    }

    func testAudioForADeletedNoteIsKept() async throws {
        let store = makeStore()
        let voice = try makeVoice(store)
        let note = store.addNote(title: "Ideas")
        await voice.startRecording(into: note.id)
        store.deleteNote(note.id)
        let rescued = try XCTUnwrap(voice.stopRecording())
        XCTAssertNotEqual(rescued, note.id)
        XCTAssertEqual(store.recordings(in: rescued).count, 1)
        await voice.waitForTranscriptions()
    }

    // MARK: Transcripts and the note's text

    func testOpenEditorGetsTheTranscriptInsteadOfTheStore() async throws {
        let store = makeStore()
        let selection = Selection()
        let voice = try makeVoice(store, selection: selection)
        let note = store.addNote(title: "Ideas")
        selection.noteID = note.id
        await voice.startRecording(into: note.id)
        voice.stopRecording()
        await voice.waitForTranscriptions()
        let stored = try XCTUnwrap(store.notes.first { $0.id == note.id })
        XCTAssertEqual(stored.body, "", "the store's text is left for the editor to change")
        XCTAssertEqual(VoiceNoteLogic.pendingInsertions(in: stored).count, 1)

        // Another note is selected: the editor is gone, so the store finishes the job, once.
        selection.noteID = nil
        voice.filePendingTranscripts()
        voice.filePendingTranscripts()
        XCTAssertEqual(store.notes.first { $0.id == note.id }?.body, "Buy oat milk.")
    }

    /// The case the window makes possible: it is closed with a note open (the editor's draft lives on),
    /// the recording is stopped from the menu bar, and the window is opened again.
    func testADraftThatOutlivedItsWindowCannotLoseTheTranscript() async throws {
        let store = makeStore()
        let selection = Selection()
        let voice = try makeVoice(store, selection: selection)
        let note = store.addNote(title: "Ideas")
        selection.noteID = note.id
        var draft = note // the editor's copy
        draft.body = "typed"
        store.saveNote(draft) // what the editor does when its window closes

        await voice.startRecording(into: note.id)
        voice.stopRecording()
        await voice.waitForTranscriptions()
        XCTAssertEqual(store.notes[0].body, "typed", "nothing is written behind the draft's back")

        // The window comes back: the editor saves its old draft again, then the section inserts through it.
        store.saveNote(draft)
        let pending = VoiceNoteLogic.pendingInsertions(in: store.notes[0])
        XCTAssertEqual(pending.count, 1)
        for recording in pending {
            // insertText: into the draft, saved at once; only then is the recording marked.
            draft.appendTranscript(recording.transcript ?? "")
            store.saveNote(draft)
            store.updateRecording(recording.id, inNote: note.id) { $0.transcriptInserted = true }
        }
        XCTAssertEqual(store.notes[0].body, "typed\n\nBuy oat milk.")
        XCTAssertTrue(VoiceNoteLogic.pendingInsertions(in: store.notes[0]).isEmpty)
    }

    func testATranscriptLeftWaitingGoesInAtTheNextLaunch() throws {
        let store = makeStore()
        let note = store.addNote(title: "Ideas")
        store.attach(NoteRecording(fileName: "a.m4a", duration: 3, transcript: "Buy oat milk."), toNote: note.id)
        XCTAssertEqual(store.notes[0].body, "")
        _ = try makeVoice(store)
        XCTAssertEqual(store.notes[0].body, "Buy oat milk.")
        XCTAssertEqual(store.recordings(in: note.id).first?.transcriptInserted, true)
    }

    func testTranscriptionProblemsKeepTheRecording() async throws {
        let store = makeStore()
        let note = store.addNote(title: "Ideas")
        let cases: [(TranscriptionFailure.Reason, VoiceNotes.TranscriptState?)] = [
            (.needsDownload, .needsDownload), (.unsupportedLanguage, .unsupported), (.unreadableFile, nil),
        ]
        for (reason, expected) in cases {
            let voice = try makeVoice(store, transcriber: FakeTranscriber(result: .failure(.init(reason: reason))))
            await voice.startRecording(into: note.id)
            voice.stopRecording()
            await voice.waitForTranscriptions()
            let recording = try XCTUnwrap(store.recordings(in: note.id).last)
            XCTAssertNil(recording.transcript)
            if let expected {
                XCTAssertEqual(voice.transcriptStates[recording.id], expected)
            } else if case .failed = voice.transcriptStates[recording.id] {
            } else {
                XCTFail("expected a failure message")
            }
        }
        XCTAssertEqual(store.notes.first { $0.id == note.id }?.body, "")
    }

    func testNoSpeechLeavesTheTextAlone() async throws {
        let store = makeStore()
        let voice = try makeVoice(store, transcriber: FakeTranscriber(result: .success("")))
        let note = store.addNote(title: "Ideas")
        await voice.startRecording(into: note.id)
        voice.stopRecording()
        await voice.waitForTranscriptions()
        XCTAssertEqual(store.recordings(in: note.id).first?.transcript, "")
        XCTAssertEqual(store.notes.first { $0.id == note.id }?.body, "")
    }

    // MARK: Audio files

    func testQuittingRemovesOnlyAudioDeletedInThisRun() async throws {
        let folder = try makeFolder().appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = makeStore()
        let note = store.addNote(title: "Ideas")
        let kept = NoteRecording(fileName: "keep.m4a", duration: 1)
        let doomed = NoteRecording(fileName: "doomed.m4a", duration: 1)
        store.attach(kept, toNote: note.id)
        store.attach(doomed, toNote: note.id)
        // "stray.m4a" is audio no note points at when the app starts (say the planner file lost its recordings).
        for name in ["keep.m4a", "doomed.m4a", "stray.m4a", "other.txt"] { try Data().write(to: folder.appendingPathComponent(name)) }

        let voice = VoiceNotes(store: store, directory: folder, capture: FakeCapture(), transcriber: FakeTranscriber())
        XCTAssertEqual(files(in: folder), ["doomed.m4a", "keep.m4a", "other.txt", "stray.m4a"], "nothing is removed at launch")
        voice.removeDeletedAudio()
        XCTAssertEqual(files(in: folder), ["doomed.m4a", "keep.m4a", "other.txt", "stray.m4a"])

        // Deleted and brought back with Undo: the audio stays.
        store.deleteRecording(kept.id, inNote: note.id)
        store.undoLast()
        voice.removeDeletedAudio()
        XCTAssertTrue(files(in: folder).contains("keep.m4a"))

        // Deleted for good: only that file goes. The stray file was never this run's to delete.
        store.deleteRecording(doomed.id, inNote: note.id)
        voice.removeDeletedAudio()
        XCTAssertEqual(files(in: folder), ["keep.m4a", "other.txt", "stray.m4a"])

        // A recording made in this run, then its whole note deleted.
        await voice.startRecording(into: nil)
        let made = try XCTUnwrap(voice.stopRecording())
        await voice.waitForTranscriptions()
        let fresh = try XCTUnwrap(store.recordings(in: made).first?.fileName)
        XCTAssertTrue(files(in: folder).contains(fresh))
        store.deleteNote(made)
        voice.removeDeletedAudio()
        XCTAssertEqual(files(in: folder), ["keep.m4a", "other.txt", "stray.m4a"])
    }

    func testAFileNameIsNeverAPath() throws {
        let voice = try makeVoice(makeStore())
        XCTAssertNotNil(voice.url(for: NoteRecording(fileName: "a.m4a", duration: 1)))
        XCTAssertNil(voice.url(for: NoteRecording(fileName: "../planner.json", duration: 1)))
        XCTAssertNil(voice.url(for: NoteRecording(fileName: "/etc/hosts", duration: 1)))
        XCTAssertNil(voice.url(for: NoteRecording(fileName: "..", duration: 1)))
        XCTAssertFalse(voice.hasAudio(NoteRecording(fileName: "../planner.json", duration: 1)))
    }

    func testAPlannerThatLostItsRecordingsCostsNoAudio() throws {
        let folder = try makeFolder().appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["a.m4a", "b.m4a"] { try Data().write(to: folder.appendingPathComponent(name)) }
        let store = makeStore()
        store.addNote(title: "Ideas") // notes, but no recordings on them
        let voice = VoiceNotes(store: store, directory: folder, capture: FakeCapture(), transcriber: FakeTranscriber())
        voice.removeDeletedAudio()
        XCTAssertEqual(files(in: folder), ["a.m4a", "b.m4a"])
    }
}
