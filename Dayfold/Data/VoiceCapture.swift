import AVFoundation
import Foundation

enum MicrophonePermission: Equatable {
    case undetermined, denied, granted
}

/// What the voice-notes controller needs from a microphone. The app uses `MicrophoneCapture`;
/// tests and debug scenes use a stand-in, so nothing there needs a real microphone or a permission prompt.
@MainActor
protocol AudioCapturing: AnyObject {
    var permission: MicrophonePermission { get }
    var hasInputDevice: Bool { get }
    /// Shows the system prompt the first time. Returns whether recording is allowed.
    func requestPermission() async -> Bool
    func start(writingTo url: URL) throws
    /// Time recorded so far and the current input level (0…1); nil when not recording.
    func sample() -> (elapsed: TimeInterval, level: Double)?
    /// Stops, finishes the file and returns its length in seconds.
    @discardableResult func stop() -> TimeInterval
}

struct CaptureError: LocalizedError {
    var errorDescription: String? {
        #if os(macOS)
        "Recording couldn't start. Check that a microphone is connected and selected in System Settings › Sound."
        #else
        "Recording couldn't start. A call or another app may be using the microphone."
        #endif
    }
}

@MainActor
final class MicrophoneCapture: AudioCapturing {
    private var recorder: AVAudioRecorder?

    /// AAC in an .m4a, mono. Roughly 0.5 to 0.9 MB a minute; what the recorder really writes is unmeasured.
    static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100.0,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]

    var permission: MicrophonePermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        case .undetermined: .undetermined
        @unknown default: .undetermined
        }
    }

    var hasInputDevice: Bool {
        #if os(macOS)
        AVCaptureDevice.default(for: .audio) != nil
        #else
        AVAudioSession.sharedInstance().isInputAvailable
        #endif
    }

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(writingTo url: URL) throws {
        try AudioRoute.record()
        let recorder = try AVAudioRecorder(url: url, settings: Self.settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            AudioRoute.release()
            throw CaptureError()
        }
        self.recorder = recorder
    }

    func sample() -> (elapsed: TimeInterval, level: Double)? {
        guard let recorder, recorder.isRecording else { return nil }
        recorder.updateMeters()
        return (recorder.currentTime, VoiceMeter.level(decibels: recorder.averagePower(forChannel: 0)))
    }

    @discardableResult
    func stop() -> TimeInterval {
        guard let recorder else { return 0 }
        // currentTime drops back to 0 once stopped, so read it first.
        let seconds = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        AudioRoute.release()
        return seconds
    }
}

/// On an iPhone or iPad an app says what it wants to do with sound before doing it, and hands the
/// speaker and microphone back afterwards so that music can carry on. A Mac has no such step.
@MainActor
enum AudioRoute {
    #if os(iOS)
    /// Giving the route back can take a moment, so that is done off the main thread. One queue for all of it
    /// keeps the order: a recording started right after playback isn't cut off by the playback's end.
    private static let queue = DispatchQueue(label: "local.dayfold.audio-route")
    #endif

    static func record() throws {
        #if os(iOS)
        try queue.sync {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .default, options: .allowBluetoothHFP)
            try AVAudioSession.sharedInstance().setActive(true)
        }
        #endif
    }

    /// Playback is heard even with the iPhone's ringer switched off, as in any player.
    static func play() {
        #if os(iOS)
        queue.sync {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        #endif
    }

    static func release() {
        #if os(iOS)
        queue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
    }
}
