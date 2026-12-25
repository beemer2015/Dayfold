import AVFoundation
import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

/// Records voice notes, keeps their audio files, has them transcribed and plays them back.
/// One of these exists for the whole app, so a recording carries on when you leave the note or close the panel.
@MainActor
@Observable
final class VoiceNotes {
    enum Problem: Equatable {
        case microphoneDenied, noMicrophone
        case failed(String)
    }

    enum TranscriptState: Equatable {
        case working, needsDownload, unsupported
        case failed(String)
    }

    // Recording
    private(set) var isRecording = false
    private(set) var isStarting = false
    /// The note being recorded into. nil while recording from the menu bar, which makes a note of its own.
    private(set) var recordingNoteID: UUID?
    private(set) var elapsed: TimeInterval = 0
    /// Recent input levels (0…1), oldest first, for the live bars.
    private(set) var levels: [Double] = []
    var problem: Problem?
    /// The note the last menu bar recording was saved to.
    private(set) var lastSavedNoteID: UUID?

    // Transcription
    private(set) var transcriptStates: [UUID: TranscriptState] = [:]

    // Playback
    private(set) var playingID: UUID?
    private(set) var isPlaying = false
    private(set) var position: TimeInterval = 0

    @ObservationIgnored var capture: AudioCapturing
    @ObservationIgnored let transcriber: SpeechTranscribing
    @ObservationIgnored let locale: Locale
    /// Where audio files are kept. nil turns recording off (unit tests of the app itself, and `--demo` in Release).
    @ObservationIgnored let directory: URL?
    /// Whether an editor may be holding a draft of this note. The app answers "is it the selected note?",
    /// which is true for every note an editor can exist for, whether or not its window is showing.
    @ObservationIgnored var isNoteOpen: (UUID) -> Bool
    @ObservationIgnored private let store: PlannerStore
    @ObservationIgnored private let directoryIsTemporary: Bool
    /// Audio files this run has itself seen attached to a note; the only files it will ever delete.
    @ObservationIgnored private var seenAttached: Set<String> = []
    @ObservationIgnored private var current: (id: UUID, startedAt: Date)?
    @ObservationIgnored private var missedSamples = 0
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var transcriptions: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The real recordings folder, beside planner.json.
    static var defaultDirectory: URL {
        PlannerStore.defaultFileURL.deletingLastPathComponent().appendingPathComponent(VoiceFiles.folderName, isDirectory: true)
    }

