import AVFoundation
import Foundation
import Speech

enum TranscriptionReadiness: Equatable {
    case ready, needsDownload, unsupported
}

struct TranscriptionFailure: LocalizedError, Equatable {
    enum Reason: Equatable { case unsupportedLanguage, needsDownload, unreadableFile }
    var reason: Reason

    var errorDescription: String? {
        switch reason {
        case .unsupportedLanguage: "Transcription isn't available in \(DeviceText.anywhere)'s language."
        case .needsDownload: "The speech model for \(DeviceText.anywhere)'s language isn't installed yet."
        case .unreadableFile: "The recording couldn't be read."
        }
    }
}

/// Turns a recorded file into text. The app uses `OnDeviceTranscriber`; tests use a stand-in.
protocol SpeechTranscribing: Sendable {
    func readiness(for locale: Locale) async -> TranscriptionReadiness
    func transcribe(fileAt url: URL, locale: Locale) async throws -> String
}

/// Speech-to-text with the system's on-device model (SpeechAnalyzer + SpeechTranscriber).
/// Audio never leaves the Mac, and no speech-recognition permission is involved.
struct OnDeviceTranscriber: SpeechTranscribing {
    func readiness(for locale: Locale) async -> TranscriptionReadiness {
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return .unsupported }
        // `installedLocales` only looks. (`AssetInventory.status` can report `.supported` for a model that
        // already works, and `assetInstallationRequest` reserves the language for this app as a side effect,
        // so neither is used. An installed model needs no request before it can be used.)
        let wanted = supported.identifier(.bcp47)
        let installed = await SpeechTranscriber.installedLocales
        return installed.contains { $0.identifier(.bcp47) == wanted } ? .ready : .needsDownload
    }

    func transcribe(fileAt url: URL, locale: Locale) async throws -> String {
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw TranscriptionFailure(reason: .unsupportedLanguage)
        }
        guard await readiness(for: locale) == .ready else { throw TranscriptionFailure(reason: .needsDownload) }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw TranscriptionFailure(reason: .unreadableFile) }

        let transcriber = SpeechTranscriber(locale: supported, preset: .transcription)
        // The analyzer reads the file by itself and ends the result stream when the file is done.
        let analyzer = try await SpeechAnalyzer(inputAudioFile: file, modules: [transcriber], finishAfterFile: true)
        let text = try await withTaskCancellationHandler {
            var pieces: [String] = []
            for try await result in transcriber.results where result.isFinal {
                pieces.append(String(result.text.characters))
            }
            return VoiceText.joined(pieces)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
        try Task.checkCancellation()
        return text
    }
}
