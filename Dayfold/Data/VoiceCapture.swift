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
    var errorDescription: String? { "Recording couldn't start. Check that a microphone is connected and selected in System Settings › Sound." }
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

    var hasInputDevice: Bool { AVCaptureDevice.default(for: .audio) != nil }

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(writingTo url: URL) throws {
        let recorder = try AVAudioRecorder(url: url, settings: Self.settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else { throw CaptureError() }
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
        return seconds
    }
}