    /// A throwaway folder for `--demo`: nothing goes near Application Support, and it is removed on quit.
    static var demoDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DayfoldDemoRecordings-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }

    init(
        store: PlannerStore, directory: URL?, directoryIsTemporary: Bool = false,
        capture: AudioCapturing? = nil, transcriber: SpeechTranscribing = OnDeviceTranscriber(), locale: Locale = .current,
        isNoteOpen: @escaping (UUID) -> Bool = { _ in false }
    ) {
        self.store = store
        self.directory = directory
        self.directoryIsTemporary = directoryIsTemporary
        self.capture = capture ?? MicrophoneCapture()
        self.transcriber = transcriber
        self.locale = locale
        self.isNoteOpen = isNoteOpen
        guard directory != nil else { return }
        seenAttached = store.recordingFileNames
        observers.append(NotificationCenter.default.addObserver(forName: AppLifecycle.willTerminate, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appWillTerminate() }
        })
        #if os(iOS)
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didLeaveScreen() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.wasInterrupted() }
        })
        #endif
        // A transcript that was still waiting when the app last quit goes in now; no editor exists yet.
        filePendingTranscripts()
    }

    /// False when there is nowhere to keep audio, so the record buttons are not shown.
    var canRecord: Bool { directory != nil }

    func url(for recording: NoteRecording) -> URL? {
        // A file name, never a path: nothing read from planner.json may point outside the recordings folder.
        guard !recording.fileName.contains("/"), !recording.fileName.hasPrefix(".") else { return nil }
        return directory?.appendingPathComponent(recording.fileName)
    }

    func hasAudio(_ recording: NoteRecording) -> Bool {
        url(for: recording).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    // MARK: Recording

    func toggleRecording(into noteID: UUID?) async {
        if isRecording { stopRecording() } else { await startRecording(into: noteID) }
    }

    func startRecording(into noteID: UUID?) async {
        guard !isRecording, !isStarting else { return }
        guard let directory else {
            problem = .failed("Recording is switched off here.")
            return
        }
        problem = nil
        isStarting = true
        defer { isStarting = false }

        switch capture.permission {
        case .granted: break
        case .denied:
            problem = .microphoneDenied
            return
        case .undetermined:
            guard await capture.requestPermission() else {
                problem = .microphoneDenied
                return
            }
        }
        stopPlayback()
        let id = UUID()
        let url = directory.appendingPathComponent(VoiceFiles.fileName(for: id))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try capture.start(writingTo: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            // Device discovery is only used to explain a failure, never to refuse a start.
            problem = capture.hasInputDevice ? .failed(error.localizedDescription) : .noMicrophone
            return
        }
        current = (id, Date())
        recordingNoteID = noteID
        lastSavedNoteID = nil
        elapsed = 0
        levels = []
        missedSamples = 0
        isRecording = true
        startTicker()
    }

    /// Stops, attaches the recording to its note and starts transcribing. Returns the note it went to,
    /// or nil when the recording was too short to keep.
    @discardableResult
    func stopRecording() -> UUID? {
        guard isRecording, let current, let directory else { return nil }
        let reported = capture.stop()
        let target = recordingNoteID
        self.current = nil
        isRecording = false
        recordingNoteID = nil
        stopTickerIfIdle()

        let fileName = VoiceFiles.fileName(for: current.id)
        // The file is the truth: the recorder reports 0 if it stopped by itself.
        let duration = Self.audioDuration(of: directory.appendingPathComponent(fileName)) ?? reported
        guard duration >= VoiceNoteLogic.minimumDuration else {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
            return nil
        }
        let recording = NoteRecording(id: current.id, fileName: fileName, duration: duration, createdAt: current.startedAt)
        seenAttached.insert(fileName)
        let noteID = store.attach(recording, toNote: target)
        if target == nil { lastSavedNoteID = noteID }
        transcribe(recording.id, inNote: noteID)
        return noteID
    }

    /// Stops and throws the audio away.
    func cancelRecording() {
        guard isRecording, let current, let directory else { return }
        capture.stop()
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(VoiceFiles.fileName(for: current.id)))
        self.current = nil
        isRecording = false
        recordingNoteID = nil
        stopTickerIfIdle()
    }

    /// Length of an audio file in seconds, or nil if it can't be read.
    static func audioDuration(of url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0 else { return nil }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    // MARK: Transcription

    /// Transcribes a recording (again). The first transcript of a recording is also put into the note's text.
    func transcribe(_ recordingID: UUID, inNote noteID: UUID) {
        guard transcriptions[recordingID] == nil,
              let recording = store.recordings(in: noteID).first(where: { $0.id == recordingID }),
              let url = url(for: recording) else { return }
        transcriptStates[recordingID] = .working
        let engine = transcriber, locale = locale
        transcriptions[recordingID] = Task { [weak self] in
            let outcome: Result<String, Error>
            do {
                outcome = .success(try await engine.transcribe(fileAt: url, locale: locale))
            } catch {
                outcome = .failure(error)
            }
            self?.finishTranscription(recordingID, inNote: noteID, outcome)
        }
    }

    private func finishTranscription(_ recordingID: UUID, inNote noteID: UUID, _ outcome: Result<String, Error>) {
        transcriptions[recordingID] = nil
        switch outcome {
        case .success(let text):
            transcriptStates[recordingID] = nil
            store.updateRecording(recordingID, inNote: noteID) { $0.transcript = text }
            filePendingTranscripts()
        case .failure(let failure as TranscriptionFailure) where failure.reason == .needsDownload:
            transcriptStates[recordingID] = .needsDownload
        case .failure(let failure as TranscriptionFailure) where failure.reason == .unsupportedLanguage:
            transcriptStates[recordingID] = .unsupported
        case .failure(is CancellationError):
            transcriptStates[recordingID] = nil
        case .failure(let error):
            transcriptStates[recordingID] = .failed(error.localizedDescription)
        }
    }

    /// TRANSCRIPT HOOK, the part that chooses between its two halves. A transcript waiting on a note that
    /// no editor can be holding is put straight into the stored text. One waiting on the selected note is
    /// left alone: `NoteRecordingsSection` puts it in through the editor, at once if the note is on screen
    /// and otherwise the next time it is. Safe to call at any time, any number of times.
    func filePendingTranscripts() {
        for noteID in VoiceNoteLogic.notesToFile(store.notes, isOpen: isNoteOpen) {
            store.insertPendingTranscripts(intoNote: noteID)
        }
    }

    /// Waits for every transcription now running, but never longer than `timeout` (tests and debug scenes).
    /// Returns false if something was still running when the time ran out.
    @discardableResult
    func waitForTranscriptions(timeout: TimeInterval = 30) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !transcriptions.isEmpty {
            if Date() >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    // MARK: Playback

    func togglePlayback(_ recording: NoteRecording) {
        if playingID == recording.id, let player {
            if player.isPlaying {
                player.pause()
            } else {
                AudioRoute.play()
                player.play()
            }
            isPlaying = player.isPlaying
        } else if load(recording), let player {
            AudioRoute.play()
            isPlaying = player.play()
        }
        if isPlaying { startTicker() } else { stopTickerIfIdle() }
    }

    func seek(_ recording: NoteRecording, to time: TimeInterval) {
        guard playingID == recording.id || load(recording), let player else { return }
        player.currentTime = min(max(0, time), player.duration)
        position = player.currentTime
    }

    func stopPlayback() {
        if player != nil { AudioRoute.release() }
        player?.stop()
        player = nil
        playingID = nil
        isPlaying = false
        position = 0
        stopTickerIfIdle()
    }

    private func load(_ recording: NoteRecording) -> Bool {
        guard !isRecording, let url = url(for: recording), let loaded = try? AVAudioPlayer(contentsOf: url) else { return false }
        player?.stop()
        loaded.prepareToPlay()
        player = loaded
        playingID = recording.id
        position = 0
        isPlaying = false
        return true
    }

    // MARK: Ticker

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Common modes, so it keeps running while a slider or menu is tracking the mouse.
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTickerIfIdle() {
        guard !isRecording, !isPlaying else { return }
        ticker?.invalidate()
        ticker = nil
    }

    func tick() {
        if isRecording {
            if let sample = capture.sample() {
                missedSamples = 0
                elapsed = sample.elapsed
                levels = VoiceMeter.pushing(sample.level, onto: levels)
                if sample.elapsed >= VoiceNoteLogic.maximumDuration { stopRecording() }
            } else {
                missedSamples += 1
                if missedSamples >= VoiceNoteLogic.missedSamplesBeforeStop {
                    // The recorder stopped by itself (device unplugged, disk full).
                    let kept = stopRecording() != nil
                    problem = .failed(kept
                        ? "Recording stopped unexpectedly. What was captured has been kept."
                        : "Recording stopped unexpectedly, and nothing had been captured.")
                }
            }
        }
        if let player, playingID != nil {
            if player.isPlaying {
                position = player.currentTime
            } else if isPlaying {
                // Reached the end.
                isPlaying = false
                position = 0
                AudioRoute.release()
            }
        }
        stopTickerIfIdle()
    }

    // MARK: Housekeeping

    /// Removes the audio of recordings that were deleted during this run (directly, or with their note).
    /// Runs when the app quits, when no Undo can bring them back. See `VoiceFiles.filesToRemoveAtQuit`.
    func removeDeletedAudio() {
        guard let directory, !directoryIsTemporary else { return }
        let referenced = store.recordingFileNames
        for name in VoiceFiles.filesToRemoveAtQuit(seenAttached: seenAttached, referenced: referenced) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        seenAttached.formIntersection(referenced)
    }

    #if os(iOS)
    /// An iPhone app is rarely told that it is being closed, so deleted audio is cleared away when it
    /// leaves the screen instead, unless Undo is still on offer.
    private func didLeaveScreen() {
        guard !isRecording, store.toast?.canUndo != true else { return }
        removeDeletedAudio()
    }

    /// A call, an alarm or another app has taken over the sound. What was recorded is kept at once,
    /// since iOS may not give Dayfold another chance to.
    private func wasInterrupted() {
        if isRecording {
            let kept = stopRecording() != nil
            store.flush()
            problem = .failed(kept
                ? "A call or another app stopped the recording. What was captured has been kept."
                : "A call or another app stopped the recording before anything was captured.")
        } else if isPlaying {
            player?.pause()
            isPlaying = false
            stopTickerIfIdle()
        }
    }
    #endif

    private func appWillTerminate() {
        if isRecording {
            stopRecording()
            store.flush()
        }
        stopPlayback()
        removeDeletedAudio()
        if directoryIsTemporary, let directory { try? FileManager.default.removeItem(at: directory) }
    }
}
