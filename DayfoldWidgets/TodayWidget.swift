import AppIntents
import SwiftUI
import WidgetKit

/// Ticks a task off from the widget. The widget shows it done straight away; the app, which owns the
/// planner, picks the request up from the shared folder and makes it so.
struct ToggleTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick Off Task"
    static let isDiscoverable = false

    @Parameter(title: "Task") var taskID: String
    @Parameter(title: "Done") var isDone: Bool

    init() {}

    init(taskID: String, isDone: Bool) {
        self.taskID = taskID
        self.isDone = isDone
    }

    func perform() async throws -> some IntentResult {
        if var snapshot = WidgetSnapshot.load(), snapshot.setDone(isDone, taskID: taskID) {
            try? snapshot.write()
        }
        try? WidgetToggle.queue(WidgetToggle(taskID: taskID, isDone: isDone))
        return .result()
    }
}

struct TodayEntry: TimelineEntry {
    let date: Date
    /// nil until Dayfold has run once and written what's on today.
    let snapshot: WidgetSnapshot?

    /// The snapshot, if it describes the day this entry is shown on.
    var today: WidgetSnapshot? {
        guard let snapshot, Calendar.current.isDate(snapshot.day, inSameDayAs: date) else { return nil }
        return snapshot
    }

    static let sample = TodayEntry(date: Date(), snapshot: WidgetSnapshot(
        day: Calendar.current.startOfDay(for: Date()),
        events: [
            .init(id: "1", title: "Team stand-up", start: Date().addingTimeInterval(1_800), end: Date().addingTimeInterval(2_700), isAllDay: false, colorHex: "#0091FF"),
            .init(id: "2", title: "Lunch with Maya", start: Date().addingTimeInterval(7_200), end: Date().addingTimeInterval(10_800), isAllDay: false, colorHex: "#0E9C8F"),
        ],
        tasks: [
            .init(id: "a", title: "Send budget draft", due: nil, hasTime: false, isOverdue: false, isDone: false, isImportant: true, colorHex: "#0091FF"),
            .init(id: "b", title: "Reply to landlord", due: nil, hasTime: false, isOverdue: false, isDone: false, isImportant: false, colorHex: "#30A46C"),
            .init(id: "c", title: "Water the plants", due: nil, hasTime: false, isOverdue: false, isDone: true, isImportant: false, colorHex: "#30A46C"),
        ],
        habitsDone: 1, habitsTotal: 3,
        habits: [
            .init(id: "h1", name: "Read 20 minutes", symbol: "book", colorHex: "#6E56CF", isDone: false, streak: 4),
            .init(id: "h2", name: "Stretch", symbol: "figure.cooldown", colorHex: "#30A46C", isDone: true, streak: 9),
            .init(id: "h3", name: "Drink water", symbol: "drop", colorHex: "#0091FF", isDone: false, streak: 0),
        ]
    ))
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview ? .sample : TodayEntry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.load()
        let calendar = Calendar.current
        let tomorrow = calendar.startOfDay(for: now).addingTimeInterval(86_400)
        // Redraw as each event starts and ends, so "next" stays true without the app's help.
        var moments: Set<Date> = [now]
        for event in snapshot?.events ?? [] where !event.isAllDay {
            for moment in [event.start, event.end] where moment > now && moment < tomorrow { moments.insert(moment) }
        }
        let entries = moments.sorted().map { TodayEntry(date: $0, snapshot: snapshot) } + [TodayEntry(date: tomorrow, snapshot: snapshot)]
        completion(Timeline(entries: entries, policy: .after(tomorrow.addingTimeInterval(60))))
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayfoldToday", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("What's left today: your next events and open tasks.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        if let today = entry.today {
            switch family {
            case .systemSmall: small(today)
            case .systemMedium: wide(today, eventLimit: 2, taskLimit: 3)
            default: wide(today, eventLimit: 4, taskLimit: 7)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "sun.max").font(.title2).foregroundStyle(.secondary)
                Text(entry.snapshot == nil ? "Open Dayfold to fill this in" : "Open Dayfold to see today")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func accent(_ snapshot: WidgetSnapshot) -> Color { snapshot.accentColor }

    /// Events that haven't finished yet, soonest first; all-day ones last.
    private func upcoming(_ snapshot: WidgetSnapshot) -> [WidgetSnapshot.Event] {
        snapshot.events.filter { $0.isAllDay || $0.end > entry.date }.sorted { a, b in
            if a.isAllDay != b.isAllDay { return !a.isAllDay }
            return a.start < b.start
        }
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        let open = snapshot.openTasks
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                ring(snapshot, size: 44)
                Spacer()
                Text(entry.date, format: .dateTime.weekday(.abbreviated).day())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(open.isEmpty ? "No tasks left" : open.count == 1 ? "1 task left" : "\(open.count) tasks left")
                .font(.headline)
            if let next = upcoming(snapshot).first {
                Text(next.isAllDay ? next.title : "\(next.start.formatted(date: .omitted, time: .shortened)) \(next.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                Text("Nothing more on the calendar").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func wide(_ snapshot: WidgetSnapshot, eventLimit: Int, taskLimit: Int) -> some View {
        let events = upcoming(snapshot)
        let open = snapshot.openTasks
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ring(snapshot, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.date, format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline)
                    Text(open.isEmpty ? "No tasks left" : open.count == 1 ? "1 task left" : "\(open.count) tasks left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(events.prefix(eventLimit)) { event in
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(widgetHex: event.colorHex)).frame(width: 3, height: 15)
                        Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(event.title).font(.callout).lineLimit(1)
                    }
                }
                ForEach(open.prefix(taskLimit)) { task in
                    HStack(spacing: 7) {
                        Button(intent: ToggleTaskIntent(taskID: task.id, isDone: true)) {
                            Image(systemName: "circle").font(.callout).foregroundStyle(Color(widgetHex: task.colorHex))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mark \(task.title) as done")
                        Text(task.title).font(.callout).lineLimit(1)
                        if task.isImportant { Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.red) }
                        if task.isOverdue { Text("Overdue").font(.caption2).foregroundStyle(.red) }
                    }
                }
                let hidden = max(0, events.count - eventLimit) + max(0, open.count - taskLimit)
                if hidden > 0 {
                    Text("and \(hidden) more").font(.caption).foregroundStyle(.secondary)
                } else if events.isEmpty, open.isEmpty {
                    Text("Nothing left for today.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func ring(_ snapshot: WidgetSnapshot, size: CGFloat) -> some View {
        let total = snapshot.totalCount
        let fraction = total == 0 ? 0 : Double(snapshot.doneCount) / Double(total)
        return ZStack {
            Circle().stroke(accent(snapshot).opacity(0.18), lineWidth: size * 0.12)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(accent(snapshot), style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if total > 0, snapshot.doneCount == total {
                Image(systemName: "checkmark").font(.system(size: size * 0.34, weight: .bold)).foregroundStyle(accent(snapshot))
            } else {
                Text("\(snapshot.doneCount)").font(.system(size: size * 0.36, weight: .bold, design: .rounded))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("\(snapshot.doneCount) of \(total) done today")
    }
}

extension WidgetSnapshot {
    /// The accent colour chosen in Dayfold's settings.
    var accentColor: Color {
        switch accent {
        case "blue": .blue
        case "indigo": .indigo
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "orange": .orange
        case "green": .green
        case "graphite": .gray
        default: Color(red: 0.047, green: 0.541, blue: 0.510)
        }
    }
}

extension Color {
    /// "#RRGGBB" to a colour; grey if the text isn't one.
    init(widgetHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = .gray
            return
        }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
