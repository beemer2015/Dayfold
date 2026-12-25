#if DEBUG
import AVFoundation
import Foundation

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
        try? Self.writeChime(to: url, seconds: seconds)
        return seconds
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
}
#endif
