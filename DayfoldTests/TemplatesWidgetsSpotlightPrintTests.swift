import XCTest
@testable import Dayfold

/// Task templates, the Habits and Next Up widgets' data, Spotlight entries, and printed pages.
@MainActor
final class TemplatesWidgetsSpotlightPrintTests: XCTestCase {
    private let calendar = Calendar.current

    private func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private var today: Date { calendar.startOfDay(for: Date()) }

    private func makeStore(_ seed: SavedState = SavedState(mode: .local)) -> PlannerStore {
        PlannerStore(fileURL: nil, seed: seed)
    }

    // MARK: Templates

    func testOutlineReadsTasksAndTheirSteps() {
        let items = TaskTemplate.items(fromOutline: """
        Pack clothes
        - Shoes
          Something warm
        • Hat

        Check passports
        * Photocopies
        """)
        XCTAssertEqual(items.map(\.title), ["Pack clothes", "Check passports"])
        XCTAssertEqual(items[0].steps, ["Shoes", "Something warm", "Hat"])
        XCTAssertEqual(items[1].steps, ["Photocopies"])
    }

    func testOutlineRoundTripsAndALeadingStepBecomesATask() {
        let template = TaskTemplate(name: "Trip", items: [
            .init(title: "Pack", steps: ["Shoes", "Socks"]), .init(title: "Lock up"),
        ])
        XCTAssertEqual(template.outline, "Pack\n- Shoes\n- Socks\nLock up")
        let back = TaskTemplate.items(fromOutline: template.outline)
        XCTAssertEqual(back.map(\.title), ["Pack", "Lock up"])
        XCTAssertEqual(back.map(\.steps), [["Shoes", "Socks"], []])
        // With no task above it, a dashed line has nothing to be a step of.
        XCTAssertEqual(TaskTemplate.items(fromOutline: "- Orphan\n- Step").map(\.title), ["Orphan"])
        XCTAssertEqual(TaskTemplate.items(fromOutline: "- Orphan\n- Step").first?.steps, ["Step"])
        XCTAssertEqual(template.summary, "2 tasks, 2 steps")
    }

    func testEditingAnOutlineKeepsWhatItDoesNotShow() {
        let old: [TaskTemplate.Item] = [
            .init(title: "Book flights", priority: .high, estimate: 30, tags: ["travel"]),
            .init(title: "Pack", estimate: 45),
        ]
        // Reordered: matched by title.
        let moved = TaskTemplate.items(fromOutline: "Pack\nBook flights", keeping: old)
        XCTAssertEqual(moved.map(\.estimate), [45, 30])
        XCTAssertEqual(moved[1].priority, .high)
        XCTAssertEqual(moved[1].id, old[0].id)
        // Retitled in place: matched by position.
        let renamed = TaskTemplate.items(fromOutline: "Book the flights\nPack", keeping: old)
        XCTAssertEqual(renamed[0].title, "Book the flights")
        XCTAssertEqual(renamed[0].tags, ["travel"])
        // A brand-new line takes nothing from anyone.
        let added = TaskTemplate.items(fromOutline: "Book flights\nPack\nWater plants", keeping: old)
        XCTAssertNil(added[2].estimate)
        XCTAssertEqual(added[2].priority, Priority.none)
    }

