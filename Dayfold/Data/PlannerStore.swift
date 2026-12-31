import EventKit
import Foundation
import Observation

/// Where events and tasks live: in Dayfold's own file, or in Apple Calendar and Reminders.
enum StorageMode: String, Codable {
    case local, apple
}

/// What Dayfold keeps itself about a reminder, since EventKit has no public field for it: its tags,
/// subtasks, time estimate and place in a project.
struct TaskMeta: Codable, Hashable {
    var tags: [String] = []
    var subtasks: [Subtask] = []
    var estimate: Int?
    /// Optional so older files still load.
    var place: ProjectPlace?
    /// The day the task was due when this was kept, as yyyy-MM-dd: the round its ticked steps belong to.
    /// Optional so older files still load.
    var dueDay: String?

    var isEmpty: Bool { tags.isEmpty && subtasks.isEmpty && estimate == nil && place == nil }
}

extension TaskMeta {
    /// nil for a task with nothing to keep.
    init?(_ task: PlannerTask) {
        self.init(tags: task.tags, subtasks: task.subtasks, estimate: task.estimate, place: task.place, dueDay: task.due?.dayKey)
        if isEmpty { return nil }
    }

    /// Whether a repeating reminder has come round again since this was kept: ticked off on the phone,
    /// say, where its steps are not known. One that was only moved by a day or two has not.
    func isFromEarlierRound(than task: PlannerTask) -> Bool {
        guard !task.isDone, let rule = task.repeatRule, let due = task.due, let day = dueDay.flatMap(Date.init(dayKey:)),
              let next = Recurrence.next(after: day, rule: rule, now: day) else { return false }
        return due >= next
    }
}

struct Collections: Codable {
    var events: [PlannerEvent] = []
    var tasks: [PlannerTask] = []
    var folders: [Folder] = []
    var calendars: [PlannerCalendar] = []

    static let defaultFolders = [
        Folder(id: "folder-inbox", name: "Inbox", colorHex: "#8D8D8D"),
        Folder(id: "folder-personal", name: "Personal", colorHex: "#0E9C8F"),
        Folder(id: "folder-work", name: "Work", colorHex: "#0091FF"),
    ]
    static let defaultCalendars = [
        PlannerCalendar(id: "cal-personal", name: "Personal", colorHex: "#0E9C8F"),
        PlannerCalendar(id: "cal-work", name: "Work", colorHex: "#0091FF"),
    ]
}

/// Everything Dayfold writes to disk.
struct SavedState: Codable {
    var mode: StorageMode?
    var local = Collections()
    var notes: [Note] = []
    var habits: [Habit] = []
    var taskMeta: [String: TaskMeta] = [:]
    /// Calendars switched off in the calendar legend. Optional so older files still load.
    var hiddenCalendarIDs: Set<String>?
    /// Finished focus sessions. Optional so older files still load.
    var focusSessions: [FocusSession]?
    /// Reusable sets of tasks. Optional so older files still load.
    var templates: [TaskTemplate]?
    /// Projects, in the order they were made. Optional so older files still load.
    var projects: [Project]?
}

/// A brief message shown at the bottom of the window, optionally with Undo.
struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var symbol: String
    var canUndo: Bool
    /// What its button says, for the few that offer something other than undoing.
    var action = "Undo"
}

@MainActor
@Observable
final class PlannerStore {
    enum Created {
        case task(String), event(String), note(UUID)
    }

    var events: [PlannerEvent] = []
    var tasks: [PlannerTask] = []
    var folders: [Folder] = []
    var calendars: [PlannerCalendar] = []
    var notes: [Note] = []
    var habits: [Habit] = []
    /// Finished focus sessions, oldest first.
    var focusSessions: [FocusSession] = []
    /// Reusable sets of tasks, in the order they were made.
    var templates: [TaskTemplate] = []
    /// Projects, in the order they were made (see `PlannerStore+Projects`).
    private(set) var projects: [Project] = []
    /// nil until the person has chosen where to keep their plans.
    var mode: StorageMode?
    var errorMessage: String?
    var isConnecting = false
    /// True from opening Dayfold until Reminders has answered for the first time: at once as a rule, after
    /// some seconds if the phone has to start it up. Until then a task that is missing may not be gone.
    var isAwaitingTasks = false
    var hiddenCalendarIDs: Set<String> = []
    var toast: Toast?

