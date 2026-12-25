import SwiftUI

struct HabitsView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.isPhoneLayout) private var isPhone
    @State private var name = ""
    @State private var symbol = Palette.habitSymbols[0]
    @State private var colorHex = Palette.hexes[4]

    private var week: [Date] {
        let today = Date().startOfDay
        return (0..<7).map { today.addingDays($0 - 6) }
    }

    var body: some View {
        let doneToday = store.habits.filter { $0.isDone(on: Date()) }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScreenHeader(
                    title: "Habits",
                    subtitle: store.habits.isEmpty ? "Small things, done daily" : "\(doneToday) of \(store.habits.count) done today"
                )

                if store.habits.isEmpty {
                    EmptyHint(text: "No habits yet. Add your first one below.")
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            if !isPhone { Spacer() }
                            ForEach(week, id: \.self) { day in
                                Text(day.formatted(.dateTime.weekday(.narrow)))
                                    .font(.caption.weight(day.isToday ? .bold : .regular))
                                    .foregroundStyle(day.isToday ? Color.appAccent : Color.secondary)
                                    .frame(width: isPhone ? nil : 34)
                                    .frame(maxWidth: isPhone ? .infinity : nil)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)

                        ForEach(store.habits) { habit in
                            HabitRow(habit: habit, week: week)
                            if habit.id != store.habits.last?.id { Divider().padding(.leading, 14) }
                        }
                    }
                    .padding(.vertical, 10)
                    .cardBackground()
                }

                addForm
            }
            .screenPadding()
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New habit").font(.headline)
            HStack(spacing: 10) {
                Menu {
                    ForEach(Palette.habitSymbols, id: \.self) { option in
                        Button {
                            symbol = option
                        } label: {
                            Label(option.replacingOccurrences(of: ".", with: " "), systemImage: option)
                        }
                    }
                } label: {
                    Image(systemName: symbol).foregroundStyle(Color(hex: colorHex)).frame(width: 20)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Choose an icon")

                TextField("Name, for example “Read 20 minutes”", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ColorSwatches(selection: $colorHex)
        }
        .padding(16)
        .cardBackground()
    }

    private func add() {
        store.addHabit(name: name, symbol: symbol, colorHex: colorHex)
        name = ""
    }
}

private struct HabitRow: View {
    @Environment(PlannerStore.self) private var store
    let habit: Habit
    let week: [Date]
    @Environment(\.isPhoneLayout) private var isPhone
    #if os(macOS)
    private let symbolWidth: CGFloat = 30
    #else
    /// Grows with the text, as the symbol does.
    @ScaledMetric(relativeTo: .title3) private var symbolWidth: CGFloat = 30
    #endif

    var body: some View {
        Group {
            if isPhone {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 0) {
                        name
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 0) { days }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            } else {
                HStack(spacing: 0) {
                    name
                    Spacer(minLength: 12)
                    days
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .contextMenu {
            Button("Delete Habit", role: .destructive) { store.deleteHabit(habit.id) }
        }
    }

    @ViewBuilder
    private var name: some View {
        let streak = habit.streak()
        Image(systemName: habit.symbol)
            .font(.title3)
            .foregroundStyle(habit.color)
            .frame(width: symbolWidth, alignment: .leading)
        VStack(alignment: .leading, spacing: 1) {
            Text(habit.name)
            Label(streak == 1 ? "1 day streak" : "\(streak) day streak", systemImage: "flame.fill")
                .font(.caption)
                .foregroundStyle(streak > 0 ? Color.orange : Color.secondary)
                // The flame jumps and the number rolls when the streak grows.
                .symbolEffect(.bounce, value: streak)
                .contentTransition(.numericText(value: Double(streak)))
        }
    }

    private var days: some View {
        ForEach(week, id: \.self) { day in
            let done = habit.isDone(on: day)
            Button {
                withAnimation(.snappy(duration: 0.25)) { store.toggleHabit(habit.id, on: day) }
            } label: {
                ZStack {
                    Circle().fill(done ? habit.color : habit.color.opacity(0.12))
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: isPhone ? 30 : 24, height: isPhone ? 30 : 24)
                .overlay {
                    if day.isToday { Circle().strokeBorder(habit.color, lineWidth: 1.5).padding(-3) }
                }
                .frame(width: isPhone ? nil : 34, height: isPhone ? 40 : 34)
                .frame(maxWidth: isPhone ? .infinity : nil)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(DayText.relative(day)): \(done ? "done" : "not done")")
            #if os(iOS)
            .accessibilityLabel("\(habit.name), \(DayText.relative(day))")
            .accessibilityValue(done ? "Done" : "Not done")
            #endif
        }
    }
}
