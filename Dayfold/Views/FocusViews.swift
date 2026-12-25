import SwiftUI

/// The Focus section of a task's inspector: start a session, or watch and control the one running.
struct FocusSection: View {
    @Environment(PlannerStore.self) private var store
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    let task: PlannerTask

    var body: some View {
        if let focus {
            Section("Focus") {
                if focus.isFocusing(on: task.id), let run = focus.run {
                    HStack(spacing: 12) {
                        ZStack {
                            ProgressRing(fraction: focus.progress, size: 34, lineWidth: 4)
                            Image(systemName: run.isPaused ? "pause.fill" : "timer")
                                .font(.caption)
                                .foregroundStyle(.tint)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(focus.clockText)
                                .font(.system(.title2, design: .rounded, weight: .semibold))
                                .monospacedDigit()
                                .contentTransition(.numericText(countsDown: true))
                            Text(run.isPaused ? "Paused" : "Focusing")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        FocusControls(focus: focus)
                            .formRowButton()
                    }
                    .accessibilityElement(children: .contain)
                } else {
                    HStack(spacing: 8) {
                        #if os(macOS)
                        Label("Start Focus", systemImage: "timer")
                        #else
                        Text("Start Focus").lineLimit(1).minimumScaleFactor(0.8)
                        #endif
                        Spacer(minLength: 4)
                        ForEach(FocusTimer.lengths, id: \.self) { minutes in
                            Button("\(minutes) min") { focus.start(task: task, minutes: minutes) }
                                .help("Focus on this task for \(minutes) minutes")
                                .formRowButton()
                        }
                    }
                    .disabled(task.isDone)
                }
                let total = store.focusMinutes(taskID: task.id)
                if total > 0 {
                    Text("\(DayText.duration(minutes: total)) of focus so far")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Pause or resume, and stop.
struct FocusControls: View {
    let focus: FocusTimer

    var body: some View {
        let isPaused = focus.run?.isPaused ?? false
        HStack(spacing: 6) {
            Button {
                if isPaused { focus.resume() } else { focus.pause() }
            } label: {
                Label(isPaused ? "Resume" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill")
                    .labelStyle(.iconOnly)
                    .frame(width: 16)
            }
            .help(isPaused ? "Resume" : "Pause")
            Button {
                focus.stop()
            } label: {
                Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly).frame(width: 16)
            }
            .help(focus.run?.kind == .rest ? "End the break" : "Stop. Time already spent is still recorded.")
        }
    }
}

/// The running countdown (or the session that has just ended) in the menu bar panel.
struct FocusCard: View {
    @Environment(PlannerStore.self) private var store
    @Environment(FocusTimer.self) private var focus: FocusTimer?

    var body: some View {
        if let focus {
            if let run = focus.run {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: run.kind == .rest ? "cup.and.saucer.fill" : "timer")
                            .foregroundStyle(.tint)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(run.kind == .rest ? "Break" : run.isPaused ? "Paused" : "Focusing")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(run.kind == .rest ? "Back in a few minutes" : run.title)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(focus.clockText)
                            .font(.system(.title3, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                        FocusControls(focus: focus)
                            .buttonStyle(.borderless)
                    }
                    ProgressView(value: focus.progress)
                        .progressViewStyle(.linear)
                        .tint(Color.appAccent)
                        .accessibilityLabel("Time gone")
                }
                .padding(10)
                .background(Color.appAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            } else if let session = focus.finished {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).frame(width: 20)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Session done · \(DayText.duration(minutes: session.minutes))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(session.title).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    HStack(spacing: 6) {
                        Button("\(FocusTimer.breakMinutes) min break") { focus.startBreak() }
                        if let task = store.task(session.taskID), !task.isDone {
                            Button("Go again") { focus.start(task: task, minutes: session.minutes) }
                        }
                        Spacer()
                        Button("Done") { focus.dismissFinished() }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.appAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
    }
}

/// A small countdown in the window's toolbar while a session runs. Click it to open the task.
struct FocusToolbarButton: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(FocusTimer.self) private var focus: FocusTimer?

    var body: some View {
        if let focus, let run = focus.run {
            Button {
                if let task = store.task(run.taskID) {
                    app.reveal(.task(task.id), in: store)
                }
            } label: {
                Label(focus.clockText, systemImage: run.kind == .rest ? "cup.and.saucer" : run.isPaused ? "pause.circle" : "timer")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
            }
            .help(run.kind == .rest ? "On a break" : "Focusing on “\(run.title)”. Click to open the task.")
        }
    }
}

/// "Start Focus" for a task's right-click menu.
struct FocusMenu: View {
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    let task: PlannerTask

    var body: some View {
        if let focus, !task.isDone {
            if focus.isFocusing(on: task.id) {
                Button("Stop Focus") { focus.stop() }
            } else {
                Menu("Start Focus") {
                    ForEach(FocusTimer.lengths, id: \.self) { minutes in
                        Button("\(minutes) Minutes") { focus.start(task: task, minutes: minutes) }
                    }
                }
            }
        }
    }
}
