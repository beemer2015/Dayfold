import SwiftUI

/// The voice-notes strip at the bottom of a note: its recordings, each with a player, and the record button.
/// It stands alone beside whatever editor shows the note. The one thing it asks of the editor is
/// `insertText`, which must put the given plain text into the editor's own copy of the note and save
/// that copy (`PlannerStore.saveNote`) before it returns: the recording is marked "inserted" straight after.
///
/// Put it in the editor unconditionally and only for the note `AppState.selectedNoteID` names: that is
/// how the rest of the feature knows which note an editor may be holding (`VoiceNotes.isNoteOpen`).
struct NoteRecordingsSection: View {
    @Environment(PlannerStore.self) private var store
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    let noteID: UUID
    /// Leaves room for a phone's keyboard: only a running recording shows. The section stays in place, for its transcripts.
    var isTuckedAway = false
    /// TRANSCRIPT HOOK, editor-open half. Insert into the editor's copy of the note, then save it, then return.
    var insertText: (String) -> Void
    #if os(iOS)
    /// What the recordings need: on a phone the line under one can wrap, and text can be set large.
    @State private var listHeight: CGFloat = 62
    #endif

    private func listLimit(_ count: Int) -> CGFloat {
        #if os(iOS)
        min(listHeight, 220)
        #else
        min(CGFloat(count) * 62, 190)
        #endif
    }

    var body: some View {
        // Nothing to show where recording is off and the note has no recordings (the demo in Release, tests).
        if let voice, voice.canRecord || !store.recordings(in: noteID).isEmpty {
            let recordings = store.recordings(in: noteID)
            let showsRecorder = !isTuckedAway || (voice.isRecording && voice.recordingNoteID == noteID)
            VStack(alignment: .leading, spacing: 0) {
                if showsRecorder { Divider() }
                if !recordings.isEmpty, !isTuckedAway {
                    HStack(spacing: 6) {
                        Text("VOICE NOTES").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text("\(recordings.count)").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(recordings) { recording in
                                RecordingRow(recording: recording, noteID: noteID, voice: voice)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        #if os(iOS)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                        #endif
                    }
                    .frame(maxHeight: listLimit(recordings.count))
                }
                if let problem = voice.problem, !voice.isRecording {
                    VoiceProblemBanner(problem: problem) { voice.problem = nil }
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                }
                if voice.canRecord, showsRecorder {
                    RecorderBar(voice: voice, noteID: noteID)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                }
            }
            // onAppear also runs when the window is reopened: the editor's draft survives the window being
            // closed, so transcripts that arrived meanwhile are still waiting and go in through it now.
            .onAppear {
                insertPending()
                fileLater(voice)
            }
            .onChange(of: pendingIDs) { insertPending() }
            .onDisappear { fileLater(voice) }
        }
    }

    /// Lets the store put in transcripts waiting on notes that are no longer selected (their editors are gone).
    /// Queued, never called directly from onAppear or onDisappear: when the selection moves from one note to
    /// another, the old editor saves its draft after the new one has appeared, and that save must come first.
    private func fileLater(_ voice: VoiceNotes) {
        Task { @MainActor in voice.filePendingTranscripts() }
    }

    private var pendingIDs: [UUID] {
        store.notes.first { $0.id == noteID }.map { VoiceNoteLogic.pendingInsertions(in: $0).map(\.id) } ?? []
    }

    private func insertPending() {
        guard let note = store.notes.first(where: { $0.id == noteID }) else { return }
        for recording in VoiceNoteLogic.pendingInsertions(in: note) {
            insertText(recording.transcript ?? "")
            store.updateRecording(recording.id, inNote: noteID) { $0.transcriptInserted = true }
        }
    }
}

/// Record button when idle; timer, live level and Stop while recording.
struct RecorderBar: View {
    let voice: VoiceNotes
    /// nil records into a new note (menu bar).
    let noteID: UUID?
    var idleTitle = "Record"