    func testUsingATemplateMakesFreshTasksAndUndoTakesThemAway() {
        let store = makeStore()
        let template = TaskTemplate(name: "Trip packing", items: [
            .init(title: "Pack clothes", steps: ["Shoes", "Hat"], priority: .medium, estimate: 30, tags: ["travel"]),
            .init(title: "  "),
            .init(title: "Check passports"),
        ])
        store.saveTemplate(template)
        let before = store.tasks.count
        let created = store.useTemplate(template.id, folderID: "folder-inbox", due: at(today, 15))

        XCTAssertEqual(created.count, 2, "a blank line makes no task")
        XCTAssertEqual(store.tasks.count, before + 2)
        let packed = try! XCTUnwrap(store.task(created[0]))
        XCTAssertEqual(packed.subtasks.map(\.title), ["Shoes", "Hat"])
        XCTAssertFalse(packed.subtasks.contains(where: \.isDone))
        XCTAssertEqual(packed.due, today, "a template's tasks are due on the day, without a time")
        XCTAssertFalse(packed.hasTime)
        XCTAssertEqual(packed.priority, .medium)
        XCTAssertEqual(packed.estimate, 30)
        XCTAssertEqual(packed.tags, ["travel"])
        XCTAssertEqual(store.toast?.message, "Added 2 tasks from “Trip packing” to Inbox")

        // Using it again makes separate tasks, not the same ones.
        let again = store.useTemplate(template.id)
        XCTAssertTrue(Set(again).isDisjoint(with: created))
        XCTAssertNil(store.task(again[0])?.due)
        store.undoLast()
        XCTAssertEqual(store.tasks.count, before + 2)
        XCTAssertNotNil(store.task(created[0]))
    }

    func testSavingTasksAsATemplateLeavesTheOccasionBehind() {
        let store = makeStore()
        var task = PlannerTask(title: "Weekly shop", due: today, isDone: false, priority: .low, folderID: "folder-inbox", estimate: 60)
        task.subtasks = [Subtask(title: "Milk", isDone: true), Subtask(title: "Eggs")]
        task.repeatRule = .weekly
        let first = try! XCTUnwrap(store.saveAsTemplate([task], name: "Shop"))
        XCTAssertEqual(first.items.first?.steps, ["Milk", "Eggs"])
        XCTAssertEqual(first.items.first?.estimate, 60)
        // A second with the same name gets a number, so the menu never lists two alike.
        XCTAssertEqual(store.saveAsTemplate([task], name: "shop")?.name, "shop 2")
        XCTAssertNil(store.saveAsTemplate([], name: "Empty"))

        let made = store.template(first.id)!.tasks(folderID: "folder-inbox", due: nil)
        XCTAssertNil(made[0].repeatRule)
        XCTAssertNil(made[0].due)
        XCTAssertFalse(made[0].subtasks.contains(where: \.isDone))
    }

    func testTemplatesAreSavedAndAnOlderFileStillLoads() throws {
        let store = makeStore()
        store.saveTemplate(TaskTemplate(name: "Reset", items: [.init(title: "Tidy")]))
        let data = try JSONEncoder().encode(store.savedState)
        XCTAssertEqual(makeStore(try JSONDecoder().decode(SavedState.self, from: data)).templates.map(\.name), ["Reset"])

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["templates"] = nil
        let older = try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(older.templates)
        XCTAssertEqual(makeStore(older).templates, [])
        // Restoring a backup from before templates keeps the ones already here.
        store.restore(older)
        XCTAssertEqual(store.templates.map(\.name), ["Reset"])
        XCTAssertEqual(SampleData.make().templates?.count, 2)
    }

    func testDeletingATemplateCanBeUndone() {
        let store = makeStore()
        let a = TaskTemplate(name: "A"), b = TaskTemplate(name: "B")
        store.saveTemplate(a)
        store.saveTemplate(b)
        store.deleteTemplate(a.id)
        XCTAssertEqual(store.templates.map(\.name), ["B"])
        store.undoLast()
        XCTAssertEqual(store.templates.map(\.name), ["A", "B"])
    }

    // MARK: Widgets

