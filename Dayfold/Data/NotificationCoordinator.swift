import Foundation
import Observation
#if os(macOS)
import AppKit
#endif

/// Everything the coordinator needs from macOS. The live version talks to UNUserNotificationCenter and
/// the Dock; tests use a recording fake; `--demo` and test launches of the app pass no client at all.
@MainActor
protocol NotificationClient: AnyObject {
    /// Called with (action, userInfo) when the person clicks an alert or one of its buttons.
    var onResponse: ((String, [String: String]) async -> Void)? { get set }
    func permission() async -> NotificationPermission
    func requestPermission() async -> Bool
    func registerActions(snoozeTitle: String)
    func pendingIDs() async -> [String]
    func deliveredIDs() async -> [String]
    func add(_ notification: PlannedNotification) async throws
    func removePending(_ ids: [String])
    func removeDelivered(_ ids: [String])
    /// nil clears the badge.
    func setDockBadge(_ count: Int?)
}

/// Keeps macOS's pending alerts and the Dock badge in step with the planner's data and the
/// notification settings. It watches the store from outside; PlannerStore knows nothing about it.
@MainActor
@Observable
final class NotificationCoordinator {
    static let settingsKey = "notificationSettings"
    static let snoozesKey = "notificationSnoozes"

    var settings: NotificationSettings {
        didSet {
            guard settings != oldValue else { return }
            saveSettings()
            scheduleSync()
        }
    }
    private(set) var permission: NotificationPermission = .notDetermined
    /// What was last handed to macOS, for the "n alerts scheduled" line in Settings.
    private(set) var scheduled: [PlannedNotification] = []
    /// Set when an alert is clicked; `NotificationRouter` shows the planner window and clears it.
    var pendingRoute: NotificationRoute?

    @ObservationIgnored private let store: PlannerStore
    @ObservationIgnored private let client: NotificationClient?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var snoozes: [String: Date] = [:]
    @ObservationIgnored private var synced: [String: PlannedNotification] = [:]
    @ObservationIgnored private var registeredSnoozeTitle: String?
    @ObservationIgnored private var syncWork: Task<Void, Never>?
    @ObservationIgnored private var syncChain: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// False in `--demo`, in tests and in debug previews: nothing reaches macOS.
    var isLive: Bool { client != nil }

    var status: NotificationStatus {
        #if DEBUG
        if let debugStatus { return debugStatus }
        #endif
        return NotificationStatus.resolve(isEnabled: settings.isEnabled, permission: permission, isLive: isLive)
    }

