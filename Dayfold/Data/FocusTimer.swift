import Foundation
import Observation

/// A countdown for working on one task (or taking a break after it). The time left shows in the
/// menu bar, and each finished stretch of focus is recorded in the store for the weekly review.
@MainActor
@Observable
final class FocusTimer {
    enum Kind: String, Codable {
        case focus, rest
    }

    /// One countdown, running or paused.
    struct Run: Codable, Equatable {
        var kind: Kind
        var taskID: String?
        var title: String
        /// The planned length, in seconds.
        var length: TimeInterval
        var startedAt: Date
        /// When the countdown reaches zero. nil while paused.
        var endsAt: Date?
        /// What was left when it was paused. nil while running.
        var pausedRemaining: TimeInterval?

        var isPaused: Bool { endsAt == nil }

        func remaining(at now: Date) -> TimeInterval {
            max(0, pausedRemaining ?? endsAt.map { $0.timeIntervalSince(now) } ?? 0)
        }

        /// How much of the countdown has gone, from 0 to 1.
        func progress(at now: Date) -> Double {
            length > 0 ? min(1, max(0, 1 - remaining(at: now) / length)) : 1
        }
    }

    /// The session lengths offered, in minutes.
    nonisolated static let lengths = [25, 50]
    nonisolated static let breakMinutes = 5

    private(set) var run: Run?
    /// The focus session that has just ended, until a break is taken or it is dismissed.
    private(set) var finished: FocusSession?
    /// The current time, refreshed every second while a countdown is running. Views read the time
    /// left through it, so they redraw as it counts down.
    private(set) var now: Date

    @ObservationIgnored private let store: PlannerStore
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// Called when a countdown ends by itself, with a title and a line of detail. The app plays a
    /// sound and posts an alert; tests and demo runs leave it unset.
    @ObservationIgnored var onFinish: (@MainActor (_ title: String, _ detail: String) -> Void)?
    /// Called when a countdown starts, pauses, resumes or ends. The iPhone app uses it to book the
    /// alert for the end ahead of time, since iOS stops an app that is off the screen.
    @ObservationIgnored var onChange: (@MainActor (Run?) -> Void)?

    private static let defaultsKey = "focusRun"

    /// - Parameters:
    ///   - defaults: Where a running countdown is remembered across launches. nil keeps it in memory.
    ///   - clock: The current time; tests pass their own.
    init(store: PlannerStore, defaults: UserDefaults? = nil, clock: @escaping () -> Date = { Date() }) {
        self.store = store
        self.defaults = defaults
        self.clock = clock
        now = clock()
        if let data = defaults?.data(forKey: Self.defaultsKey), let saved = try? JSONDecoder().decode(Run.self, from: data) {
            run = saved
            // A countdown that ran out while Dayfold was closed still counts.
            if let endsAt = saved.endsAt, endsAt <= now { complete(announce: false) } else { startTicking() }
        }
    }

    var isActive: Bool { run != nil }
    var remaining: TimeInterval { run?.remaining(at: now) ?? 0 }
    var progress: Double { run?.progress(at: now) ?? 0 }

    /// The time left as the menu bar shows it: "24:59", or "1:05:00" beyond an hour.
    var clockText: String { Self.clockText(remaining) }

    static func clockText(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.up))
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    func isFocusing(on taskID: String) -> Bool { run?.kind == .focus && run?.taskID == taskID }

    // MARK: Controls

    /// Starts focusing on a task. Whatever was running is stopped first, and its time recorded.
    func start(task: PlannerTask, minutes: Int) {
        begin(Run(kind: .focus, taskID: task.id, title: task.title, length: Double(minutes) * 60, startedAt: clock()))
    }

    /// Starts a short break, typically offered when a focus session ends.
    func startBreak(minutes: Int = FocusTimer.breakMinutes) {
        begin(Run(kind: .rest, taskID: nil, title: "Break", length: Double(minutes) * 60, startedAt: clock()))
    }

    private func begin(_ new: Run) {
        if run != nil { stop(announce: false) }
        finished = nil
        now = clock()
        var new = new
        new.endsAt = now.addingTimeInterval(new.length)
        run = new
        save()
        startTicking()
    }

    func pause() {
        guard var current = run, !current.isPaused else { return }
        now = clock()
        current.pausedRemaining = current.remaining(at: now)
        current.endsAt = nil
        run = current
        ticker?.cancel()
        save()
    }

    func resume() {
        guard var current = run, let left = current.pausedRemaining else { return }
        now = clock()
        current.endsAt = now.addingTimeInterval(left)
        current.pausedRemaining = nil
        run = current
        save()
        startTicking()
    }

    /// Ends the countdown early. Focus of a minute or more is still recorded.
    func stop(announce: Bool = true) {
        guard let current = run else { return }
        now = clock()
        let spent = Int((current.length - current.remaining(at: now)) / 60)
        clear()
        guard current.kind == .focus, spent >= 1 else { return }
        store.logFocus(FocusSession(taskID: current.taskID, title: current.title, start: current.startedAt, minutes: spent))
        if announce {
            store.announce("Recorded \(DayText.duration(minutes: spent)) of focus on “\(current.title)”", symbol: "timer")
        }
    }

    /// Puts away the "session finished" note without starting anything.
    func dismissFinished() { finished = nil }

    /// Brings the clock up to date and ends the countdown if its time has come. The ticker calls this
    /// once a second; tests call it after moving their clock.
    func refresh() {
        now = clock()
        if let current = run, current.kind == .focus, let done = store.task(current.taskID)?.isDone, done {
            // The task was ticked off before the time ran out: the session ends there.
            return stop()
        }
        if let endsAt = run?.endsAt, endsAt <= now { complete(announce: true) }
    }

    // MARK: Internals

    private func complete(announce: Bool) {
        guard let current = run else { return }
        clear()
        switch current.kind {
        case .focus:
            let minutes = max(1, Int((current.length / 60).rounded()))
            let session = FocusSession(taskID: current.taskID, title: current.title, start: current.startedAt, minutes: minutes)
            store.logFocus(session)
            guard announce else { return }
            finished = session
            store.announce("Focus session done · \(DayText.duration(minutes: minutes)) on “\(current.title)”", symbol: "timer")
            onFinish?("Focus session done", "\(DayText.duration(minutes: minutes)) on “\(current.title)”. Time for a short break.")
        case .rest:
            guard announce else { return }
            store.announce("Break over", symbol: "cup.and.saucer")
            onFinish?("Break over", "Ready for the next one?")
        }
    }

    private func clear() {
        ticker?.cancel()
        ticker = nil
        run = nil
        save()
    }

    private func save() {
        onChange?(run)
        guard let defaults else { return }
        if let run, let data = try? JSONEncoder().encode(run) {
            defaults.set(data, forKey: Self.defaultsKey)
        } else {
            defaults.removeObject(forKey: Self.defaultsKey)
        }
    }

    private func startTicking() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                // Wake just after each whole second of the countdown, so the display never skips one.
                let left = self?.run?.endsAt?.timeIntervalSinceNow ?? 1
                let wait = max(0.05, left - left.rounded(.down) + 0.02)
                try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
                guard !Task.isCancelled, let self else { return }
                self.refresh()
            }
        }
    }
}
