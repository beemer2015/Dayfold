import XCTest
@testable import Dayfold

/// Apple Notes import, backup and restore, the Shortcuts actions, and the small appearance types.
@MainActor
final class NewFeatureTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() async throws {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        IntentContext.store = nil
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dayfold-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private func makeStore(_ seed: SavedState = SavedState(mode: .local)) -> PlannerStore { PlannerStore(fileURL: nil, seed: seed) }

    // MARK: Apple Notes HTML

    func testNotesHTMLKeepsHeadingsListsAndInlineStyles() {
        let html = """
        <div><h1>Trip</h1></div>
        <div>Pack the <b>blue</b> bag and <i>both</i> chargers</div>
        <div><br></div>
        <ul>
        <li>Passport</li>
        <li><u>Tickets</u></li>
        </ul>
        <ol><li>Check in</li><li>Board</li></ol>
        <h2>Later</h2>
        <div><strike>Old plan</strike> <tt>code</tt></div>
        """
        let blocks = NotesHTML.document(from: html).blocks
        XCTAssertEqual(blocks.map(\.kind), [.heading1, .paragraph, .paragraph, .bullet, .bullet, .numbered, .numbered, .heading2, .paragraph])
        XCTAssertEqual(blocks.map(\.text), ["Trip", "Pack the blue bag and both chargers", "", "Passport", "Tickets", "Check in", "Board", "Later", "Old plan code"])
        XCTAssertEqual(blocks[1].runs, [RichRun("Pack the "), RichRun("blue", .bold), RichRun(" bag and "), RichRun("both", .italic), RichRun(" chargers")])
        XCTAssertEqual(blocks[4].runs, [RichRun("Tickets", .underline)])
        XCTAssertEqual(blocks[8].runs, [RichRun("Old plan", .strikethrough), RichRun(" "), RichRun("code", .code)])
    }

