import SwiftUI

/// What is running now: a recording, a focus countdown, or a countdown that has just ended. On a phone it takes
/// the add bar's place; an iPad has it at the bottom of the screen. (The Mac's menu bar shows the same.)
struct RunningBar: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    /// Next to a phone's shrunken tabs, where there is little room.
    var isInline = false
    /// What the + beside a countdown does; without it there is no +.
    var add: (() -> Void)?

    /// True while something runs that the screen doesn't show itself, as a note does with its own recording.
    static func isNeeded(voice: VoiceNotes?, focus: FocusTimer?, openNoteID: UUID?) -> Bool {
        if let voice, voice.isRecording { return openNoteID == nil || voice.recordingNoteID != openNoteID }
        return focus?.run != nil || focus?.finished != nil
    }

    var body: some View {
        HStack(spacing: 4) {
            if let voice, voice.isRecording {
                recording(voice)
            } else if let focus, let run = focus.run {
                countdown(focus, run)
            } else if let focus, let session = focus.finished {
                finished(focus, session)
            }
        }
    }

    @ViewBuilder
    private func recording(_ voice: VoiceNotes) -> some View {
        Circle().fill(.red).frame(width: 10, height: 10).padding(.leading, 8)
        Text(VoiceText.clock(voice.elapsed))
            .font(.callout.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .accessibilityLabel("Recording, \(VoiceText.clock(voice.elapsed))")
        LevelBars(levels: voice.levels).frame(height: 18)
        RunningBarButton("Discard this recording", "trash") { voice.cancelRecording() }
            .foregroundStyle(.secondary)
        RunningBarButton("Stop and keep the recording", "stop.fill") { stop(voice) }
            .foregroundStyle(.red)
    }

    /// Stops, and says where the recording went, as the note it is in isn't on screen.
    private func stop(_ voice: VoiceNotes) {
        let isNew = voice.recordingNoteID == nil
        guard let noteID = voice.stopRecording(), let note = store.notes.first(where: { $0.id == noteID }) else {
            store.announce("That was too short to keep", symbol: "waveform.slash")
            return
        }
        store.announce(isNew ? "Voice note saved" : "Saved to “\(note.title)”", symbol: "checkmark.circle.fill", action: "Open") {
            app.selectedNoteID = noteID
            app.selection = .notes
        }
    }

    @ViewBuilder
    private func countdown(_ focus: FocusTimer, _ run: FocusTimer.Run) -> some View {
        Button {
            if store.task(run.taskID) != nil { app.selectedTaskID = run.taskID }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    ProgressRing(fraction: focus.progress, size: 28, lineWidth: 3)
                    Image(systemName: run.kind == .rest ? "cup.and.saucer.fill" : "timer").font(.caption2).foregroundStyle(.tint)
                }
                VStack(alignment: .leading, spacing: -1) {
                    Text(focus.clockText)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    if !isInline {
                        Text(run.kind == .rest ? "Break" : run.isPaused ? "Paused · \(run.title)" : run.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        RunningBarButton(run.isPaused ? "Resume" : "Pause", run.isPaused ? "play.fill" : "pause.fill") {
            if run.isPaused { focus.resume() } else { focus.pause() }
        }
        RunningBarButton("Stop", "stop.fill") { focus.stop() }
        if let add, !isInline { RunningBarButton("Add a task, event or note, or search", "plus", action: add).foregroundStyle(.tint) }
    }

    @ViewBuilder
    private func finished(_ focus: FocusTimer, _ session: FocusSession) -> some View {
        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.tint).padding(.leading, 6)
        Text(isInline ? "Done" : "\(DayText.duration(minutes: session.minutes)) done").font(.callout).lineLimit(1)
        Spacer(minLength: 0)
        Button("\(FocusTimer.breakMinutes) min break") { focus.startBreak() }
            .font(.callout.weight(.medium))
            .buttonStyle(.borderless)
        RunningBarButton("Close", "xmark") { focus.dismissFinished() }.foregroundStyle(.secondary)
    }
}

/// A symbol with room around it for a finger, as tall as the bar it is in.
struct RunningBarButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, _ symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 38)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
