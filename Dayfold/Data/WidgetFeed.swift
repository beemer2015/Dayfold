import Foundation
import Observation
import WidgetKit

extension WidgetSnapshot {
    /// Today as the planner has it: events on the day, tasks due or overdue, and the habit count.
    @MainActor
    static func make(from store: PlannerStore, now: Date = Date(), accent: String = AccentChoice.current.rawValue) -> WidgetSnapshot {
        let events = store.events(on: now).map { event in
            Event(
                id: event.id, title: event.title.isEmpty ? "Untitled" : event.title, start: event.start, end: event.end,
                isAllDay: event.isAllDay, colorHex: store.calendar(event.calendarID)?.colorHex ?? "#0E9C8F"
            )
        }
        let overdue = store.overdueTasks
        let tasks = (overdue + store.tasks(on: now)).map { task in
            Item(
                id: task.id, title: task.title, due: task.due, hasTime: task.hasTime,
                isOverdue: overdue.contains { $0.id == task.id }, isDone: task.isDone, isImportant: task.priority == .high,
                colorHex: store.folder(task.folderID)?.colorHex ?? "#0E9C8F"
            )
        }
        let habits = store.habits.map { habit in
            HabitItem(
                id: habit.id.uuidString, name: habit.name, symbol: habit.symbol, colorHex: habit.colorHex,
                isDone: habit.isDone(on: now), streak: habit.streak(asOf: now)
            )
        }
        // The week ahead's first few timed events, for when today's are all behind us.
        var later: [Event] = []
        for offset in 1...7 where later.count < 4 {
            for event in store.events(on: now.startOfDay.addingDays(offset)) where !event.isAllDay && later.count < 4 {
                guard !later.contains(where: { $0.id == event.id }) else { continue }
                later.append(Event(
                    id: event.id, title: event.title.isEmpty ? "Untitled" : event.title, start: event.start, end: event.end,
                    isAllDay: false, colorHex: store.calendar(event.calendarID)?.colorHex ?? "#0E9C8F"
                ))
            }
        }
        return WidgetSnapshot(
            day: now.startOfDay, events: events, tasks: tasks,
            habitsDone: store.habits.filter { $0.isDone(on: now) }.count, habitsTotal: store.habits.count, accent: accent,
            habits: habits, later: later
        )
    }
}

/// Keeps the widgets' snapshot file in step with the planner, and tells WidgetKit when it changed.
@MainActor
final class WidgetFeed {
    static let shared = WidgetFeed()

    private var store: PlannerStore?
    /// Where the snapshot goes. Demo runs write a separate file and leave the real widgets alone.
    private var fileURL = WidgetSnapshot.fileURL
    private var requestsURL = WidgetToggle.fileURL
    private var habitRequestsURL = WidgetHabitToggle.fileURL
    private var reloadsWidgets = true
    private var lastWritten: WidgetSnapshot?
    private var pending: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var folderWatch: DispatchSourceFileSystemObject?

    func start(store: PlannerStore, isDemo: Bool = false) {
        guard self.store == nil else { return }
        self.store = store
        if isDemo {
            fileURL = WidgetSnapshot.folder.appendingPathComponent("demo.json")
            requestsURL = WidgetSnapshot.folder.appendingPathComponent("demo-pending.json")
            habitRequestsURL = WidgetSnapshot.folder.appendingPathComponent("demo-pending-habits.json")
            reloadsWidgets = false
        }
        // A new day, or a change of accent colour, also changes what the widgets should show.
        for name in [NSNotification.Name.NSCalendarDayChanged, UserDefaults.didChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WidgetFeed.shared.schedule() }
            })
        }
        watch()
        watchFolder()
        schedule()
    }

    /// Notices when a widget leaves a request (a task ticked off there) in the shared folder.
    private func watchFolder() {
        let folder = WidgetSnapshot.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { WidgetFeed.shared.applyRequests() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        folderWatch = source
    }

    /// Carries out what was ticked off in a widget, then puts the widgets back in step with the planner.
    private func applyRequests() {
        guard let store else { return }
        var applied = false
        let habitRequests = WidgetHabitToggle.pending(at: habitRequestsURL)
        if !habitRequests.isEmpty {
            WidgetHabitToggle.clear(at: habitRequestsURL)
            Self.apply(habitRequests, to: store)
            applied = true
        }
        let requests = WidgetToggle.pending(at: requestsURL)
        // Tasks from Apple Reminders arrive a moment after launch; wait for them rather than lose the request.
        if !requests.isEmpty, !store.tasks.isEmpty {
            WidgetToggle.clear(at: requestsURL)
            Self.apply(requests, to: store)
            applied = true
        }
        guard applied else { return }
        lastWritten = nil
        schedule()
    }

    static func apply(_ requests: [WidgetHabitToggle], to store: PlannerStore) {
        for request in requests {
            guard let habit = store.habits.first(where: { $0.id.uuidString == request.habitID }),
                  habit.isDone(on: request.day) != request.isDone else { continue }
            store.toggleHabit(habit.id, on: request.day)
        }
    }

    static func apply(_ requests: [WidgetToggle], to store: PlannerStore) {
        for request in requests {
            guard let task = store.task(request.taskID), task.isDone != request.isDone else { continue }
            store.toggleTask(request.taskID, announce: false)
        }
    }

    /// Re-arms itself each time anything the snapshot is built from changes.
    private func watch() {
        guard let store else { return }
        withObservationTracking {
            _ = store.events
            _ = store.tasks
            _ = store.habits
            _ = store.calendars
            _ = store.folders
            _ = store.hiddenCalendarIDs
        } onChange: {
            Task { @MainActor in
                WidgetFeed.shared.schedule()
                WidgetFeed.shared.watch()
            }
        }
    }

    private func schedule() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            write()
        }
    }

    private func write() {
        guard let store else { return }
        applyRequests()
        let snapshot = WidgetSnapshot.make(from: store)
        guard snapshot != lastWritten else { return }
        do {
            try snapshot.write(to: fileURL)
            lastWritten = snapshot
            if reloadsWidgets { WidgetCenter.shared.reloadAllTimelines() }
        } catch {
            // Widgets are a convenience; the planner carries on without them.
        }
    }
}
