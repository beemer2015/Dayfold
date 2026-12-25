import CoreSpotlight
import Foundation
import Observation
import UniformTypeIdentifiers

/// Lets tasks, events and notes be found from Spotlight. The index is the system's own, kept on this
/// Mac; Dayfold hands it a title and a line of detail for each item, and takes an item out again when
/// it is finished or deleted.
@MainActor
final class SpotlightIndex {
    static let shared = SpotlightIndex()
    static let defaultsKey = "spotlightEnabled"
    static let domains = ["dayfold.tasks", "dayfold.events", "dayfold.notes"]

    /// One thing Spotlight can find.
    struct Entry: Hashable {
        enum Kind: String { case task, event, note }

        var kind: Kind
        /// What comes back when the result is chosen: see `SpotlightIndex.target(for:)`.
        var identifier: String
        var title: String
        var detail: String
        var text = ""
        var keywords: [String] = []
        var start: Date?
        var end: Date?

        var domain: String { "dayfold.\(kind.rawValue)s" }
    }

    /// Where a chosen result leads.
    enum Target: Equatable {
        case task(String)
        case note(UUID)
        case event(id: String, start: Date)
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }

    private var store: PlannerStore?
    private var pending: Task<Void, Never>?
    /// What Spotlight was last given, by identifier, so only what changed is sent again.
    private var sent: [String: Entry] = [:]
    private var hasCleared = false

    func start(store: PlannerStore) {
        guard self.store == nil else { return }
        self.store = store
        watch()
        schedule()
    }