    #if os(macOS) // The widgets are only on the Mac so far.
    func testSnapshotCarriesHabitsAndWhatComesAfterToday() {
        let store = makeStore(SampleData.make())
        let now = at(today, 12)
        let snapshot = WidgetSnapshot.make(from: store, now: now, accent: "teal")
        XCTAssertEqual(snapshot.habits?.count, store.habits.count)
        XCTAssertEqual(snapshot.habits?.filter(\.isDone).count, snapshot.habitsDone)
        let later = snapshot.later ?? []
        XCTAssertFalse(later.isEmpty)
        XCTAssertLessThanOrEqual(later.count, 4)
        XCTAssertTrue(later.allSatisfy { $0.start >= today.addingDays(1) && !$0.isAllDay })

        // Late in the evening today's events are over, and the widget still has an answer.
        let evening = snapshot.comingUp(after: at(today, 23, 30))
        XCTAssertEqual(evening.first?.id, later.first?.id)
        let coming = snapshot.comingUp(after: now)
        XCTAssertEqual(coming.map(\.start), coming.map(\.start).sorted())
        XCTAssertTrue(coming.allSatisfy { $0.end > now && !$0.isAllDay })
    }
    #endif

    func testTickingAHabitInTheWidgetUpdatesItsCountAndStreak() {
        var snapshot = WidgetSnapshot(day: today, habitsDone: 1, habitsTotal: 2, habits: [
            .init(id: "a", name: "Read", symbol: "book", colorHex: "#000000", isDone: false, streak: 3),
            .init(id: "b", name: "Walk", symbol: "figure.walk", colorHex: "#000000", isDone: true, streak: 1),
        ])
        XCTAssertTrue(snapshot.setHabitDone(true, habitID: "a"))
        XCTAssertEqual(snapshot.habitsDone, 2)
        XCTAssertEqual(snapshot.habits?[0].streak, 4)
        XCTAssertFalse(snapshot.setHabitDone(true, habitID: "a"), "already done")
        XCTAssertFalse(snapshot.setHabitDone(true, habitID: "missing"))
        XCTAssertTrue(snapshot.setHabitDone(false, habitID: "b"))
        XCTAssertEqual(snapshot.habits?[1].streak, 0)
        XCTAssertEqual(snapshot.doneCount, 1)
    }