    /// - Parameters:
    ///   - client: nil keeps everything in memory: no alerts, no Dock badge, no permission prompt.
    ///   - defaults: nil keeps settings in memory too.
    init(store: PlannerStore, client: NotificationClient?, defaults: UserDefaults?, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.client = client
        self.defaults = defaults
        self.now = now
        if let data = defaults?.data(forKey: Self.settingsKey), let saved = try? JSONDecoder().decode(NotificationSettings.self, from: data) {
            settings = saved
        } else {
            settings = NotificationSettings()
        }
        let saved = defaults?.dictionary(forKey: Self.snoozesKey) as? [String: Double] ?? [:]
        snoozes = saved.mapValues { Date(timeIntervalSinceReferenceDate: $0) }

        guard let client else { return }
        client.onResponse = { [weak self] action, userInfo in
            await self?.handle(action: action, userInfo: userInfo)
        }
        observeStore()
        // Midnight moves tasks into "overdue"; waking, a new time zone or coming back to the app can
        // all make the pending alerts or the permission stale.
        let center = NotificationCenter.default
        var names: [(NotificationCenter, Notification.Name)] = [
            (center, .NSCalendarDayChanged),
            (center, .NSSystemTimeZoneDidChange),
            (center, AppLifecycle.didBecomeActive),
        ]
        #if os(macOS)
        names.append((NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification))
        #endif
        for (source, name) in names {
            observers.append(source.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSync() }
            })
        }
        scheduleSync(delay: 0)
    }

    // MARK: Settings

    /// Turning notifications on is the only thing that ever makes macOS ask for permission.
    func setEnabled(_ isOn: Bool) async {
        settings.isEnabled = isOn
        guard isOn, let client else { return }
        if await client.permission() == .notDetermined {
            _ = await client.requestPermission()
        }
        await sync()
    }

    /// Whether a task with a time will be heard when it is due. In Apple mode Reminders alerts for it on
    /// every device, whatever is chosen here; on This Mac only Dayfold's own alerts do.
    func speaksUpForTasks(in mode: StorageMode?) -> Bool {
        mode == .apple || !isLive || (status == .active && settings.alertsForTasks(in: mode))
    }

    /// Switches those alerts on. Where permission was refused before, only the system's own settings can
    /// change that, so they open.
    func turnOnTaskAlerts() async {
        if settings.taskAlerts == false { settings.taskAlerts = true }
        await setEnabled(true)
        if permission == .denied { SystemSettings.notifications.open() }
    }

    private func saveSettings() {
        guard let defaults, let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.settingsKey)
    }

    private func saveSnoozes() {
        defaults?.set(snoozes.mapValues(\.timeIntervalSinceReferenceDate), forKey: Self.snoozesKey)
    }

    // MARK: Planning

    /// The alerts the current data and settings call for, whether or not macOS will show them.
    func plan() -> [PlannedNotification] {
        NotificationPlanner.plan(.init(
            tasks: store.tasks, events: store.events, habits: store.habits, hiddenCalendarIDs: store.hiddenCalendarIDs,
            settings: settings, mode: store.mode, snoozes: snoozes, now: now()
        ))
    }

    var badgeCount: Int { NotificationPlanner.badgeCount(tasks: store.tasks, now: now()) }

    private func observeStore() {
        withObservationTracking {
            _ = store.tasks
            _ = store.isAwaitingTasks
            _ = store.events
            _ = store.habits
            _ = store.mode
            _ = store.hiddenCalendarIDs
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleSync()
                self?.observeStore()
            }
        }
    }

    private func scheduleSync(delay milliseconds: Int = 400) {
        guard client != nil else { return }
        syncWork?.cancel()
        syncWork = Task { [weak self] in
            if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Makes the pending alerts and the Dock badge match the plan. Safe to call at any time: passes
    /// run one after another, and this returns once its own pass has finished.
    func sync() async {
        guard client != nil else { return }
        let previous = syncChain
        let pass = Task { [weak self] in
            await previous?.value
            await self?.performSync()
        }
        syncChain = pass
        await pass.value
    }

    private func performSync() async {
        guard let client else { return }
        permission = await client.permission()
        // Planning before Reminders has answered would withdraw the alert of every task, and a phone may
        // put Dayfold to sleep before they are back. Its answer sets off the next pass.
        guard !store.isAwaitingTasks else { return }
        // In Apple mode the store shows nothing (or the plans stored on this Mac) until Reminders has
        // answered, so a task that is missing there is not proof that it is gone.
        let missingMeansGone = store.mode != .apple
        let pruned = NotificationPlanner.prunedSnoozes(snoozes, tasks: store.tasks, now: now(), missingMeansGone: missingMeansGone)
        if pruned != snoozes {
            snoozes = pruned
            saveSnoozes()
        }
        let wanted = permission == .authorized ? plan() : []
        if permission == .authorized {
            let title = "Snooze \(DayText.duration(minutes: settings.snoozeMinutes))"
            if registeredSnoozeTitle != title {
                client.registerActions(snoozeTitle: title)
                registeredSnoozeTitle = title
            }
        } else {
            // In a probe, categories set before permission was granted did not read back, so they are
            // registered again on the first pass after it is.
            registeredSnoozeTitle = nil
        }
        let change = NotificationPlanner.changes(pendingIDs: await client.pendingIDs(), synced: synced, plan: wanted)
        client.removePending(change.remove)
        for item in change.add {
            do {
                try await client.add(item)
                synced[item.id] = item
            } catch {
                synced[item.id] = nil
            }
        }
        let wantedIDs = Set(wanted.map(\.id))
        synced = synced.filter { wantedIDs.contains($0.key) }
        // Report what macOS is really holding. Anything it dropped (its limit is undocumented on the
        // Mac) shows up as a smaller number in Settings and is offered again on the next pass.
        let held = Set(await client.pendingIDs())
        scheduled = wanted.filter { held.contains($0.id) }
        if permission == .authorized {
            let stale = NotificationPlanner.staleDelivered(await client.deliveredIDs(), tasks: store.tasks, missingMeansGone: missingMeansGone)
            if !stale.isEmpty { client.removeDelivered(stale) }
        }
        client.setDockBadge(settings.dockBadge ? badgeCount : nil)
    }

    // MARK: Responses

    /// Acts on a click on an alert or one of its buttons. Also what the debug scenes call.
    func handle(action: String, userInfo: [String: String]) async {
        switch NotificationPlanner.intent(action: action, userInfo: userInfo) {
        case .complete(let id):
            if let task = await waitForTask(id), !task.isDone {
                store.toggleTask(id)
                // The app may have been launched just for this, so don't wait for the save timer.
                store.flush()
            }
        case .snooze(let id):
            if let task = await waitForTask(id), !task.isDone {
                snoozes[id] = now().addingTimeInterval(Double(settings.snoozeMinutes) * 60)
                saveSnoozes()
            }
        case .open(let route):
            pendingRoute = route
            // Launched by the click in Apple mode: the item is not loaded yet, so the router could only
            // show Today. Point at it again once it has arrived.
            if case .task(let id) = route, store.task(id) == nil, await waitForTask(id) != nil { pendingRoute = route }
            if case .event(let id) = route, store.event(id) == nil, await waitForEvent(id) { pendingRoute = route }
        case .none:
            break
        }
        await sync()
    }

    /// Reminders load a moment after launch in Apple mode, so give them a few seconds to arrive.
    private func waitForTask(_ id: String) async -> PlannerTask? {
        if let task = store.task(id) { return task }
        guard store.mode == .apple else { return nil }
        _ = await store.finishLoading()
        for _ in 0..<20 {
            if let task = store.task(id) { return task }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return store.task(id)
    }

    private func waitForEvent(_ id: String) async -> Bool {
        guard store.mode == .apple else { return false }
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(250))
            if store.event(id) != nil { return true }
        }
        return false
    }

    #if DEBUG
    /// Lets a debug scene show the waiting, denied and active states without touching macOS.
    var debugStatus: NotificationStatus?
    #endif
}
