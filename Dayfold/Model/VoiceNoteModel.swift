import Foundation

/// A voice recording attached to a note. The audio is a file in the recordings folder; this is its record.
struct NoteRecording: Identifiable, Codable, Hashable {
    var id = UUID()
    /// File name inside the recordings folder ("<uuid>.m4a"). Never a path.
    var fileName: String
    /// Length in seconds.
    var duration: TimeInterval
    var createdAt = Date()
    /// nil until transcription has finished; empty when no speech was found.
    var transcript: String?
    /// True once the transcript has been put into the note's text, so it is never added twice.
    var transcriptInserted: Bool?
}

enum VoiceText {
    /// Joins the transcriber's final pieces into tidy text. Later pieces arrive with their own leading space.
    static func joined(_ pieces: [String]) -> String {
        pieces.joined()
            .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
            .joined(separator: " ")
    }

    /// The note text with a transcript added as a new paragraph at the end.
    static func appending(_ transcript: String, to body: String) -> String {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return body }
        var base = body
        while let last = base.last, last.isWhitespace { base.removeLast() }
        return base.isEmpty ? text : base + "\n\n" + text
    }

    /// "0:07", "12:05", "1:02:03".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    /// The title given to a note made by recording from the menu bar.
    static func noteTitle(for date: Date) -> String {
        "Voice note, " + date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}

enum VoiceMeter {
    /// Bars kept for the live level display.
    static let historyLength = 28

    /// Maps the recorder's average power (dBFS, about -160…0) to 0…1. Quieter than -50 dB reads as silence.
    static func level(decibels: Float) -> Double {
        guard decibels.isFinite else { return 0 }
        return Double(min(1, max(0, (decibels + 50) / 50)))
    }

    static func pushing(_ level: Double, onto history: [Double], capacity: Int = historyLength) -> [Double] {
        Array((history + [min(1, max(0, level))]).suffix(max(0, capacity)))
    }
}

enum VoiceFiles {
    static let folderName = "Recordings"
    static let fileExtension = "m4a"

    static func fileName(for id: UUID) -> String { "\(id.uuidString).\(fileExtension)" }

    /// Audio files to remove when the app quits: only files this run of the app has itself seen attached
    /// to a note and that no note points at any more (the recording or its note was deleted and the Undo
    /// has lapsed). A file this run never saw attached is never touched, whatever the planner file says,
    /// so a planner that failed to load, or one rewritten by an older copy of Dayfold, cannot cost any audio.
    static func filesToRemoveAtQuit(seenAttached: Set<String>, referenced: Set<String>) -> [String] {
        seenAttached.subtracting(referenced).filter { $0.hasSuffix("." + fileExtension) && !$0.contains("/") }.sorted()
    }
}

enum VoiceNoteLogic {
    /// Shorter recordings (a slip of the finger) are thrown away.
    static let minimumDuration: TimeInterval = 0.5
    /// Recording stops by itself after this long.
    static let maximumDuration: TimeInterval = 2 * 60 * 60
    /// Empty readings in a row (one every 0.08 s) before the recorder is taken to have stopped by itself.
    /// More than one, because a recorder may need a moment after starting before it reports that it is running.
    static let missedSamplesBeforeStop = 6

    /// Recordings whose transcript is ready but not yet in the note's text.
    static func pendingInsertions(in note: Note) -> [NoteRecording] {
        (note.recordings ?? []).filter { !($0.transcript ?? "").isEmpty && $0.transcriptInserted != true }
    }

    /// Notes whose waiting transcripts the store may put into the text itself: every note with one waiting,
    /// except a note an editor may be holding a draft of (the editor has to do it, or its draft would undo it).
    static func notesToFile(_ notes: [Note], isOpen: (UUID) -> Bool) -> [UUID] {
        notes.filter { !pendingInsertions(in: $0).isEmpty && !isOpen($0.id) }.map(\.id)
    }
}

extension Note {
    /// TRANSCRIPT TEXT: the one place that decides how a transcript becomes part of a note's text.
    /// Both halves of the transcript hook end up here. Today it adds a plain paragraph to the Markdown body.
    /// If notes gain another text format, change this function and nothing else in the voice feature.
    mutating func appendTranscript(_ transcript: String) {
        // A rich note takes the words as plain paragraphs, so nothing in a transcript is read as markup.
        if rich != nil {
            append(plainText: transcript.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            body = VoiceText.appending(transcript, to: body)
        }
    }
}