    func setEnabled(_ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: Self.defaultsKey)
        if isOn {
            schedule()
        } else {
            pending?.cancel()
            sent = [:]
            hasCleared = false
            CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: Self.domains) { _ in }
        }
    }

    private func watch() {
        guard let store else { return }
        withObservationTracking {
            _ = store.tasks
            _ = store.isAwaitingTasks
            _ = store.events
            _ = store.notes
            _ = store.folders
            _ = store.calendars
        } onChange: {
            Task { @MainActor in
                SpotlightIndex.shared.schedule()
                SpotlightIndex.shared.watch()
            }
        }
    }

    private func schedule() {
        guard store != nil, Self.isEnabled else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await update()
        }
    }

    private func update() async {
        // Not before Reminders has answered, or every task would drop out of Spotlight until it does.
        guard let store, Self.isEnabled, !store.isAwaitingTasks else { return }
        let index = CSSearchableIndex.default()
        // Whatever an earlier run left behind is cleared once, so nothing stale lingers.
        if !hasCleared {
            try? await index.deleteSearchableItems(withDomainIdentifiers: Self.domains)
            hasCleared = true
            sent = [:]
        }
        let entries = Self.entries(
            tasks: store.tasks, events: store.events, notes: store.notes,
            folderName: { store.folder($0)?.name }, calendarName: { store.calendar($0)?.name }
        )
        let wanted = Dictionary(entries.map { ($0.identifier, $0) }) { first, _ in first }
        let gone = sent.keys.filter { wanted[$0] == nil }
        let changed = wanted.values.filter { sent[$0.identifier] != $0 }
        if !gone.isEmpty { try? await index.deleteSearchableItems(withIdentifiers: Array(gone)) }
        if !changed.isEmpty { try? await index.indexSearchableItems(changed.map(Self.item)) }
        sent = wanted
    }

    // MARK: What is indexed

    /// Open tasks, notes, and the events from yesterday to two months ahead.
    static func entries(
        tasks: [PlannerTask], events: [PlannerEvent], notes: [Note],
        folderName: (String) -> String?, calendarName: (String) -> String?,
        now: Date = Date(), calendar: Calendar = .current
    ) -> [Entry] {
        var entries: [Entry] = []
        for task in tasks where !task.isDone && !task.title.trimmingCharacters(in: .whitespaces).isEmpty {
            var parts = ["Task"]
            if let due = task.due {
                parts.append("due \(due.formatted(date: .abbreviated, time: task.hasTime ? .shortened : .omitted))")
            }
            if let folder = folderName(task.folderID) { parts.append(folder) }
            entries.append(Entry(
                kind: .task, identifier: "task:\(task.id)", title: task.title, detail: parts.joined(separator: " · "),
                text: ([task.notes] + task.subtasks.map(\.title)).filter { !$0.isEmpty }.joined(separator: "\n"),
                keywords: task.tags, start: task.due
            ))
        }
        let from = calendar.startOfDay(for: now).addingTimeInterval(-86_400)
        let to = from.addingTimeInterval(62 * 86_400)
        for event in events where event.end >= from && event.start <= to && !event.title.trimmingCharacters(in: .whitespaces).isEmpty {
            let when = event.isAllDay
                ? event.start.formatted(date: .abbreviated, time: .omitted)
                : "\(event.start.formatted(date: .abbreviated, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
            let parts = ["Event", when] + [calendarName(event.calendarID)].compactMap { $0 }
            entries.append(Entry(
                kind: .event, identifier: "event:\(Int(event.start.timeIntervalSince1970)):\(event.id)", title: event.title,
                detail: parts.joined(separator: " · "), start: event.start, end: event.end
            ))
        }
        for note in notes {
            let title = note.title.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty || !note.body.isEmpty else { continue }
            let firstLines = note.body.split(separator: "\n", omittingEmptySubsequences: true).prefix(2).joined(separator: " ")
            entries.append(Entry(
                kind: .note, identifier: "note:\(note.id.uuidString)", title: title.isEmpty ? "Untitled note" : title,
                detail: firstLines.isEmpty ? "Note" : "Note · \(String(firstLines.prefix(160)))",
                text: String(note.body.prefix(4_000)), keywords: note.tags
            ))
        }
        return entries
    }

    /// Reads the identifier of a chosen result back into where it should lead.
    static func target(for identifier: String) -> Target? {
        if identifier.hasPrefix("task:") { return .task(String(identifier.dropFirst(5))) }
        if identifier.hasPrefix("note:") { return UUID(uuidString: String(identifier.dropFirst(5))).map(Target.note) }
        if identifier.hasPrefix("event:") {
            let rest = identifier.dropFirst(6)
            guard let colon = rest.firstIndex(of: ":"), let seconds = TimeInterval(rest[..<colon]) else { return nil }
            return .event(id: String(rest[rest.index(after: colon)...]), start: Date(timeIntervalSince1970: seconds))
        }
        return nil
    }

    static func item(_ entry: Entry) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = entry.title
        attributes.displayName = entry.title
        attributes.contentDescription = entry.detail
        if !entry.text.isEmpty { attributes.textContent = entry.text }
        attributes.keywords = entry.keywords + ["Dayfold", entry.kind.rawValue]
        #if os(macOS)
        // An iPhone prints these under the details, which already say when: the time would be there twice,
        // and something without a time would be given midnight.
        switch entry.kind {
        case .task: attributes.dueDate = entry.start
        case .event:
            attributes.startDate = entry.start
            attributes.endDate = entry.end
        case .note: break
        }
        #endif
        return CSSearchableItem(uniqueIdentifier: entry.identifier, domainIdentifier: entry.domain, attributeSet: attributes)
    }
}

extension Notification.Name {
    /// A Spotlight result for Dayfold was chosen; the object is its identifier.
    static let openSpotlightResult = Notification.Name("DayfoldOpenSpotlightResult")
}

extension AppState {
    /// Shows the task, note or event a Spotlight result stands for. Returns false if it no longer exists.
    @discardableResult
    func open(spotlightIdentifier identifier: String, store: PlannerStore) -> Bool {
        switch SpotlightIndex.target(for: identifier) {
        case .task(let id):
            guard store.task(id) != nil else { return false }
            selection = .tasks
            selectedTaskID = id
        case .note(let id):
            guard store.notes.contains(where: { $0.id == id }) else { return false }
            selection = .notes
            selectedNoteID = id
        case .event(let id, let start):
            selection = .calendar
            calendarDate = start
            store.ensureEventsLoaded(around: start)
            guard let event = store.event(id) else { return false }
            editingEvent = event
        case nil:
            return false
        }
        return true
    }
}