    private var isRecordingHere: Bool { voice.isRecording && voice.recordingNoteID == noteID }

    var body: some View {
        HStack(spacing: 10) {
            if isRecordingHere {
                Circle().fill(.red).frame(width: 9, height: 9)
                    .accessibilityHidden(true)
                Text(VoiceText.clock(voice.elapsed))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .accessibilityLabel("Recording, \(VoiceText.clock(voice.elapsed))")
                LevelBars(levels: voice.levels)
                    .frame(height: 18)
                    .frame(maxWidth: 150)
                Spacer(minLength: 0)
                Button("Cancel") { voice.cancelRecording() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Stop and discard this recording")
                Button {
                    voice.stopRecording()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop and keep the recording")
            } else {
                Button {
                    Task { await voice.startRecording(into: noteID) }
                } label: {
                    Label(idleTitle, systemImage: "mic.fill")
                        .font(.callout)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .rowHighlight(cornerRadius: 6)
                }
                .buttonStyle(.plain)
                .disabled(voice.isRecording || voice.isStarting)
                .help(voice.isRecording ? "Another recording is in progress" : "Record a voice note. It's transcribed on \(DeviceText.this).")
                if voice.isRecording {
                    Text("Recording elsewhere…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: 26)
    }
}

/// A row of small bars, one per recent level sample, newest on the right.
struct LevelBars: View {
    var levels: [Double]

    var body: some View {
        GeometryReader { geometry in
            let count = VoiceMeter.historyLength
            let padded = Array(repeating: 0.0, count: max(0, count - levels.count)) + levels.suffix(count)
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(padded.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Color.red.opacity(0.75))
                        .frame(height: max(2, geometry.size.height * level))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

private struct RecordingRow: View {
    @Environment(PlannerStore.self) private var store
    let recording: NoteRecording
    let noteID: UUID
    let voice: VoiceNotes

    #if os(macOS)
    private static let datePriority = 0.0
    #else
    /// Where a note is narrow (a phone, or an iPad with the list beside it) the slider gives way, not the time.
    private static let datePriority = 1.0
    #endif

    var body: some View {
        let isCurrent = voice.playingID == recording.id
        let hasAudio = voice.hasAudio(recording)
        HStack(alignment: .top, spacing: 10) {
            Button {
                voice.togglePlayback(recording)
            } label: {
                Image(systemName: isCurrent && voice.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(hasAudio ? Color.appAccent : Color.secondary.opacity(0.5), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!hasAudio || voice.isRecording)
            .accessibilityLabel(isCurrent && voice.isPlaying ? "Pause" : "Play")

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text("\(DayText.relative(recording.createdAt)) \(DayText.time(recording.createdAt))")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .layoutPriority(Self.datePriority)
                    Slider(
                        value: Binding(
                            get: { isCurrent ? voice.position : 0 },
                            set: { voice.seek(recording, to: $0) }
                        ),
                        in: 0...max(recording.duration, 0.1)
                    )
                    .controlSize(.mini)
                    .disabled(!hasAudio || voice.isRecording)
                    .accessibilityLabel("Position")
                    Text(isCurrent ? "\(VoiceText.clock(voice.position)) / \(VoiceText.clock(recording.duration))" : VoiceText.clock(recording.duration))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                status(hasAudio: hasAudio)
            }

            Menu {
                if let transcript = recording.transcript, !transcript.isEmpty {
                    Button("Copy Transcript") {
                        Clipboard.copy(transcript)
                    }
                    Button("Add Transcript to Note Again") {
                        store.updateRecording(recording.id, inNote: noteID) { $0.transcriptInserted = false }
                    }
                }
                Button(recording.transcript == nil ? "Transcribe" : "Transcribe Again") {
                    voice.transcribe(recording.id, inNote: noteID)
                }
                .disabled(!hasAudio)
                Divider()
                Button("Delete Recording", role: .destructive) {
                    if voice.playingID == recording.id { voice.stopPlayback() }
                    store.deleteRecording(recording.id, inNote: noteID)
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 20, height: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .rowHighlight(cornerRadius: 8)
    }

    @ViewBuilder
    private func status(hasAudio: Bool) -> some View {
        Group {
            if !hasAudio {
                Label("The audio file is missing.", systemImage: "exclamationmark.triangle")
            } else {
                switch voice.transcriptStates[recording.id] {
                case .working:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Transcribing on \(DeviceText.this)…")
                    }
                case .needsDownload:
                    Text("The speech model for \(DeviceText.this)'s language isn't installed yet.")
                case .unsupported:
                    Text("Transcription isn't available in \(DeviceText.this)'s language.")
                case .failed(let message):
                    HStack(spacing: 6) {
                        Text(message).lineLimit(1)
                        Button("Try Again") { voice.transcribe(recording.id, inNote: noteID) }
                            .linkButton()
                            .foregroundStyle(.tint)
                    }
                case nil:
                    if let transcript = recording.transcript {
                        Text(transcript.isEmpty ? "No speech found." : transcript).lineLimit(2)
                    } else {
                        Button("Transcribe") { voice.transcribe(recording.id, inNote: noteID) }
                            .linkButton()
                            .foregroundStyle(.tint)
                    }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Why recording couldn't start, with a way out.
struct VoiceProblemBanner: View {
    let problem: VoiceNotes.Problem
    /// Stacks the button under the text, for the narrow menu bar panel.
    var isCompact = false
    var dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: problem == .microphoneDenied ? "mic.slash.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(isCompact ? .caption : .callout)
                    .fixedSize(horizontal: false, vertical: true)
                if isCompact, problem == .microphoneDenied { settingsButton }
            }
            Spacer(minLength: 4)
            if !isCompact, problem == .microphoneDenied { settingsButton }
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Dismiss")
        }
        .padding(10)
        .cardBackground(cornerRadius: 10)
    }

    private var settingsButton: some View {
        Button("Open Settings") { SystemSettings.microphone.open() }
        .controlSize(.small)
    }

    private var message: String {
        switch problem {
        case .microphoneDenied:
            "Dayfold isn't allowed to use the microphone. You can allow it in \(DeviceText.settingsApp) › Privacy & Security › Microphone."
        case .noMicrophone:
            #if os(macOS)
            "No microphone was found. Connect one, or choose an input in System Settings › Sound."
            #else
            "No microphone was found. A call or another app may be using it."
            #endif
        case .failed(let text):
            text
        }
    }
}

#if os(macOS)
/// The voice-note line in the menu bar panel: record into a new note, see it running, jump to the result.
struct MenuBarRecorder: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let voice, voice.canRecord {
            VStack(alignment: .leading, spacing: 6) {
                if voice.isRecording, voice.recordingNoteID != nil {
                    // A recording started in a note is running; it can be stopped from here too.
                    HStack(spacing: 8) {
                        Circle().fill(.red).frame(width: 9, height: 9)
                        Text("Recording in a note · \(VoiceText.clock(voice.elapsed))").font(.callout).monospacedDigit()
                        Spacer(minLength: 0)
                        Button("Stop") { voice.stopRecording() }
                    }
                } else {
                    RecorderBar(voice: voice, noteID: nil, idleTitle: "Record a voice note")
                }
                if let problem = voice.problem, !voice.isRecording {
                    VoiceProblemBanner(problem: problem, isCompact: true) { voice.problem = nil }
                }
                if !voice.isRecording, let saved = voice.lastSavedNoteID, let note = store.notes.first(where: { $0.id == saved }) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                        Text("Saved to “\(note.title)”").lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Open") {
                            DockPresence.shared.show()
                            openWindow(id: "main")
                            NSApp.activate(ignoringOtherApps: true)
                            app.selectedNoteID = saved
                            app.selection = .notes
                        }
                        .buttonStyle(.link)
                    }
                    .font(.caption)
                }
            }
        }
    }
}
#endif
