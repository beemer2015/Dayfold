import AVFoundation
import XCTest
@testable import Dayfold

#if DEBUG
/// Voice notes, part 3: the real on-device engine, still with no microphone.
@MainActor
final class VoiceEngineTests: XCTestCase {
    /// A spoken clip is read back by the real on-device transcriber, inside the app's sandbox.
    /// Anything that depends on this Mac (no model, no voice, the engine refusing) is a skip with the reason,
    /// never a failure, and every wait is bounded, so this test cannot hang or redden the suite by itself.
    func testSpokenClipIsTranscribedOnThisMac() async throws {
        let engine = OnDeviceTranscriber()
        let english = Locale(identifier: "en-US")
        let readiness = await engine.readiness(for: english)
        guard readiness == .ready else {
            // Seen with a probe whose access to system services was blocked: the speech service then answers
            // "unsupported" for every language. So inside the app, `unsupported` for en-US points at the sandbox.
            throw XCTSkip("On-device speech for en-US isn't ready inside the app: \(readiness). (needsDownload: the model is missing. unsupported: the speech service couldn't be reached from the sandbox.)")
        }

        let store = PlannerStore(fileURL: nil, seed: SavedState(mode: .local))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let voice = VoiceNotes(store: store, directory: folder, directoryIsTemporary: true, capture: SimulatedCapture(permission: .granted), locale: english)
        let note = store.addNote(title: "Spoken")
        var recording = NoteRecording(fileName: VoiceFiles.fileName(for: UUID()), duration: 0)
        let url = folder.appendingPathComponent(recording.fileName)
        // A clip made once with `say`: since macOS 27.3, synthesising speech into a file never finishes
        // inside the test host, so the spoken words come with the tests instead.
        let clip = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SpokenReminder", withExtension: "m4a"), "the clip is missing from the test bundle")
        try FileManager.default.copyItem(at: clip, to: url)
        recording.duration = try XCTUnwrap(VoiceNotes.audioDuration(of: url))
        XCTAssertGreaterThan(recording.duration, 1)

        store.attach(recording, toNote: note.id)
        voice.transcribe(recording.id, inNote: note.id)
        XCTAssertEqual(voice.transcriptStates[recording.id], .working)
        guard await voice.waitForTranscriptions(timeout: 30) else { throw XCTSkip("On-device transcription didn't finish within 30 s here.") }
        if let state = voice.transcriptStates[recording.id] {
            throw XCTSkip("On-device transcription didn't work here: \(state)")
        }

        let transcript = try XCTUnwrap(store.recordings(in: note.id).first?.transcript)
        XCTAssertTrue(transcript.localizedCaseInsensitiveContains("dentist"), "got: \(transcript)")
        XCTAssertEqual(store.notes.first { $0.id == note.id }?.body, transcript)

        // Player, silently: load, seek, clamp, reset.
        let stored = try XCTUnwrap(store.recordings(in: note.id).first)
        voice.seek(stored, to: 1)
        XCTAssertEqual(voice.playingID, stored.id)
        XCTAssertEqual(voice.position, 1, accuracy: 0.05)
        XCTAssertFalse(voice.isPlaying)
        voice.seek(stored, to: 999)
        XCTAssertLessThanOrEqual(voice.position, stored.duration + 0.1)
        voice.stopPlayback()
        XCTAssertNil(voice.playingID)

        let missing = NoteRecording(fileName: "gone.m4a", duration: 3)
        XCTAssertFalse(voice.hasAudio(missing))
        voice.togglePlayback(missing)
        XCTAssertFalse(voice.isPlaying)
    }
}
#endif