    func testNotesHTMLDropsRepeatedTitleAndKeepsLinks() {
        let html = "<div>Garden plan</div><div><br></div><div>See <a href=\"https://example.com/a?b=1&amp;c=2\">the guide</a> &amp; notes&nbsp;here</div><div><br></div><div><br></div>"
        let blocks = NotesHTML.document(from: html, droppingTitle: "Garden plan").blocks
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].text, "See the guide & notes here")
        XCTAssertEqual(blocks[0].runs[1], RichRun("the guide", link: "https://example.com/a?b=1&c=2"))
    }

    func testNotesHTMLIgnoresPicturesStylesAndBrokenMarkup() {
        let html = "<style>p { color: red }</style><div>Before<img src=\"data:image/png;base64,AAAA\"/> after</div><!-- hidden --><div>Tail &unknown; &#233; &#x1F600; <b>open"
        let blocks = NotesHTML.document(from: html).blocks
        XCTAssertEqual(blocks.map(\.text), ["Before after", "Tail &unknown; é 😀 open"])
        XCTAssertEqual(blocks[1].runs.last, RichRun("open", .bold))
        XCTAssertTrue(NotesHTML.document(from: "").blocks.isEmpty)
        XCTAssertTrue(NotesHTML.document(from: "<div><br></div>").blocks.isEmpty)
    }

    func testNotesHTMLLineBreaksInsideOneBlockBecomeSeparateLines() {
        let blocks = NotesHTML.document(from: "<div>one<br>two<br></div><blockquote>quoted</blockquote>").blocks
        XCTAssertEqual(blocks.map(\.text), ["one", "two", "quoted"])
        XCTAssertEqual(blocks.last?.kind, .quote)
    }

    // MARK: Apple Notes import

    #if os(macOS) // Only the Mac can read Apple Notes.
    func testImportingAnAppleNoteCreatesARichNoteOnce() throws {
        let store = makeStore()
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let summary = AppleNoteSummary(id: "x-coredata://abc/p1", title: "Packing list", folder: "Notes", modified: modified, isLocked: false)
        let html = "<div><h1>Packing list</h1></div><ul><li>Passport</li><li>Chargers</li></ul>"

        let note = try XCTUnwrap(store.importAppleNote(summary, html: html))
        XCTAssertEqual(note.title, "Packing list")
        XCTAssertEqual(note.rich?.blocks.map(\.text), ["Passport", "Chargers"])
        XCTAssertEqual(note.rich?.blocks.map(\.kind), [.bullet, .bullet])
        XCTAssertTrue(note.body.contains("Passport"))
        XCTAssertEqual(note.updatedAt, modified)
        XCTAssertEqual(store.importedAppleNoteIDs, ["x-coredata://abc/p1"])

        XCTAssertNil(store.importAppleNote(summary, html: html), "the same Apple note is not copied twice")
        XCTAssertEqual(store.notes.count, 1)
    }

    func testSampleSourceImportsEveryUnlockedNote() throws {
        let store = makeStore()
        let source = AppleNotesSource.sample
        for summary in try source.list() where !summary.isLocked {
            XCTAssertNotNil(store.importAppleNote(summary, html: try source.html(summary.id)))
        }
        XCTAssertEqual(store.notes.count, 3)
        XCTAssertTrue(store.notes.allSatisfy { $0.rich?.isBlank == false })
    }
    #endif

    func testNotesSavedBeforeImportExistedStillLoad() throws {
        let old = #"{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","title":"Old","body":"text","icon":"📝","tags":[],"isFavorite":false,"createdAt":0,"updatedAt":0}"#
        let note = try JSONDecoder().decode(Note.self, from: Data(old.utf8))
        XCTAssertNil(note.importedFrom)
        XCTAssertEqual(note.body, "text")
    }

    // MARK: Backup

    func testBackupWritesStateNotesAndRecordingsAndReadsBack() throws {
        let parent = try makeFolder()
        let recordings = try makeFolder()
        try Data("audio".utf8).write(to: recordings.appendingPathComponent("a.m4a"))

        var state = SampleData.make()
        state.notes[0].title = "Plans: 2026/27"
        state.notes[1].title = "Plans: 2026/27"
        state.notes[0].recordings = [NoteRecording(fileName: "a.m4a", duration: 3), NoteRecording(fileName: "missing.m4a", duration: 1)]

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let result = try Backup.write(state, recordings: recordings, to: parent, now: now)
        XCTAssertTrue(result.folder.lastPathComponent.hasPrefix("Dayfold Backup "))
        XCTAssertEqual(result.summary.notes, state.notes.count)
        XCTAssertEqual(result.summary.habits, state.habits.count)
        XCTAssertEqual(result.summary.recordings, 1, "only audio that exists is copied")

        let files = FileManager.default
        let noteFiles = try files.contentsOfDirectory(atPath: result.folder.appendingPathComponent("Notes").path).sorted()
        XCTAssertEqual(noteFiles.count, state.notes.count)
        XCTAssertTrue(noteFiles.contains("Plans  2026 27.md"))
        XCTAssertTrue(noteFiles.contains("Plans  2026 27 2.md"))
        let markdown = try String(contentsOf: result.folder.appendingPathComponent("Notes/Plans  2026 27.md"), encoding: .utf8)
        XCTAssertTrue(markdown.hasPrefix("# Plans: 2026/27\n"))
        XCTAssertTrue(files.fileExists(atPath: result.folder.appendingPathComponent("Recordings/a.m4a").path))

        let read = try Backup.read(result.folder)
        XCTAssertEqual(read.notes, state.notes)
        XCTAssertEqual(read.habits, state.habits)
        XCTAssertEqual(read.local.tasks, state.local.tasks)

        // A second backup in the same minute gets its own folder.
        let second = try Backup.write(state, recordings: nil, to: parent, now: now)
        XCTAssertNotEqual(second.folder, result.folder)

        let restoredAudio = try makeFolder()
        XCTAssertEqual(Backup.restoreRecordings(from: result.folder, into: restoredAudio), 1)
        XCTAssertEqual(Backup.restoreRecordings(from: result.folder, into: restoredAudio), 0, "files already there are left alone")
    }

    func testReadingAFolderThatIsNotABackupFails() throws {
        XCTAssertThrowsError(try Backup.read(try makeFolder())) { error in
            XCTAssertEqual(error.localizedDescription, Backup.Problem.notABackup.localizedDescription)
        }
    }

    func testRestoreReplacesLocalDataAndKeepsStorageChoice() {
        let store = makeStore()
        store.addNote(title: "Scratch")
        store.addHabit(name: "Old habit", symbol: "leaf", colorHex: "#30A46C")
        XCTAssertEqual(store.savedState.notes.map(\.title), ["Scratch"])

        let backup = SampleData.make()
        store.restore(backup)
        XCTAssertEqual(store.notes, backup.notes)
        XCTAssertEqual(store.habits, backup.habits)
        XCTAssertEqual(store.tasks, backup.local.tasks)
        // What is stored keeps a repeating event once; what is shown has a copy per occurrence.
        XCTAssertEqual(store.savedState.local.events, backup.local.events)
        XCTAssertEqual(Set(store.events.map(\.title)), Set(backup.local.events.map(\.title)))
        XCTAssertEqual(store.mode, .local)
        XCTAssertEqual(store.savedState.local.tasks, backup.local.tasks)
    }

    func testRestoreWritesASafetyCopyOfTheCurrentFile() throws {
        let folder = try makeFolder()
        let file = folder.appendingPathComponent("planner.json")
        let store = PlannerStore(fileURL: file)
        store.useLocal()
        store.addNote(title: "Keep me")
        store.flush()

        store.restore(SampleData.make())
        store.flush()
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let copy = try XCTUnwrap(names.first { $0.hasPrefix("planner-before-restore-") })
        let kept = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: folder.appendingPathComponent(copy)))
        XCTAssertEqual(kept.notes.map(\.title), ["Keep me"])
        let current = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: file))
        XCTAssertEqual(current.notes.count, SampleData.make().notes.count)
    }

    // MARK: Shortcuts actions

    func testAddIntentCreatesWhatTheLineDescribes() async throws {
        let store = makeStore()
        IntentContext.store = store
        let intent = AddToDayfoldIntent()
        intent.text = "Call the bank tomorrow 3pm !high"
        _ = try await intent.perform()
        let task = try XCTUnwrap(store.tasks.first { $0.title == "Call the bank" })
        XCTAssertEqual(task.priority, .high)
        XCTAssertTrue(task.hasTime)

        intent.text = "   "
        do {
            _ = try await intent.perform()
            XCTFail("an empty line adds nothing")
        } catch {}
    }

    func testNoteIntentAndNotReadyError() async throws {
        let intent = AddNoteToDayfoldIntent()
        intent.noteTitle = "Gift ideas"
        intent.text = "A good pen"
        do {
            _ = try await intent.perform()
            XCTFail("with no store the action reports that Dayfold isn't ready")
        } catch {}

        let store = makeStore()
        IntentContext.store = store
        _ = try await intent.perform()
        let note = try XCTUnwrap(store.notes.first { $0.title == "Gift ideas" })
        XCTAssertTrue(note.searchText.contains("A good pen"))
    }

    func testTodaySummaryReadsNaturally() {
        let empty = makeStore()
        XCTAssertEqual(TodaySummary.text(store: empty, now: Date()), "No events today, no tasks left.")

        let store = makeStore(SampleData.make())
        let text = TodaySummary.text(store: store, now: Date().startOfDay)
        XCTAssertTrue(text.contains("events today"))
        XCTAssertTrue(text.contains("next is "))
        XCTAssertTrue(text.contains("habits done"))
        XCTAssertTrue(text.hasSuffix("."))
    }

    // MARK: Widgets

    #if os(macOS) // The widgets are only on the Mac so far.
    func testWidgetSnapshotDescribesTodayAndSurvivesARoundTrip() throws {
        let store = makeStore(SampleData.make())
        let now = Date()
        let snapshot = WidgetSnapshot.make(from: store, now: now, accent: "purple")
        XCTAssertEqual(snapshot.day, now.startOfDay)
        XCTAssertEqual(snapshot.events.count, store.events(on: now).count)
        XCTAssertEqual(snapshot.tasks.count, store.tasks(on: now).count + store.overdueTasks.count)
        XCTAssertEqual(snapshot.tasks.filter(\.isOverdue).count, store.overdueTasks.count)
        XCTAssertEqual(snapshot.habitsTotal, store.habits.count)
        XCTAssertEqual(snapshot.accent, "purple")
        XCTAssertEqual(snapshot.totalCount, snapshot.tasks.count + snapshot.habitsTotal)
        XCTAssertEqual(snapshot.openTasks.count, snapshot.tasks.filter { !$0.isDone }.count)

        let file = try makeFolder().appendingPathComponent("nested/today.json")
        try snapshot.write(to: file)
        XCTAssertEqual(WidgetSnapshot.load(from: file), snapshot)
        XCTAssertNil(WidgetSnapshot.load(from: file.deletingLastPathComponent().appendingPathComponent("missing.json")))
    }

    func testWidgetSnapshotLivesOutsideTheAppContainer() {
        let path = WidgetSnapshot.fileURL.path
        XCTAssertTrue(path.hasSuffix("/Library/Application Support/Dayfold Widget/today.json"))
        XCTAssertFalse(path.contains("/Library/Containers/"), "the widget extension can't read the app's own container")
    }
    #endif

    // MARK: Appearance and shortcuts

    func testAppearanceChoicesHaveSensibleDefaults() {
        XCTAssertEqual(AccentChoice.standard, .teal)
        XCTAssertEqual(Set(AccentChoice.allCases.map(\.label)).count, AccentChoice.allCases.count)
        XCTAssertLessThan(RowDensity.compact.rowPadding, RowDensity.comfortable.rowPadding)
        XCTAssertFalse(RowDensity.compact.showsDetails)
        #if os(macOS) // The shortcut that works in every app is a Mac thing.
        XCTAssertEqual(CaptureShortcut(rawValue: "nonsense"), nil)
        XCTAssertEqual(CaptureShortcut.allCases.first, .off)
        XCTAssertEqual(Set(CaptureShortcut.allCases.map(\.label)).count, CaptureShortcut.allCases.count)
        #endif
    }

    func testCalendarStepsByTheViewShowing() {
        let app = AppState()
        let start = Date(timeIntervalSince1970: 1_800_000_000).startOfDay
        app.calendarDate = start
        app.calendarMode = .week
        app.stepCalendar(1)
        XCTAssertEqual(app.calendarDate, start.addingDays(7))
        app.calendarMode = .threeDay
        app.stepCalendar(-1)
        XCTAssertEqual(app.calendarDate, start.addingDays(4))
        app.calendarMode = .day
        app.stepCalendar(-1)
        XCTAssertEqual(app.calendarDate, start.addingDays(3))
    }
}
