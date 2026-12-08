import Foundation

/// Sample content for `--demo` launches and "Load sample data".
enum SampleData {
    static func make(now: Date = Date()) -> SavedState {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: today.addingDays(dayOffset)) ?? today
        }
        func day(_ offset: Int) -> Date { today.addingDays(offset) }

        let personal = PlannerCalendar(id: "cal-personal", name: "Personal", colorHex: "#0E9C8F")
        let work = PlannerCalendar(id: "cal-work", name: "Work", colorHex: "#0091FF")
        let family = PlannerCalendar(id: "cal-family", name: "Family", colorHex: "#D6409F")

        let inbox = Folder(id: "folder-inbox", name: "Inbox", colorHex: "#8D8D8D")
        let workList = Folder(id: "folder-work", name: "Work", colorHex: "#0091FF")
        let home = Folder(id: "folder-home", name: "Home", colorHex: "#30A46C")
        let errands = Folder(id: "folder-errands", name: "Errands", colorHex: "#F76B15")

        let events = [
            PlannerEvent(title: "Team stand-up", start: at(0, 9, 30), end: at(0, 9, 45), calendarID: work.id),
            PlannerEvent(title: "Design review", start: at(0, 11), end: at(0, 12), calendarID: work.id, location: "Room 4B"),
            PlannerEvent(title: "Dentist", start: at(0, 11, 30), end: at(0, 12, 15), calendarID: personal.id, location: "Harbour Dental"),
            PlannerEvent(title: "Lunch with Maya", start: at(0, 13), end: at(0, 14), calendarID: personal.id, location: "Café Luna"),
            PlannerEvent(title: "Focus: quarterly plan", start: at(0, 15), end: at(0, 16, 30), calendarID: work.id),
            PlannerEvent(title: "Sprint planning", start: at(1, 10), end: at(1, 11, 30), calendarID: work.id),
            PlannerEvent(title: "Yoga", start: at(1, 18), end: at(1, 19), calendarID: personal.id, repeatRule: .weekly),
            PlannerEvent(title: "Mum's birthday", start: day(2), end: day(2).addingTimeInterval(86_399), isAllDay: true, calendarID: family.id),
            PlannerEvent(title: "1:1 with Priya", start: at(2, 14), end: at(2, 14, 30), calendarID: work.id),
            PlannerEvent(title: "Dinner at Nonna's", start: at(2, 19), end: at(2, 21), calendarID: family.id),
            PlannerEvent(title: "Customer call — Acme", start: at(3, 16), end: at(3, 17), calendarID: work.id),
            PlannerEvent(title: "Farmers' market", start: at(5, 9), end: at(5, 10, 30), calendarID: personal.id),
            PlannerEvent(title: "Retro", start: at(-1, 15), end: at(-1, 16), calendarID: work.id),
        ]

        let tasks = [
            PlannerTask(title: "Renew car insurance", due: day(-1), priority: .high, folderID: home.id, tags: ["admin"], estimate: 30),
            PlannerTask(
                title: "Send Q4 budget draft", notes: "Finance wants it before the Thursday sync.", due: day(0), priority: .high,
                folderID: workList.id, tags: ["finance"],
                subtasks: [
                    Subtask(title: "Pull last quarter's actuals", isDone: true),
                    Subtask(title: "Update headcount plan"),
                    Subtask(title: "Review with Priya"),
                ],
                estimate: 90
            ),
            PlannerTask(title: "Book train tickets", due: at(0, 17), hasTime: true, priority: .medium, folderID: errands.id),
            PlannerTask(title: "Water the plants", due: day(0), isDone: true, completedAt: now, folderID: home.id),
            PlannerTask(title: "Reply to landlord", due: day(0), folderID: home.id, estimate: 15),
            PlannerTask(title: "Prepare sprint planning slides", due: day(1), priority: .medium, folderID: workList.id, estimate: 60),
            PlannerTask(title: "Pick up dry cleaning", due: day(1), folderID: errands.id),
            PlannerTask(title: "Wrap Mum's present", due: day(2), folderID: home.id, tags: ["family"]),
            PlannerTask(title: "Write release notes", due: day(3), priority: .low, folderID: workList.id, estimate: 45),
            PlannerTask(title: "Plan weekend hike", due: day(5), folderID: inbox.id, repeatRule: .weekly),
            PlannerTask(title: "Renew passport", due: day(21), folderID: errands.id, tags: ["admin"]),
            PlannerTask(title: "Read “Four Thousand Weeks”", folderID: inbox.id),
            // Things already done over the past week, so the Review screen has something to show.
            PlannerTask(title: "Book dentist appointment", due: day(-1), isDone: true, completedAt: at(-1, 10), folderID: home.id),
            PlannerTask(title: "Send meeting notes", due: day(-1), isDone: true, completedAt: at(-1, 16), folderID: workList.id),
            PlannerTask(title: "Order printer ink", due: day(-2), isDone: true, completedAt: at(-2, 12), folderID: errands.id),
            PlannerTask(title: "Review pull requests", due: day(-2), isDone: true, completedAt: at(-2, 15), folderID: workList.id),
            PlannerTask(title: "Call the plumber", due: day(-2), isDone: true, completedAt: at(-2, 18), folderID: home.id),
            PlannerTask(title: "Update team wiki", due: day(-3), isDone: true, completedAt: at(-3, 11), folderID: workList.id),
            PlannerTask(title: "Return library books", due: day(-4), isDone: true, completedAt: at(-4, 17), folderID: errands.id),
            PlannerTask(title: "Tidy the garage", due: day(-8), isDone: true, completedAt: at(-8, 14), folderID: home.id),
            PlannerTask(title: "File expenses", due: day(-9), isDone: true, completedAt: at(-9, 9), folderID: workList.id),
        ]

        var notes = [
            Note(
                title: "Kitchen refresh",
                body: """
                # Kitchen refresh

                Budget is **£2,400**, aiming to finish <mark>before the holidays</mark>.

                ## To do
                - [x] Measure the worktop
                - [x] Choose tile samples
                - [ ] Get two quotes for fitting
                - [ ] Order cabinet handles

                ## Ideas
                - Open shelving by the window
                - Warm white under-cabinet lights

                > Ask Sam about the <u>electrician</u> they used.
                """,
                icon: "🏠", tags: ["home"], isFavorite: true, updatedAt: now.addingTimeInterval(-3_600)
            ),
            Note(
                title: "Design review notes",
                body: """
                ## Decisions
                1. Ship the new onboarding to 10% first
                2. Keep the old settings page until January

                ## Follow-ups
                - [ ] Share the prototype link
                - [ ] Book usability sessions

                ```
                rollout: 10% → 50% → 100%
                ```
                """,
                icon: "💼", tags: ["work"], updatedAt: now.addingTimeInterval(-86_400)
            ),
            Note(
                title: "Reading list",
                body: "- Four Thousand Weeks\n- The Design of Everyday Things\n- A Philosophy of Software Design",
                icon: "📚", updatedAt: now.addingTimeInterval(-4 * 86_400)
            ),
        ]

        // The first note is a rich one; the others stay Markdown so both kinds are on show.
        notes[0].setRich(RichDocument(markdown: notes[0].body))

        func keys(_ offsets: [Int]) -> Set<String> { Set(offsets.map { day($0).dayKey }) }
        let habits = [
            Habit(name: "Read 20 minutes", symbol: "book", colorHex: "#6E56CF", completions: keys([-5, -4, -3, -2, -1])),
            Habit(name: "Stretch", symbol: "figure.walk", colorHex: "#30A46C", completions: keys([-6, -4, -2, -1, 0])),
            Habit(name: "Drink water", symbol: "drop", colorHex: "#0091FF", completions: keys([-3, -1])),
        ]

        // Focus sessions over the past few days, for the Review screen.
        func focused(_ title: String, _ dayOffset: Int, _ hour: Int, _ minutes: Int) -> FocusSession {
            FocusSession(taskID: tasks.first { $0.title == title }?.id, title: title, start: at(dayOffset, hour), minutes: minutes)
        }
        let focusSessions = [
            focused("Send Q4 budget draft", -2, 9, 50), focused("Send Q4 budget draft", -1, 9, 50),
            focused("Send Q4 budget draft", -1, 14, 25), focused("Review pull requests", -2, 14, 50),
            focused("Update team wiki", -3, 10, 25), focused("Prepare sprint planning slides", -1, 16, 25),
            focused("File expenses", -9, 9, 25), focused("Reply to landlord", 0, 8, 25),
        ]

        let templates = [
            TaskTemplate(name: "Trip packing", items: [
                .init(title: "Pack clothes", steps: ["Check the forecast", "Shoes", "Something warm"], estimate: 30),
                .init(title: "Pack toiletries", steps: ["Toothbrush", "Sunscreen", "Medication"], estimate: 15),
                .init(title: "Charge and pack electronics", steps: ["Phone charger", "Headphones", "Travel adapter"]),
                .init(title: "Check passports and tickets", priority: .high, tags: ["travel"]),
                .init(title: "Empty the fridge and take out the bins"),
                .init(title: "Water the plants"),
            ]),
            TaskTemplate(name: "Weekly reset", items: [
                .init(title: "Clear the inbox to zero", estimate: 30),
                .init(title: "Review next week's calendar", estimate: 15),
                .init(title: "Plan meals and write the shopping list", steps: ["Check the cupboards", "Order groceries"]),
                .init(title: "Tidy the desk"),
            ]),
        ]

        return SavedState(
            mode: .local,
            local: Collections(events: events, tasks: tasks, folders: [inbox, workList, home, errands], calendars: [personal, work, family]),
            notes: notes,
            habits: habits,
            focusSessions: focusSessions,
            templates: templates
        )
    }
}