    func testASnapshotFromBeforeHabitsStillReads() throws {
        let data = try JSONEncoder().encode(WidgetSnapshot(day: today, habits: [], later: []))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["habits"] = nil
        object["later"] = nil
        let old = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.habits)
        XCTAssertEqual(old.comingUp(after: today), [])
    }

    #if os(macOS) // The widgets are only on the Mac so far.
    func testHabitRequestsFromTheWidgetReachThePlanner() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("habit-toggle-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = makeStore()
        store.addHabit(name: "Read", symbol: "book", colorHex: "#6E56CF")
        let habit = try XCTUnwrap(store.habits.first)
        let yesterday = today.addingDays(-1)

        try WidgetHabitToggle.queue(.init(habitID: habit.id.uuidString, isDone: false, day: today), at: url)
        try WidgetHabitToggle.queue(.init(habitID: habit.id.uuidString, isDone: true, day: today), at: url)
        try WidgetHabitToggle.queue(.init(habitID: habit.id.uuidString, isDone: true, day: yesterday), at: url)
        try WidgetHabitToggle.queue(.init(habitID: "not-a-habit", isDone: true, day: today), at: url)
        let pending = WidgetHabitToggle.pending(at: url)
        XCTAssertEqual(pending.count, 3, "a later press for the same habit and day replaces the earlier one")

        WidgetFeed.apply(pending, to: store)
        XCTAssertTrue(store.habits[0].isDone(on: today))
        XCTAssertTrue(store.habits[0].isDone(on: yesterday), "a tick is for the day it was pressed")
        // The same requests again change nothing: they say what should be, not "flip it".
        WidgetFeed.apply(pending, to: store)
        XCTAssertTrue(store.habits[0].isDone(on: today))
        WidgetHabitToggle.clear(at: url)
        XCTAssertEqual(WidgetHabitToggle.pending(at: url), [])
    }
    #endif

    func testCountdownReadsLikeAPersonWouldSayIt() {
        let now = at(today, 10)
        XCTAssertEqual(WidgetSnapshot.countdown(to: now, from: now), "now")
        XCTAssertEqual(WidgetSnapshot.countdown(to: now.addingTimeInterval(-300), from: now), "now")
        XCTAssertEqual(WidgetSnapshot.countdown(to: now.addingTimeInterval(20), from: now), "in 1 min")
        XCTAssertEqual(WidgetSnapshot.countdown(to: at(today, 10, 25), from: now), "in 25 min")
        XCTAssertEqual(WidgetSnapshot.countdown(to: at(today, 12), from: now), "in 2 hr")
        XCTAssertEqual(WidgetSnapshot.countdown(to: at(today, 12, 5), from: now), "in 2 hr 5 min")
        XCTAssertEqual(WidgetSnapshot.countdown(to: at(today.addingDays(1), 18), from: now), "tomorrow")
        let further = at(today.addingDays(3), 9)
        XCTAssertEqual(WidgetSnapshot.countdown(to: further, from: now), further.formatted(.dateTime.weekday(.wide)))
    }

    // MARK: Alerts written to Apple Reminders and Calendar

    func testATimedReminderGetsAnAlertThatFollowsItsTime() {
        let nine = at(today.addingDays(1), 9), ten = at(today.addingDays(1), 10), eight = at(today.addingDays(1), 8)
        func change(_ alerts: [Date?], old: Date?, new: Date?) -> (remove: [Int], add: Date?) {
            EventKitSource.alertChange(alerts: alerts, oldTime: old, newTime: new)
        }
        // New, with a time: one alert at that time. Without a time: none.
        XCTAssertEqual(change([], old: nil, new: nine).add, nine)
        XCTAssertEqual(change([], old: nil, new: nine).remove, [])
        XCTAssertNil(change([], old: nil, new: nil).add)
        // Saved again unchanged: nothing is added twice.
        XCTAssertNil(change([nine], old: nine, new: nine).add)
        XCTAssertEqual(change([nine], old: nine, new: nine).remove, [])
        // The time moves: the alert moves with it.
        XCTAssertEqual(change([nine], old: nine, new: ten).remove, [0])
        XCTAssertEqual(change([nine], old: nine, new: ten).add, ten)
        // The time is taken away: so is its alert.
        XCTAssertEqual(change([nine], old: nine, new: nil).remove, [0])
        XCTAssertNil(change([nine], old: nine, new: nil).add)
        // An alert the person chose (an hour early, or at a place) is theirs: kept, and not doubled.
        XCTAssertEqual(change([eight], old: nine, new: ten).remove, [])
        XCTAssertNil(change([eight], old: nine, new: ten).add)
        XCTAssertNil(change([nil], old: nil, new: nine).add)
        XCTAssertEqual(change([eight, nine], old: nine, new: ten).remove, [1])
        XCTAssertNil(change([eight, nine], old: nine, new: ten).add, "their own alert remains, so no new one")
        // Had a time but no alert (saved before this fix), and is saved again: it gets one.
        XCTAssertEqual(change([], old: nine, new: nine).add, nine)
        // Already alerting at the new time: the old one goes and nothing is added.
        XCTAssertEqual(change([nine, ten], old: nine, new: ten).remove, [0])
        XCTAssertNil(change([nine, ten], old: nine, new: ten).add)
    }

    func testATimeAlreadyGoneGetsNoAlertUnlessTheTaskRepeats() {
        let now = at(today, 22)
        XCTAssertTrue(EventKitSource.isWorthAlerting(at: at(today, 23), now: now, repeats: false))
        XCTAssertFalse(EventKitSource.isWorthAlerting(at: at(today, 10), now: now, repeats: false), "would go off at once")
        XCTAssertFalse(EventKitSource.isWorthAlerting(at: now, now: now, repeats: false))
        XCTAssertTrue(EventKitSource.isWorthAlerting(at: at(today, 10), now: now, repeats: true), "needed for the next time round")
    }

    func testADueDateIsOnlyWrittenWhenItChanged() {
        let day = today.addingDays(2)
        let allDay = Calendar.current.dateComponents([.year, .month, .day], from: day)
        var timed = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at(day, 9))
        timed.timeZone = TimeZone(identifier: "America/New_York")
        XCTAssertFalse(EventKitSource.dueNeedsWriting(existing: allDay, due: day, hasTime: false))
        XCTAssertTrue(EventKitSource.dueNeedsWriting(existing: allDay, due: at(day, 9), hasTime: true), "a time was added")
        XCTAssertTrue(EventKitSource.dueNeedsWriting(existing: allDay, due: day.addingDays(1), hasTime: false))
        XCTAssertTrue(EventKitSource.dueNeedsWriting(existing: allDay, due: nil, hasTime: false), "the date was removed")
        XCTAssertTrue(EventKitSource.dueNeedsWriting(existing: nil, due: day, hasTime: false))
        XCTAssertFalse(EventKitSource.dueNeedsWriting(existing: nil, due: nil, hasTime: false))
        if let existing = Calendar.current.date(from: timed) {
            XCTAssertFalse(EventKitSource.dueNeedsWriting(existing: timed, due: existing, hasTime: true), "its time zone is left alone")
            XCTAssertTrue(EventKitSource.dueNeedsWriting(existing: timed, due: existing.addingMinutes(30), hasTime: true))
        }
        var floating = timed
        floating.timeZone = nil
        if let existing = Calendar.current.date(from: floating) {
            XCTAssertTrue(EventKitSource.dueNeedsWriting(existing: floating, due: existing, hasTime: true), "a time with no zone gains one")
        }
    }

    func testAnAlertBeforeTheTimeIsReadBackAndFollowsTheTime() {
        let nine = at(today.addingDays(1), 9)
        let quarterTo = nine.addingMinutes(-15), dayBefore = nine.addingDays(-1)
        XCTAssertEqual(EventKitSource.alertLead(alerts: [nine], due: nine), 0)
        XCTAssertEqual(EventKitSource.alertLead(alerts: [quarterTo], due: nine), 15)
        XCTAssertEqual(EventKitSource.alertLead(alerts: [dayBefore], due: nine), 1_440)
        XCTAssertEqual(EventKitSource.alertLead(alerts: [nil, quarterTo, nine], due: nine), 0, "the one at the time goes with it")
        XCTAssertNil(EventKitSource.alertLead(alerts: [nine.addingMinutes(-7)], due: nine), "not one Dayfold offers")
        XCTAssertNil(EventKitSource.alertLead(alerts: [], due: nine))

        // Changed from "at the time" to "15 minutes before": the alert moves, none is added twice.
        var task = PlannerTask(title: "Call", due: nine, hasTime: true, folderID: "f")
        task.alertBefore = 15
        let moved = EventKitSource.alertChange(alerts: [nine], oldTime: nine, newTime: task.alertDate)
        XCTAssertEqual(moved.remove, [0])
        XCTAssertEqual(moved.add, quarterTo)
        // The time then moves an hour later: the early alert keeps its distance.
        task.due = nine.addingMinutes(60)
        let lead = EventKitSource.alertLead(alerts: [quarterTo], due: nine) ?? 0
        let followed = EventKitSource.alertChange(alerts: [quarterTo], oldTime: nine.addingMinutes(-lead), newTime: task.alertDate)
        XCTAssertEqual(followed.remove, [0])
        XCTAssertEqual(followed.add, quarterTo.addingMinutes(60))
    }

    func testADueTimeCarriesItsTimeZoneButADueDayDoesNot() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let due = calendar.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9, minute: 30))!
        let timed = EventKitSource.dueParts(due, hasTime: true, calendar: calendar)
        XCTAssertEqual(timed.timeZone, calendar.timeZone)
        XCTAssertEqual([timed.year, timed.month, timed.day, timed.hour, timed.minute], [2027, 1, 4, 9, 30])
        XCTAssertEqual(Calendar.current.date(from: timed), due, "the same moment, wherever it is read")
        let day = EventKitSource.dueParts(due, hasTime: false, calendar: calendar)
        XCTAssertNil(day.timeZone)
        XCTAssertNil(day.hour)
        XCTAssertEqual([day.year, day.month, day.day], [2027, 1, 4])
    }

    // MARK: Setting details while adding

    func testPicksMadeWhileAddingWinOverTheTypedLine() {
        let calendar = Calendar.current
        let now = at(today, 10)
        let typed = QuickParser().parse("Call the bank tomorrow !low", now: now)
        XCTAssertEqual(EntryChoices().applied(to: typed, now: now), typed, "nothing picked changes nothing")
        XCTAssertTrue(EntryChoices().isEmpty)

        var picks = EntryChoices()
        picks.day = .some(today.addingDays(3))
        picks.minutes = .some(17 * 60)
        picks.repeatRule = .some(.weekly)
        picks.priority = .high
        let entry = picks.applied(to: typed, now: now)
        XCTAssertEqual(entry.title, typed.title)
        XCTAssertEqual(entry.day, today.addingDays(3))
        XCTAssertEqual(entry.start(calendar: calendar), at(today.addingDays(3), 17))
        XCTAssertEqual(entry.repeatRule, .weekly)
        XCTAssertEqual(entry.priority, .high)
        XCTAssertFalse(picks.isEmpty)

        // A time on its own falls on today; "no date" takes the typed day and any time away.
        var timeOnly = EntryChoices()
        timeOnly.minutes = .some(9 * 60)
        XCTAssertEqual(timeOnly.applied(to: QuickParser().parse("Call the bank", now: now), now: now).day, today)
        var cleared = EntryChoices()
        cleared.day = .some(nil)
        let bare = cleared.applied(to: QuickParser().parse("Call the bank tomorrow 5pm daily", now: now), now: now)
        XCTAssertNil(bare.day)
        XCTAssertNil(bare.minutes)
        var never = EntryChoices()
        never.repeatRule = .some(nil)
        XCTAssertNil(never.applied(to: QuickParser().parse("Water plants daily", now: now), now: now).repeatRule)
    }

    func testANewlySwitchedOnTimeStartsAtTheNextHalfHour() {
        XCTAssertEqual(EntryChoices.nextHalfHour(after: at(today, 10)), 10 * 60 + 30)
        XCTAssertEqual(EntryChoices.nextHalfHour(after: at(today, 10).addingMinutes(40)), 11 * 60)
        XCTAssertEqual(EntryChoices.nextHalfHour(after: at(today, 23).addingMinutes(50)), 23 * 60 + 30, "stays within the day")
    }

    func testOnlyADueDateWithATimeCountsAsTimed() {
        var parts = DateComponents(year: 2027, month: 3, day: 4)
        XCTAssertNil(EventKitSource.timedDue(parts))
        XCTAssertNil(EventKitSource.timedDue(nil))
        parts.hour = 14
        parts.minute = 30
        XCTAssertEqual(EventKitSource.timedDue(parts), Calendar.current.date(from: parts))
    }

    func testNewEventsTakeTheirAlertFromTheSettings() throws {
        let name = "dayfold-alert-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(EventKitSource.newEventAlertLead(defaults: defaults), 10, "ten minutes before, until told otherwise")
        var settings = NotificationSettings()
        settings.eventLeadMinutes = 30
        defaults.set(try JSONEncoder().encode(settings), forKey: NotificationCoordinator.settingsKey)
        XCTAssertEqual(EventKitSource.newEventAlertLead(defaults: defaults), 30)
        settings.eventLeadMinutes = 0
        defaults.set(try JSONEncoder().encode(settings), forKey: NotificationCoordinator.settingsKey)
        XCTAssertEqual(EventKitSource.newEventAlertLead(defaults: defaults), 0, "at the start is still an alert")
        defaults.set(false, forKey: EventKitSource.newEventAlertsKey)
        XCTAssertNil(EventKitSource.newEventAlertLead(defaults: defaults))
    }

    // MARK: Spotlight

    func testSpotlightHoldsOpenTasksNearbyEventsAndNotes() {
        let now = at(today, 9)
        var done = PlannerTask(title: "Old", folderID: "f")
        done.isDone = true
        var open = PlannerTask(title: "Renew insurance", due: today, folderID: "f")
        open.tags = ["admin"]
        open.subtasks = [Subtask(title: "Find the policy number")]
        let events = [
            PlannerEvent(title: "Dentist", start: at(today, 11), end: at(today, 12), calendarID: "c"),
            PlannerEvent(title: "Long ago", start: at(today.addingDays(-9), 11), end: at(today.addingDays(-9), 12), calendarID: "c"),
            PlannerEvent(title: "Far off", start: at(today.addingDays(120), 11), end: at(today.addingDays(120), 12), calendarID: "c"),
            PlannerEvent(title: " ", start: at(today, 13), end: at(today, 14), calendarID: "c"),
        ]
        let notes = [Note(title: "Trip ideas", body: "Lisbon in spring\n\nBook early"), Note(title: "", body: "")]
        let entries = SpotlightIndex.entries(
            tasks: [done, open, PlannerTask(title: "", folderID: "f")], events: events, notes: notes,
            folderName: { _ in "Home" }, calendarName: { _ in "Personal" }, now: now
        )
        XCTAssertEqual(entries.map(\.title), ["Renew insurance", "Dentist", "Trip ideas"])
        XCTAssertEqual(entries[0].keywords, ["admin"])
        XCTAssertTrue(entries[0].detail.hasPrefix("Task · due "))
        XCTAssertTrue(entries[0].detail.hasSuffix(" · Home"))
        XCTAssertEqual(entries[0].text, "Find the policy number")
        XCTAssertTrue(entries[1].detail.hasSuffix(" · Personal"))
        XCTAssertEqual(entries[2].detail, "Note · Lisbon in spring Book early")
        XCTAssertEqual(Set(entries.map(\.domain)), ["dayfold.tasks", "dayfold.events", "dayfold.notes"])
        XCTAssertEqual(Set(entries.map(\.domain)), Set(SpotlightIndex.domains))
        XCTAssertEqual(SpotlightIndex.item(entries[0]).uniqueIdentifier, "task:\(open.id)")
    }

    func testChoosingASpotlightResultOpensTheRightThing() {
        let store = makeStore(SampleData.make())
        let app = AppState()
        let task = store.tasks.first { !$0.isDone }!
        XCTAssertTrue(app.open(spotlightIdentifier: "task:\(task.id)", store: store))
        XCTAssertEqual(app.selection, .tasks)
        XCTAssertEqual(app.selectedTaskID, task.id)

        let note = store.notes[0]
        XCTAssertTrue(app.open(spotlightIdentifier: "note:\(note.id.uuidString)", store: store))
        XCTAssertEqual(app.selection, .notes)
        XCTAssertEqual(app.selectedNoteID, note.id)

        let event = store.events(on: Date()).first { !$0.isAllDay }!
        let entry = SpotlightIndex.entries(
            tasks: [], events: [event], notes: [], folderName: { _ in nil }, calendarName: { _ in nil }
        )[0]
        XCTAssertEqual(SpotlightIndex.target(for: entry.identifier), .event(id: event.id, start: Date(timeIntervalSince1970: event.start.timeIntervalSince1970.rounded(.down))))
        XCTAssertTrue(app.open(spotlightIdentifier: entry.identifier, store: store))
        XCTAssertEqual(app.selection, .calendar)
        XCTAssertEqual(app.editingEvent?.id, event.id)

        // Something deleted since it was indexed, or not ours at all, opens nothing.
        XCTAssertFalse(app.open(spotlightIdentifier: "task:gone", store: store))
        XCTAssertFalse(app.open(spotlightIdentifier: "note:not-a-uuid", store: store))
        XCTAssertFalse(app.open(spotlightIdentifier: "event:abc:def", store: store))
        XCTAssertFalse(app.open(spotlightIdentifier: "something else", store: store))
        XCTAssertNil(SpotlightIndex.target(for: ""))
    }

    // MARK: Printing

    func testAPrintedDayIsInOrderAndKeepsToOnePage() {
        let day = today.addingDays(2)
        let events = [
            PlannerEvent(title: "Lunch", start: at(day, 13), end: at(day, 14), calendarID: "c", location: "Café"),
            PlannerEvent(title: "Birthday", start: day, end: day.addingTimeInterval(86_399), isAllDay: true, calendarID: "c"),
            PlannerEvent(title: "", start: at(day, 9), end: at(day, 9, 30), calendarID: "c"),
            PlannerEvent(title: "Overnight", start: at(day.addingDays(-1), 22), end: at(day, 6), calendarID: "c"),
        ]
        var timed = PlannerTask(title: "Call the bank", due: at(day, 10), hasTime: true, folderID: "f", estimate: 30)
        timed.isDone = true
        var finished = PlannerTask(title: "Done already", due: day, folderID: "f")
        finished.isDone = true
        let tasks = [finished, timed, PlannerTask(title: "Post parcel", due: day, priority: .high, folderID: "f")]
        let plan = PrintPlan.make(
            day: at(day, 15), events: events, tasks: tasks, calendarColor: { _ in "#112233" }, folder: { _ in ("Errands", "#445566") }
        )

        XCTAssertEqual(plan.date, day)
        XCTAssertEqual(plan.schedule.map(\.title), ["Birthday", "Overnight", "Untitled", "Call the bank", "Lunch"])
        XCTAssertEqual(plan.schedule[0].time, "All day")
        XCTAssertEqual(plan.schedule[1].time, DayText.time(day), "an event from the night before starts at midnight on this page")
        XCTAssertEqual(plan.schedule[3].detail, "about 30 min")
        XCTAssertTrue(plan.schedule[3].isTask && plan.schedule[3].isDone)
        XCTAssertEqual(plan.schedule[4].detail, "until \(DayText.time(at(day, 14))) · Café")
        XCTAssertEqual(plan.schedule[4].colorHex, "#112233")
        XCTAssertEqual(plan.tasks.map(\.title), ["Post parcel", "Done already"], "open tasks first")
        XCTAssertEqual(plan.tasks[0].detail, "High priority · Errands")
        XCTAssertEqual(plan.tasks[0].colorHex, "#445566")
        XCTAssertEqual(plan.hiddenSchedule + plan.hiddenTasks, 0)

        let short = PrintPlan.make(day: day, events: events, tasks: tasks, scheduleLimit: 2, taskLimit: 1)
        XCTAssertEqual(short.schedule.count, 2)
        XCTAssertEqual(short.hiddenSchedule, 3)
        XCTAssertEqual(short.tasks.map(\.title), ["Post parcel"])
        XCTAssertEqual(short.hiddenTasks, 1)
        XCTAssertTrue(PrintPlan.make(day: day, events: [], tasks: []).isEmpty)
    }

    #if os(macOS) // Only the Mac prints.
    func testEachKindOfPageBecomesAOnePagePDF() throws {
        let store = makeStore(SampleData.make())
        let size = CGSize(width: 612, height: 792)
        for kind in PrintKind.allCases {
            let data = try XCTUnwrap(PrintRenderer.pdf(of: PrintRenderer.page(kind, date: Date(), store: store, size: size), size: size))
            let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
            let document = try XCTUnwrap(CGPDFDocument(provider), "\(kind.rawValue) is not a PDF")
            XCTAssertEqual(document.numberOfPages, 1)
            XCTAssertEqual(document.page(at: 1)?.getBoxRect(.mediaBox).size, size)
        }
        XCTAssertTrue(PrintRenderer.fileName(.week, date: Date()).hasPrefix("Dayfold Week Plan 20"))
        XCTAssertTrue(PrintRenderer.fileName(.week, date: Date()).hasSuffix(".pdf"))
    }
    #endif
}
