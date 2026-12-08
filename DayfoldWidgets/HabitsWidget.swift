import AppIntents
import SwiftUI
import WidgetKit

/// Ticks a habit off from the widget, in the same way as a task: the widget shows it done at once and
/// leaves a note for the app, which owns the planner.
struct ToggleHabitIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick Off Habit"
    static let isDiscoverable = false

    @Parameter(title: "Habit") var habitID: String
    @Parameter(title: "Done") var isDone: Bool

    init() {}

    init(habitID: String, isDone: Bool) {
        self.habitID = habitID
        self.isDone = isDone
    }

    func perform() async throws -> some IntentResult {
        // Only for the day the widget is showing: a snapshot left over from yesterday is not today's list.
        guard var snapshot = WidgetSnapshot.load(), Calendar.current.isDateInToday(snapshot.day) else { return .result() }
        if snapshot.setHabitDone(isDone, habitID: habitID) { try? snapshot.write() }
        try? WidgetHabitToggle.queue(WidgetHabitToggle(habitID: habitID, isDone: isDone, day: snapshot.day))
        return .result()
    }
}

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayfoldHabits", provider: TodayProvider()) { entry in
            HabitsWidgetBody(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Habits")
        .description("Today's habits. Tick one off without opening the app.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct HabitsWidgetBody: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        HabitsWidgetView(entry: entry, isWide: family != .systemSmall)
    }
}

struct HabitsWidgetView: View {
    let entry: TodayEntry
    let isWide: Bool

    var body: some View {
        if let today = entry.today, let habits = today.habits {
            if habits.isEmpty {
                message("Add a habit in Dayfold to track it here")
            } else if isWide {
                wide(today, habits)
            } else {
                small(today, habits)
            }
        } else {
            message(entry.snapshot == nil ? "Open Dayfold to fill this in" : "Open Dayfold to see today's habits")
        }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "flame").font(.title2).foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private func header(_ snapshot: WidgetSnapshot, _ habits: [WidgetSnapshot.HabitItem]) -> some View {
        let done = habits.filter(\.isDone).count
        return HStack(alignment: .firstTextBaseline) {
            Text("Habits").font(.headline)
            Spacer(minLength: 4)
            if done == habits.count {
                Label("All done", systemImage: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(snapshot.accentColor)
            } else {
                Text("\(done) of \(habits.count)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func small(_ snapshot: WidgetSnapshot, _ habits: [WidgetSnapshot.HabitItem]) -> some View {
        let limit = habits.count > 4 ? 3 : 4
        return VStack(alignment: .leading, spacing: 7) {
            header(snapshot, habits)
            ForEach(habits.prefix(limit)) { habit in
                Button(intent: ToggleHabitIntent(habitID: habit.id, isDone: !habit.isDone)) {
                    HStack(spacing: 7) {
                        Image(systemName: habit.isDone ? "checkmark.circle.fill" : "circle")
                            .font(.body)
                            .foregroundStyle(Color(widgetHex: habit.colorHex))
                        Text(habit.name)
                            .font(.callout)
                            .lineLimit(1)
                            .foregroundStyle(habit.isDone ? .secondary : .primary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(habit.isDone ? "\(habit.name), done" : "Mark \(habit.name) as done")
            }
            if habits.count > limit {
                Text("and \(habits.count - limit) more").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func wide(_ snapshot: WidgetSnapshot, _ habits: [WidgetSnapshot.HabitItem]) -> some View {
        let limit = habits.count > 6 ? 5 : 6
        let shown = Array(habits.prefix(limit))
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return VStack(alignment: .leading, spacing: 8) {
            header(snapshot, habits)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                ForEach(shown) { habit in
                    let color = Color(widgetHex: habit.colorHex)
                    Button(intent: ToggleHabitIntent(habitID: habit.id, isDone: !habit.isDone)) {
                        HStack(spacing: 6) {
                            Image(systemName: habit.isDone ? "checkmark.circle.fill" : habit.symbol)
                                .font(.callout)
                                .frame(width: 18)
                            Text(habit.name).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer(minLength: 0)
                            if habit.streak > 1 {
                                HStack(spacing: 1) {
                                    Image(systemName: "flame.fill").font(.system(size: 8))
                                    Text("\(habit.streak)").font(.caption2.weight(.semibold))
                                }
                                .opacity(0.85)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .foregroundStyle(habit.isDone ? Color.white : color)
                        .background(habit.isDone ? color : color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(habit.isDone ? "\(habit.name), done" : "Mark \(habit.name) as done")
                }
                if habits.count > limit {
                    Text("and \(habits.count - limit) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