    @ObservationIgnored private var stash = Collections()
    @ObservationIgnored private var taskMeta: [String: TaskMeta] = [:]
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var appleSource: EventKitSource?
    @ObservationIgnored private var pendingState: SavedState?
    @ObservationIgnored private var saveWork: Task<Void, Never>?
    @ObservationIgnored private var reloadWork: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var loadedRange: DateInterval?
    @ObservationIgnored private var isObservingApple = false
    @ObservationIgnored private var undoAction: (() -> Void)?
    @ObservationIgnored private var recalledProjectID: UUID?

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Dayfold", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("planner.json")
    }

    /// - Parameters:
    ///   - fileURL: Where to load and save. Pass nil to keep everything in memory.
    ///   - seed: Starting content, used instead of whatever is on disk.
    init(fileURL: URL?, seed: SavedState? = nil) {
        self.fileURL = fileURL
        var state = seed ?? SavedState()
        var loadProblem: String?
        if seed == nil, let fileURL, let data = try? Data(contentsOf: fileURL) {
            do {
                state = try JSONDecoder().decode(SavedState.self, from: data)
            } catch {
                // Never overwrite a file we couldn't read: keep a copy beside it first.
                let backup = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("planner-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? data.write(to: backup)
                loadProblem = "Dayfold couldn't read its saved plans, so it started fresh. The old file was kept as \(backup.lastPathComponent)."
            }
        }
        if state.local.folders.isEmpty { state.local.folders = Collections.defaultFolders }
        if state.local.calendars.isEmpty { state.local.calendars = Collections.defaultCalendars }

        mode = state.mode
        notes = state.notes
        habits = state.habits
        focusSessions = state.focusSessions ?? []
        templates = state.templates ?? []
        projects = state.projects ?? []
        taskMeta = state.taskMeta
        hiddenCalendarIDs = state.hiddenCalendarIDs ?? []
        stash = state.local
        showLocal()
        errorMessage = loadProblem

        if fileURL != nil {
            for name in AppLifecycle.mayEnd {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.flush() }
                })
            }
        }

        if mode == .apple {
            if apple.hasAccess {
                startAppleSync()
            } else {
                errorMessage = "Dayfold can no longer read Apple Calendar and Reminders, so it's showing the plans stored on \(DeviceText.this). You can reconnect in Settings."
            }
        }
    }

    private var apple: EventKitSource {
        if let appleSource { return appleSource }
        let source = EventKitSource()
        appleSource = source
        return source
    }

    private var isApple: Bool { mode == .apple && appleSource?.hasAccess == true }

    // MARK: Storage mode

    /// Asks for Calendar and Reminders access and, if granted, switches to showing Apple's data.
    @discardableResult
    func connectApple() async -> Bool {
        isConnecting = true
        defer { isConnecting = false }
        let wasShowingLocal = !isApple
        guard await apple.requestAccess() else {
            errorMessage = "Dayfold wasn't given access. You can allow it in \(DeviceText.settingsApp) › Privacy & Security, under Calendars and Reminders."
            return false
        }
        if wasShowingLocal { syncStash() }
        mode = .apple
        startAppleSync()
        persist()
        return true
    }

    func useLocal() {
        reloadWork?.cancel()
        mode = .local
        showLocal()
        persist()
    }

    /// Replaces the plans stored on this Mac with the sample set.
    func loadSampleData() {
        let sample = SampleData.make()
        stash = sample.local
        notes = sample.notes
        habits = sample.habits
        focusSessions = sample.focusSessions ?? []
        templates = sample.templates ?? []
        projects = sample.projects ?? []
        mode = .local
        showLocal()
        persist()
    }

    /// Waits until Apple's plans are in, for an action that may have opened Dayfold just to run.
    /// False if they did not come in time.
    func finishLoading(within seconds: Double = 20) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while isAwaitingTasks, Date() < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return !isAwaitingTasks
    }

    private func showLocal() {
        isAwaitingTasks = false
        let range = loadedRange ?? Self.window(around: Date())
        loadedRange = range
        events = Recurrence.expand(stash.events, in: range)
        tasks = stash.tasks
        folders = stash.folders
        calendars = stash.calendars
    }

    /// Copies what is on screen into the set stored on this Mac. Events are left out: the stored set
    /// keeps each repeating event once, while `events` holds a copy per occurrence, so the event
    /// methods below write to the stored set themselves.
    private func syncStash() {
        stash = Collections(events: stash.events, tasks: tasks, folders: folders, calendars: calendars)
    }

    private func startAppleSync() {
        if !isObservingApple {
            isObservingApple = true
            let token = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged, object: apple.store, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleAppleReload() }
            }
            observers.append(token)
            // Coming back to Dayfold reads everything again, so nothing changed on the phone in the
            // meantime is missed, and asks accounts that do not push (Google, Exchange) for news.
            let active = NotificationCenter.default.addObserver(
                forName: AppLifecycle.didBecomeActive, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isApple else { return }
                    self.apple.store.refreshSourcesIfNecessary()
                    self.scheduleAppleReload()
                }
            }
            observers.append(active)
        }
        isAwaitingTasks = true
        scheduleAppleReload(delay: 0)
    }

    private func scheduleAppleReload(delay milliseconds: Int = 300) {
        reloadWork?.cancel()
        reloadWork = Task { [weak self] in
            if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
            guard !Task.isCancelled else { return }
            await self?.loadApple()
        }
    }

    private func loadApple() async {
        guard isApple else { return }
        let range = loadedRange ?? Self.window(around: Date())
        loadedRange = range
        calendars = apple.calendars()
        folders = apple.folders()
        events = apple.events(in: range)
        var loaded = await apple.tasks(keeping: projectTaskIDs)
        // Cancelled means a newer load is on its way, but the first answer is still better than none.
        guard isApple, !Task.isCancelled || isAwaitingTasks else { return }
        for index in loaded.indices {
            if let meta = taskMeta[loaded[index].id] {
                loaded[index].tags = meta.tags
                loaded[index].subtasks = meta.subtasks
                loaded[index].estimate = meta.estimate
                loaded[index].place = meta.place
                if meta.isFromEarlierRound(than: loaded[index]) { loaded[index].startAfresh() }
            }
        }
        if tasks != loaded { tasks = loaded }
        if isAwaitingTasks { isAwaitingTasks = false }
        #if os(macOS)
        await addMissingReminderAlertsOnce()
        #endif
    }

    #if os(macOS)
    /// Reminders given a time in Dayfold before it wrote alerts have none, so they never spoke up on
    /// the phone. The first time they are loaded, each one still ahead is given its alert. Once only,
    /// and only for the person's real plans. Not on an iPhone or iPad: no Dayfold there ever left an
    /// alert out, so one that is missing was taken off on purpose or belongs to another app.
    private func addMissingReminderAlertsOnce() async {
        let defaults = UserDefaults.standard
        guard fileURL != nil, !defaults.bool(forKey: EventKitSource.backfillKey) else { return }
        defaults.set(true, forKey: EventKitSource.backfillKey)
        let count = await apple.addMissingAlerts()
        guard count > 0 else { return }
        announce(
            count == 1 ? "Added an alert to 1 reminder that had a time but no alert" : "Added alerts to \(count) reminders that had a time but no alert",
            symbol: "bell.badge"
        )
    }
    #endif

    /// Widens the loaded event window when the calendar moves near its edge.
    func ensureEventsLoaded(around date: Date) {
        guard let range = loadedRange else { return }
        guard date < range.start.addingDays(45) || date > range.end.addingDays(-45) else { return }
        let wanted = Self.window(around: date)
        let merged = DateInterval(start: min(range.start, wanted.start), end: max(range.end, wanted.end))
        loadedRange = merged
        events = isApple ? apple.events(in: merged) : Recurrence.expand(stash.events, in: merged)
    }

    private static func window(around date: Date) -> DateInterval {
        DateInterval(start: date.startOfDay.addingDays(-90), end: date.startOfDay.addingDays(270))
    }

    // MARK: Lookups

    func task(_ id: String?) -> PlannerTask? { tasks.first { $0.id == id } }
    func event(_ id: String?) -> PlannerEvent? { events.first { $0.id == id } }
    func folder(_ id: String?) -> Folder? { folders.first { $0.id == id } }
    func calendar(_ id: String?) -> PlannerCalendar? { calendars.first { $0.id == id } }

    var defaultFolderID: String {
        if isApple, let id = apple.defaultFolderID, folder(id) != nil { return id }
        return folders.first?.id ?? ""
    }

    var defaultCalendarID: String {
        if isApple, let id = apple.defaultCalendarID, calendar(id)?.isWritable == true { return id }
        return calendars.first(where: \.isWritable)?.id ?? calendars.first?.id ?? ""
    }

    /// Events that touch the given day: all-day ones first, then by start time.
    func events(on day: Date) -> [PlannerEvent] {
        let start = day.startOfDay
        let end = start.addingDays(1)
        return events
            .filter { $0.start < end && $0.end > start && !hiddenCalendarIDs.contains($0.calendarID) }
            .sorted { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                return a.start != b.start ? a.start < b.start : a.title < b.title
            }
    }

    /// Tasks due on the given day, open ones first.
    func tasks(on day: Date) -> [PlannerTask] {
        TaskGrouping.sorted(tasks.filter { $0.due?.isSameDay(as: day) ?? false })
    }

    var overdueTasks: [PlannerTask] {
        let today = Date().startOfDay
        return TaskGrouping.sorted(tasks.filter { !$0.isDone && ($0.due ?? .distantFuture) < today })
    }

    func openTaskCount(folderID: String) -> Int {
        tasks.filter { !$0.isDone && $0.folderID == folderID }.count
    }

    /// Tags on open tasks, most used first.
    var taskTags: [String] {
        var counts: [String: Int] = [:]
        for task in tasks where !task.isDone {
            for tag in task.tags { counts[tag, default: 0] += 1 }
        }
        return counts.keys.sorted { a, b in
            counts[a] != counts[b] ? counts[a]! > counts[b]! : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }

    func toggleCalendarVisibility(_ id: String) {
        if hiddenCalendarIDs.contains(id) { hiddenCalendarIDs.remove(id) } else { hiddenCalendarIDs.insert(id) }
        persist()
    }

    // MARK: Toasts and undo

    func announce(_ message: String, symbol: String, undo: (() -> Void)? = nil) {
        undoAction = undo
        toast = Toast(message: message, symbol: symbol, canUndo: undo != nil)
    }

    /// A message whose button does something else than undo, such as opening what was made.
    func announce(_ message: String, symbol: String, action: String, perform: @escaping () -> Void) {
        undoAction = perform
        toast = Toast(message: message, symbol: symbol, canUndo: true, action: action)
    }

    func undoLast() {
        let action = undoAction
        undoAction = nil
        toast = nil
        action?()
    }

    func dismissToast(_ id: UUID) {
        guard toast?.id == id else { return }
        toast = nil
        undoAction = nil
    }

    // MARK: Tasks

    /// - Parameter before: For a tick that is taken back in Apple Reminders, what the reminder was like.
    @discardableResult
    func saveTask(_ task: PlannerTask, puttingBack before: EventKitSource.BeforeTick? = nil) -> PlannerTask? {
        var task = task
        // Without a day to finish on, or coming round again and again, it has no first day of its own.
        if task.due == nil || task.repeatRule != nil { task.place?.start = nil }
        var saved = task
        if isApple {
            do {
                saved = try apple.save(task, puttingBack: before)
                taskMeta[task.id] = nil
                taskMeta[saved.id] = TaskMeta(saved)
            } catch {
                report(error)
                return nil
            }
        }
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = saved
        } else {
            tasks.append(saved)
        }
        if saved.id != task.id { followRename(from: task.id, to: saved.id) }
        persist()
        return saved
    }

    /// Ticks a task off, or opens it again.
    func toggleTask(_ id: String, announce shouldAnnounce: Bool = true) {
        guard var task = task(id) else { return }
        if task.isDone {
            task.isDone = false
            task.completedAt = nil
            saveTask(task)
        } else if let completion = completeTask(id), shouldAnnounce {
            announce(completion.message, symbol: "checkmark.circle.fill", undo: completion.undo)
        }
    }

    /// What to say about a task that was ticked off, and what takes the tick back.
    struct Completion {
        let message: String
        let undo: () -> Void
    }

    /// Ticks a task off. Nil if it is gone, already done or could not be saved.
    func completeTask(_ id: String) -> Completion? {
        guard let original = task(id), !original.isDone else { return nil }
        let time = Date()
        var task = original
        task.isDone = true
        task.completedAt = time
        // A repeating task comes round again: the ticked one stays as a record of the day it was done,
        // and a fresh copy takes its place. (Apple Reminders does this itself for its own reminders.)
        var next: PlannerTask?
        if !isApple, let rule = task.repeatRule, let due = task.due,
           let date = Recurrence.next(after: due, rule: rule) {
            var copy = original
            copy.id = UUID().uuidString
            copy.due = date
            copy.startAfresh()
            // In a project the fresh one carries on; the records would only pile up there.
            task.place = nil
            next = copy
            task.repeatRule = nil
        }
        // In Reminders it is the same reminder that comes round again.
        let before = isApple && task.repeatRule != nil ? apple.beforeTick(of: original) : nil
        guard let saved = saveTask(task) else { return nil }
        if let next { saveTask(next) }
        let nextDue = next?.due ?? (saved.isDone ? nil : saved.due)
        let message = "Completed “\(saved.title)”" + (nextDue.map { " · next \(DayText.inSentence($0))" } ?? "")
        return Completion(message: message) { [weak self] in
            guard let self else { return }
            if let next { self.tasks.removeAll { $0.id == next.id } }
            var restored = original
            restored.id = saved.id
            guard self.saveTask(restored, puttingBack: before) != nil else { return }
            if !saved.isDone { self.deleteFinishedCopy(of: original, tickedAt: time) }
        }
    }

    /// Reminders leaves a finished copy behind each time a repeating one is ticked off. Taking the tick
    /// back takes that copy away too.
    private func deleteFinishedCopy(of task: PlannerTask, tickedAt time: Date) {
        guard isApple else { return }
        if let shown = EventKitSource.finishedCopy(of: task, tickedAt: time, among: tasks) {
            tasks.removeAll { $0.id == shown.id }
        }
        Task { [weak self] in
            do {
                try await self?.apple.deleteFinishedCopy(of: task, tickedAt: time)
            } catch {
                self?.report(error)
            }
        }
    }

    /// The ticked-off records a repeating task has left behind. Each time one is ticked, the ticked
    /// one stays as a record of that day (without its repeat) and a fresh one takes its place, here
    /// and in Apple Reminders alike. Nothing links them but the name and the list they share.
    ///
    /// For a record itself, these are its fellow records, but only once the task they came from is
    /// gone (deleted here earlier, or on the phone, where finished reminders are hidden and so get
    /// left behind). While that task is still around, deleting one record removes just that one.
    func tickedCopies(of task: PlannerTask) -> [PlannerTask] {
        func isAlike(_ other: PlannerTask) -> Bool {
            other.id != task.id && other.folderID == task.folderID && other.title == task.title
        }
        if task.repeatRule == nil {
            guard task.isDone, !tasks.contains(where: { isAlike($0) && !$0.isDone }) else { return [] }
        }
        return tasks.filter { isAlike($0) && $0.isDone && $0.repeatRule == nil }
    }

    /// - Parameter includingCopies: Deleting a repeating task also deletes its ticked-off records,
    ///   so nothing of it is left behind. One Undo brings them all back.
    func deleteTask(_ id: String, includingCopies: Bool = true) {
        guard let task = task(id) else { return }
        let copies = includingCopies ? tickedCopies(of: task) : []
        var removed: [PlannerTask] = []
        for item in [task] + copies {
            if isApple {
                do {
                    try apple.delete(item)
                } catch {
                    report(error)
                    // Without the task itself gone there is nothing to report; a copy that would
                    // not go is left where it is.
                    if item.id == task.id { return }
                    continue
                }
                taskMeta[item.id] = nil
            }
            removed.append(item)
        }
        let ids = Set(removed.map(\.id))
        tasks.removeAll { ids.contains($0.id) }
        persist()
        let extra = removed.count - 1
        let message = switch extra {
        case 0: "Deleted “\(task.title)”"
        case _ where task.repeatRule == nil: "Deleted \(extra + 1) ticked-off copies of “\(task.title)”"
        case 1: "Deleted “\(task.title)” and its ticked-off copy"
        default: "Deleted “\(task.title)” and its \(extra) ticked-off copies"
        }
        announce(message, symbol: "trash") { [weak self] in
            removed.forEach { self?.saveTask($0) }
        }
    }

    // MARK: Events

    /// A new, unsaved event starting at `start` (or the next half hour).
    func draftEvent(start: Date? = nil, minutes: Int = 60) -> PlannerEvent {
        let begin = start ?? Self.nextHalfHour()
        return PlannerEvent(title: "", start: begin, end: begin.addingMinutes(minutes), calendarID: defaultCalendarID)
    }

    /// - Parameter scope: For a repeating event, whether the change is for this occurrence alone or for
    ///   it and every later one. Choosing a different repeat rule always applies from this occurrence on.
    @discardableResult
    func saveEvent(_ event: PlannerEvent, scope: EventScope = .thisOnly) -> PlannerEvent? {
        var saved = event
        if saved.isAllDay {
            saved.start = saved.start.startOfDay
            saved.end = max(saved.end.startOfDay, saved.start).addingTimeInterval(86_399)
        } else if saved.end <= saved.start {
            saved.end = saved.start.addingMinutes(15)
        }
        if isApple {
            do { saved = try apple.save(saved, scope: scope) } catch {
                report(error)
                return nil
            }
            if let index = events.firstIndex(where: { $0.id == event.id }) {
                events[index] = saved
            } else {
                events.append(saved)
            }
            // The other occurrences of a repeating event arrive with the reload.
            if saved.isRepeating || event.isRepeating { scheduleAppleReload() }
        } else {
            saved = saveLocal(saved, scope: scope)
        }
        persist()
        return saved
    }

    func deleteEvent(_ id: String, scope: EventScope = .thisOnly) {
        guard let event = event(id) else { return }
        let message = event.isRepeating && scope == .future
            ? "Deleted “\(event.title)” and its later repeats" : "Deleted “\(event.title)”"
        if isApple {
            do { try apple.delete(event, scope: scope) } catch { return report(error) }
            events.removeAll { $0.id == id }
            if event.isRepeating, scope == .future { scheduleAppleReload() }
            persist()
            announce(message, symbol: "trash") { [weak self] in
                var restored = event
                restored.sourceID = nil
                restored.occurrenceStart = nil
                // Putting back one occurrence must not start a second series beside the first.
                if scope == .thisOnly { restored.repeatRule = nil }
                self?.saveEvent(restored)
            }
            return
        }

        // On this Mac: what is stored is either this very event, or the series it is an occurrence of.
        let storedID = seriesIndex(of: event).map { stash.events[$0].id } ?? id
        guard let before = stash.events.first(where: { $0.id == storedID }) else { return }
        if let index = seriesIndex(of: event), let occurrence = event.occurrenceStart {
            if scope == .thisOnly {
                stash.events[index].skipped = (before.skipped ?? []) + [occurrence]
            } else if abs(before.start.timeIntervalSince(occurrence)) < 1 {
                stash.events.remove(at: index)
            } else {
                stash.events[index].repeatUntil = occurrence.addingTimeInterval(-1)
            }
        } else {
            stash.events.removeAll { $0.id == id }
        }
        refreshLocalEvents()
        persist()
        announce(message, symbol: "trash") { [weak self] in
            guard let self else { return }
            if let index = self.stash.events.firstIndex(where: { $0.id == before.id }) {
                self.stash.events[index] = before
            } else {
                self.stash.events.append(before)
            }
            self.refreshLocalEvents()
            self.persist()
        }
    }

    /// Where the series a shown occurrence belongs to sits in the stored set (This Mac only).
    private func seriesIndex(of event: PlannerEvent) -> Int? {
        guard let seriesID = event.sourceID, event.occurrenceStart != nil else { return nil }
        return stash.events.firstIndex { $0.id == seriesID && $0.isRepeating }
    }

    /// Writes an event to the set stored on this Mac and returns it as it is now shown.
    private func saveLocal(_ event: PlannerEvent, scope: EventScope) -> PlannerEvent {
        var stored = event
        stored.sourceID = nil
        stored.occurrenceStart = nil
        stored.skipped = nil
        stored.repeatUntil = nil

        if let index = seriesIndex(of: event), let occurrence = event.occurrenceStart {
            let series = stash.events[index]
            let isFirst = abs(series.start.timeIntervalSince(occurrence)) < 1
            if scope == .future || event.repeatRule != series.repeatRule {
                if isFirst {
                    // From the first occurrence on is the whole series: change it in place.
                    stored.id = series.id
                    if stored.isRepeating {
                        stored.repeatUntil = series.repeatUntil
                        stored.skipped = series.skipped
                    }
                    stash.events[index] = stored
                } else {
                    // The series ends just before this occurrence and a new one carries on from it.
                    stash.events[index].repeatUntil = occurrence.addingTimeInterval(-1)
                    stored.id = UUID().uuidString
                    if stored.isRepeating {
                        stored.repeatUntil = series.repeatUntil
                        stored.skipped = series.skipped?.filter { $0 > occurrence }
                    }
                    stash.events.append(stored)
                }
            } else {
                // Saving without a change must not pull the occurrence out of its series.
                if self.event(event.id) == event { return event }
                // Just this one: it leaves the series and becomes an event of its own.
                stash.events[index].skipped = (series.skipped ?? []) + [occurrence]
                stored.id = UUID().uuidString
                stored.repeatRule = nil
                stash.events.append(stored)
            }
        } else if let index = stash.events.firstIndex(where: { $0.id == stored.id }) {
            if stored.isRepeating {
                stored.repeatUntil = stash.events[index].repeatUntil
                stored.skipped = stash.events[index].skipped
            }
            stash.events[index] = stored
        } else {
            stash.events.append(stored)
        }

        // Make sure the window of occurrences on show reaches the event that was just saved.
        if let range = loadedRange, !range.contains(stored.start) {
            let wanted = Self.window(around: stored.start)
            loadedRange = DateInterval(start: min(range.start, wanted.start), end: max(range.end, wanted.end))
        }
        refreshLocalEvents()
        guard stored.isRepeating else { return stored }
        let shownID = Recurrence.occurrenceID(series: stored.id, start: stored.start)
        return events.first { $0.id == shownID } ?? stored
    }

    private func refreshLocalEvents() {
        events = Recurrence.expand(stash.events, in: loadedRange ?? Self.window(around: Date()))
    }

    /// Moves a dragged item ("task:<id>" or "event:<id>") to another day, keeping its time of day.
    func move(payload: String, to day: Date) {
        if payload.hasPrefix("task:"), var task = task(String(payload.dropFirst(5))) {
            task.move(to: day)
            saveTask(task)
        } else if payload.hasPrefix("event:"), var event = event(String(payload.dropFirst(6))) {
            let length = event.end.timeIntervalSince(event.start)
            event.start = event.start.movedToDay(day)
            event.end = event.start.addingTimeInterval(length)
            saveEvent(event)
        }
    }

    /// Puts a dragged item at an exact time: a task becomes due then, an event starts then.
    func schedule(payload: String, at date: Date) {
        if payload.hasPrefix("task:"), var task = task(String(payload.dropFirst(5))) {
            task.shiftStart(forDueOn: date)
            task.due = date
            task.hasTime = true
            saveTask(task)
        } else if payload.hasPrefix("event:"), var event = event(String(payload.dropFirst(6))) {
            let length = event.isAllDay ? 3600 : event.end.timeIntervalSince(event.start)
            event.isAllDay = false
            event.start = date
            event.end = date.addingTimeInterval(length)
            saveEvent(event)
        }
    }

    /// Puts a dragged task on a day with no particular time.
    func unschedule(payload: String, on day: Date) {
        guard payload.hasPrefix("task:"), var task = task(String(payload.dropFirst(5))) else { return }
        task.shiftStart(forDueOn: day)
        task.due = day.startOfDay
        task.hasTime = false
        saveTask(task)
    }

    private static func nextHalfHour(after date: Date = Date()) -> Date {
        let minutes = date.minutesIntoDay
        return date.startOfDay.addingMinutes((minutes / 30 + 1) * 30)
    }

    // MARK: Quick add

    /// Creates whatever a parsed line describes. A tag that names a folder or calendar files the item there.
    /// - Parameter place: Where a task goes in a project.
    @discardableResult
    func add(_ entry: ParsedEntry, folderID: String? = nil, place: ProjectPlace? = nil) -> Created? {
        let title = entry.title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        func matches(_ name: String) -> Bool {
            entry.tags.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }

        switch entry.kind {
        case .event:
            let start = entry.start() ?? Self.nextHalfHour()
            var event = draftEvent(start: start, minutes: entry.duration ?? 60)
            event.title = title
            if entry.minutes == nil {
                event.isAllDay = true
                event.start = start.startOfDay
                event.end = event.start.addingTimeInterval(86_399)
            }
            if let match = calendars.first(where: { $0.isWritable && matches($0.name) }) { event.calendarID = match.id }
            event.repeatRule = entry.repeatRule
            return saveEvent(event).map { Created.event($0.id) }

        case .task:
            let matched = folders.first { matches($0.name) }
            var task = PlannerTask(title: title, folderID: folderID ?? matched?.id ?? defaultFolderID)
            task.due = entry.start()
            task.hasTime = entry.day != nil && entry.minutes != nil
            if task.hasTime { task.alertBefore = entry.alertBefore }
            if let rule = entry.repeatRule {
                // Something that repeats needs a day to repeat from.
                task.repeatRule = rule
                if task.due == nil { task.due = Date().startOfDay }
            }
            task.priority = entry.priority
            // "for 45 min" on a task says how long it should take.
            task.estimate = entry.duration
            task.tags = entry.tags.filter { $0.caseInsensitiveCompare(matched?.name ?? "") != .orderedSame }
            task.place = place
            return saveTask(task).map { Created.task($0.id) }

        case .note:
            let note = Note(title: title, tags: entry.tags)
            notes.insert(note, at: 0)
            persist()
            return .note(note.id)
        }
    }

    // MARK: Folders

    @discardableResult
    func addFolder(name: String, colorHex: String) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var folder = Folder(name: trimmed, colorHex: colorHex)
        if isApple {
            do { folder = try apple.createFolder(name: trimmed, colorHex: colorHex) } catch {
                report(error)
                return nil
            }
        }
        if !folders.contains(where: { $0.id == folder.id }) { folders.append(folder) }
        persist()
        return folder
    }

    // MARK: Notes

    @discardableResult
    func addNote(title: String = "Untitled note") -> Note {
        let note = Note(title: title)
        notes.insert(note, at: 0)
        persist()
        return note
    }

    func saveNote(_ note: Note) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var updated = note
        // Recordings belong to the store (PlannerStore+Recordings); an editor's draft may hold a stale copy.
        updated.recordings = notes[index].recordings
        updated.updatedAt = notes[index].updatedAt
        guard notes[index] != updated else { return }
        updated.updatedAt = Date()
        notes[index] = updated
        persist()
    }

    /// Changes a stored note in place and saves it. Use this for fields an editor's draft doesn't own.
    func updateNote(_ id: UUID, touch: Bool = true, _ change: (inout Note) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes[index]
        change(&note)
        guard note != notes[index] else { return }
        if touch { note.updatedAt = Date() }
        notes[index] = note
        persist()
    }

    func deleteNote(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes.remove(at: index)
        persist()
        announce("Deleted “\(note.title)”", symbol: "trash") { [weak self] in
            guard let self else { return }
            self.notes.insert(note, at: min(index, self.notes.count))
            self.persist()
        }
    }

    #if os(macOS)
    /// Copies one note in from Apple Notes. Returns nil if that note was imported before.
    @discardableResult
    func importAppleNote(_ summary: AppleNoteSummary, html: String) -> Note? {
        guard !notes.contains(where: { $0.importedFrom == summary.id }) else { return nil }
        var note = Note(title: summary.title)
        note.setRich(NotesHTML.document(from: html, droppingTitle: summary.title))
        note.importedFrom = summary.id
        if let modified = summary.modified {
            note.createdAt = modified
            note.updatedAt = modified
        }
        notes.append(note)
        persist()
        return note
    }
    #endif

    /// Identifiers of the Apple Notes that have already been copied in.
    var importedAppleNoteIDs: Set<String> { Set(notes.compactMap(\.importedFrom)) }

    // MARK: Backup

    /// Everything Dayfold stores itself, as it would be written to disk.
    var savedState: SavedState {
        if !isApple { syncStash() }
        return SavedState(
            mode: mode, local: stash, notes: notes, habits: habits, taskMeta: taskMeta,
            hiddenCalendarIDs: hiddenCalendarIDs, focusSessions: focusSessions, templates: templates, projects: projects
        )
    }

    /// Replaces what is stored on this Mac with the contents of a backup. Where events and tasks live
    /// (this Mac, or Apple Calendar and Reminders) stays as it is, and Apple's data is never touched.
    func restore(_ state: SavedState) {
        // Keep a copy of what is about to be replaced, beside the planner file.
        if let fileURL {
            flush()
            let copy = fileURL.deletingLastPathComponent()
                .appendingPathComponent("planner-before-restore-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: copy)
        }
        stash = state.local
        if stash.folders.isEmpty { stash.folders = Collections.defaultFolders }
        if stash.calendars.isEmpty { stash.calendars = Collections.defaultCalendars }
        notes = state.notes
        habits = state.habits
        // A backup made before focus sessions existed says nothing about them, so those here are kept.
        if let sessions = state.focusSessions { focusSessions = sessions }
        if let saved = state.templates { templates = saved }
        if let saved = state.projects { projects = saved }
        taskMeta.merge(state.taskMeta) { _, restored in restored }
        if isApple {
            scheduleAppleReload()
        } else {
            showLocal()
        }
        // `persist` copies what is on screen into the stash when showing local plans, which is now the restored set.
        persist()
    }

    // MARK: Habits

    func addHabit(name: String, symbol: String, colorHex: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        habits.append(Habit(name: trimmed, symbol: symbol, colorHex: colorHex))
        persist()
    }

    func toggleHabit(_ id: UUID, on day: Date = Date()) {
        guard let index = habits.firstIndex(where: { $0.id == id }) else { return }
        let key = day.dayKey
        if habits[index].completions.contains(key) {
            habits[index].completions.remove(key)
        } else {
            habits[index].completions.insert(key)
        }
        persist()
    }

    func deleteHabit(_ id: UUID) {
        habits.removeAll { $0.id == id }
        persist()
    }

    // MARK: Templates

    func template(_ id: UUID?) -> TaskTemplate? { templates.first { $0.id == id } }

    /// Adds a template, or replaces the one with the same identifier.
    func saveTemplate(_ template: TaskTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        persist()
    }

    func deleteTemplate(_ id: UUID) {
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        let removed = templates.remove(at: index)
        persist()
        announce("Deleted the template “\(removed.name)”", symbol: "trash") { [weak self] in
            guard let self else { return }
            self.templates.insert(removed, at: min(index, self.templates.count))
            self.persist()
        }
    }

    /// Keeps these tasks as a template, under a name no other template has.
    @discardableResult
    func saveAsTemplate(_ source: [PlannerTask], name: String) -> TaskTemplate? {
        guard !source.isEmpty else { return nil }
        let base = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled template" : name.trimmingCharacters(in: .whitespaces)
        var unique = base
        var count = 2
        while templates.contains(where: { $0.name.caseInsensitiveCompare(unique) == .orderedSame }) {
            unique = "\(base) \(count)"
            count += 1
        }
        let template = TaskTemplate.from(source, name: unique)
        templates.append(template)
        persist()
        announce("Saved the template “\(unique)”", symbol: "square.on.square") { [weak self] in
            self?.templates.removeAll { $0.id == template.id }
            self?.persist()
        }
        return template
    }

    /// Makes a template's tasks in a folder. One Undo takes them all away again.
    @discardableResult
    func useTemplate(_ id: UUID, folderID: String? = nil, due: Date? = nil) -> [String] {
        guard let template = template(id) else { return [] }
        let target = folder(folderID) ?? folder(defaultFolderID)
        let created = template.tasks(folderID: target?.id ?? defaultFolderID, due: due).compactMap { saveTask($0)?.id }
        guard !created.isEmpty else { return [] }
        let count = "\(created.count) \(created.count == 1 ? "task" : "tasks")"
        let place = target.map { " to \($0.name)" } ?? ""
        announce("Added \(count) from “\(template.name)”\(place)", symbol: "square.on.square") { [weak self] in
            guard let self else { return }
            for taskID in created {
                guard let task = self.task(taskID) else { continue }
                if self.isApple {
                    do { try self.apple.delete(task) } catch { self.report(error); continue }
                    self.taskMeta[taskID] = nil
                }
                self.tasks.removeAll { $0.id == taskID }
            }
            self.persist()
        }
        return created
    }

    // MARK: Projects
    // What touches the saved state; the rest is in PlannerStore+Projects.

    /// Changes the list of projects and saves it.
    func updateProjects(_ change: (inout [Project]) -> Void) {
        change(&projects)
        persist()
    }

    /// Where each task stands in the project, by task. With Apple Reminders that takes in finished ones
    /// from too long ago to be loaded.
    func places(in projectID: UUID) -> [String: ProjectPlace] {
        var places = taskMeta.compactMapValues(\.place)
        for task in tasks { places[task.id] = task.place }
        return places.filter { $0.value.projectID == projectID }
    }

    /// Puts tasks in a project, moves them within it or, with nil, takes them out. Dayfold keeps this
    /// itself, so nothing is written to Reminders.
    func setPlaces(_ places: [String: ProjectPlace?]) {
        for (id, place) in places {
            let index = tasks.firstIndex { $0.id == id }
            if let index { tasks[index].place = place }
            if isApple, let index {
                // Everything at once: the reminder may have come round again since its details were kept.
                taskMeta[id] = TaskMeta(tasks[index])
            } else if isApple || taskMeta[id] != nil {
                // Not loaded, such as one finished long ago.
                var meta = taskMeta[id] ?? TaskMeta()
                meta.place = place
                taskMeta[id] = meta.isEmpty ? nil : meta
            }
        }
        persist()
    }

    /// The reminders that belong to a project, for loading them however long ago they were finished. Of
    /// the projects put away, only the one being looked at again counts.
    private var projectTaskIDs: Set<String> {
        let shown = Set(projects.filter { $0.finishedAt == nil || $0.id == recalledProjectID }.map(\.id))
        return Set(taskMeta.filter { $0.value.place.map { shown.contains($0.projectID) } == true }.keys)
    }

    /// Call this when a project that was put away is opened again, to load all of its tasks.
    func recall(_ project: Project) {
        guard isApple, project.finishedAt != nil, recalledProjectID != project.id else { return }
        recalledProjectID = project.id
        scheduleAppleReload(delay: 0)
    }

    /// A reminder made anew, as when a delete is undone, comes back under another identifier. The tasks
    /// that wait for it follow.
    private func followRename(from old: String, to new: String) {
        for index in tasks.indices where tasks[index].place?.after == old { tasks[index].place?.after = new }
        for id in taskMeta.keys where taskMeta[id]?.place?.after == old { taskMeta[id]?.place?.after = new }
    }

    // MARK: Focus

    /// Records a finished (or cut short) focus session.
    func logFocus(_ session: FocusSession) {
        guard session.minutes > 0 else { return }
        focusSessions.append(session)
        persist()
    }

    /// Minutes of focus recorded against a task.
    func focusMinutes(taskID: String) -> Int {
        focusSessions.reduce(0) { $0 + ($1.taskID == taskID ? $1.minutes : 0) }
    }

    // MARK: Persistence

    private func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }

    private func persist() {
        guard fileURL != nil else { return }
        if !isApple { syncStash() }
        pendingState = SavedState(
            mode: mode, local: stash, notes: notes, habits: habits, taskMeta: taskMeta,
            hiddenCalendarIDs: hiddenCalendarIDs, focusSessions: focusSessions, templates: templates, projects: projects
        )
        saveWork?.cancel()
        saveWork = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes any pending changes to disk now.
    func flush() {
        guard let fileURL, let state = pendingState else { return }
        pendingState = nil
        do {
            try JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
        } catch {
            errorMessage = "Couldn't save your plans: \(error.localizedDescription)"
        }
    }
}
