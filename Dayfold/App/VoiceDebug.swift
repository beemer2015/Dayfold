#if DEBUG
import AppKit
import AVFoundation
import SwiftUI

/// Voice-note states for checking by eye, with no microphone and no permission prompt:
/// `Dayfold --demo --scene voice | voice-recording | voice-denied | voice-menubar | voice-live`.
@MainActor
enum VoiceDebug {
    static weak var controller: VoiceNotes?
    private static var previewWindow: NSWindow?

    static func apply(scene: String, store: PlannerStore, app: AppState) async {
        // These scenes add notes and audio files, so they only run on throwaway demo data.
        guard CommandLine.arguments.contains("--demo"), let voice = controller, let directory = voice.directory else {
            print("VOICE scenes need --demo")
            fflush(stdout)
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Start part-way in, so a screenshot shows a believable timer and a full row of bars.
        voice.capture = SimulatedCapture(permission: scene == "voice-denied" ? .denied : .granted, headStart: 7)

        let note = store.addNote(title: "Standup notes")
        store.updateNote(note.id) {
            $0.icon = "🎙️"
            $0.setMarkdown("## Follow-ups\n- [ ] Send the mockups\n\nRemember to book the dentist on Friday.")
        }
        let first = NoteRecording(
            fileName: VoiceFiles.fileName(for: UUID()), duration: 3, createdAt: Date().addingTimeInterval(-5_400),
            transcript: "Remember to book the dentist on Friday.", transcriptInserted: true
        )
        let second = NoteRecording(fileName: VoiceFiles.fileName(for: UUID()), duration: 2, createdAt: Date().addingTimeInterval(-600))
        for recording in [first, second] {
            try? writeChime(to: directory.appendingPathComponent(recording.fileName), seconds: recording.duration)
            store.attach(recording, toNote: note.id)
        }
        app.selection = .notes
        app.selectedNoteID = note.id

        switch scene {
        case "voice-recording", "voice-denied":
            try? await Task.sleep(for: .milliseconds(300))
            await voice.startRecording(into: note.id)
        case "voice-menubar":
            await voice.startRecording(into: nil)
            let host = NSHostingView(rootView: MenuBarView().environment(store).environment(app).environment(voice))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 344, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Menu bar panel"
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
            previewWindow = window
        case "voice-live":
            // The real pipeline end to end, inside the sandbox: synthesised speech → file → on-device
            // transcript → note text (through the open editor, since this note is the selected one).
            // Every wait is bounded, so this always prints exactly one line starting "VOICE ".
            let spoken = NoteRecording(fileName: VoiceFiles.fileName(for: UUID()), duration: 0)
            let url = directory.appendingPathComponent(spoken.fileName)
            do {
                let seconds = try await renderSpeech("Pick up the dry cleaning before six, and email Sam the budget draft.", to: url)
                var recording = spoken
                recording.duration = seconds
                store.attach(recording, toNote: note.id)
                voice.transcribe(recording.id, inNote: note.id)
                if await voice.waitForTranscriptions(timeout: 30) {
                    let transcript = store.recordings(in: note.id).first { $0.id == recording.id }?.transcript
                    // The editor saves its draft a moment after the text is inserted.
                    var inText = false
                    for _ in 0..<30 where !inText {
                        try? await Task.sleep(for: .milliseconds(100))
                        inText = transcript.map { !$0.isEmpty && (store.notes.first { $0.id == note.id }?.body.contains($0) ?? false) } ?? false
                    }
                    print("VOICE transcript: \(transcript ?? "nil") state: \(String(describing: voice.transcriptStates[recording.id])) in note text: \(inText)")
                } else {
                    print("VOICE timed out: transcription was still running after 30 s")
                }
            } catch {
                print("VOICE synthesis failed: \(error)")
            }
            fflush(stdout)
        default:
            break
        }
    }

    /// A soft two-note chime as AAC in an .m4a, so the player has something real to load.
    static func writeChime(to url: URL, seconds: Double) throws {
        let sampleRate = 44_100.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frames
        for index in 0..<Int(frames) {
            let time = Double(index) / sampleRate
            let envelope = Float(min(1, time * 20) * max(0, 1 - time / seconds))
            samples[index] = 0.25 * envelope * Float(sin(2 * .pi * (time < seconds / 2 ? 660 : 880) * time))
        }
        try file.write(from: buffer)
        file.close()
    }

    /// Speaks `text` into an .m4a without using the speakers or the microphone. Returns its length in seconds.
    /// Throws if the synthesiser has not finished within `timeout`, so a caller can never hang on it.
    static func renderSpeech(_ text: String, to url: URL, timeout: TimeInterval = 15) async throws -> TimeInterval {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        let sink = SpeechSink(url: url)
        synthesizer.write(utterance) { buffer in sink.take(buffer) }
        let deadline = Date().addingTimeInterval(timeout)
        while !sink.isFinished {
            if Date() >= deadline {
                synthesizer.stopSpeaking(at: .immediate)
                _ = try? sink.finish()
                throw VoiceDebugError(message: "Speech synthesis didn't finish within \(Int(timeout)) s.")
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return try sink.finish()
    }
}

struct VoiceDebugError: Error, CustomStringConvertible {
    var message: String
    var description: String { message }
}

/// Collects the synthesiser's buffers into an audio file. The synthesiser calls back on its own queue.
private final class SpeechSink: @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL
    private var file: AVAudioFile?
    private var frames: AVAudioFramePosition = 0
    private var sampleRate = 0.0
    private var failure: Error?
    private var finished = false

    init(url: URL) { self.url = url }

    var isFinished: Bool { lock.withLock { finished } }

    func take(_ buffer: AVAudioBuffer) {
        lock.withLock {
            guard !finished, let pcm = buffer as? AVAudioPCMBuffer else { return }
            // A zero-length buffer marks the end.
            guard pcm.frameLength > 0 else { return finished = true }
            do {
                if file == nil {
                    sampleRate = pcm.format.sampleRate
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: pcm.format.sampleRate,
                        AVNumberOfChannelsKey: Int(pcm.format.channelCount),
                        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                    ]
                    file = try AVAudioFile(
                        forWriting: url, settings: settings,
                        commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved
                    )
                }
                try file?.write(from: pcm)
                frames += AVAudioFramePosition(pcm.frameLength)
            } catch {
                failure = error
                finished = true
            }
        }
    }

    /// Closes the file and returns its length in seconds.
    func finish() throws -> TimeInterval {
        try lock.withLock {
            finished = true
            file?.close()
            file = nil
            if let failure { throw failure }
            return sampleRate > 0 ? Double(frames) / sampleRate : 0
        }
    }
}

/// A pretend microphone: a fixed permission answer, a moving level, and a chime written when it stops.
@MainActor
final class SimulatedCapture: AudioCapturing {
    var permission: MicrophonePermission
    var hasInputDevice = true
    private let headStart: TimeInterval
    private var url: URL?
    private var startedAt = Date()

    /// `headStart` makes a new recording begin that many seconds in (debug scenes use it for screenshots).
    init(permission: MicrophonePermission, headStart: TimeInterval = 0) {
        self.permission = permission
        self.headStart = headStart
    }

    func requestPermission() async -> Bool { permission == .granted }

    func start(writingTo url: URL) throws {
        self.url = url
        startedAt = Date().addingTimeInterval(-headStart)
    }

    func sample() -> (elapsed: TimeInterval, level: Double)? {
        guard url != nil else { return nil }
        let elapsed = Date().timeIntervalSince(startedAt)
        return (elapsed, 0.15 + 0.7 * abs(sin(elapsed * 5.3) * sin(elapsed * 1.7)))
    }

    @discardableResult
    func stop() -> TimeInterval {
        guard let url else { return 0 }
        self.url = nil
        let seconds = min(Date().timeIntervalSince(startedAt), 10)
        try? VoiceDebug.writeChime(to: url, seconds: seconds)
        return seconds
    }
}
#endif
