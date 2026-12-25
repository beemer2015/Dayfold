import SwiftUI

struct UpcomingView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.isPhoneLayout) private var isPhone

    private var days: [Date] {
        let today = Date().startOfDay
        return (0..<7).map { today.addingDays($0) }
    }

    var body: some View {
        if isPhone { list } else { page }
    }

    private var page: some View {
        @Bindable var app = app
        return VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(title: "Upcoming", subtitle: "The next seven days") {
                Picker("Layout", selection: $app.upcomingAsBoard) {
                    Label("Board", systemImage: "rectangle.split.3x1").tag(true)
                    Label("List", systemImage: "list.bullet").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 18)

            if app.upcomingAsBoard {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(days, id: \.self) { BoardColumn(day: $0) }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 24)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                list
            }
        }
        .animation(.smooth(duration: 0.25), value: app.upcomingAsBoard)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if isPhone { ScreenHeader(title: "Upcoming", subtitle: "The next seven days") }
                ForEach(days, id: \.self) { day in
                    let events = store.events(on: day)
                    let tasks = store.tasks(on: day)
                    PlannerSection(title: heading(day), count: events.count + tasks.count) {
                        if events.isEmpty, tasks.isEmpty {
                            EmptyHint(text: "Nothing planned.")
                        } else {
                            ForEach(events) { EventRow(event: $0) }
                            ForEach(tasks) { TaskRow(task: $0, showDue: $0.hasTime) }
                        }
                    }
                }
            }
            .padding(.horizontal, isPhone ? 16 : 28)
            .padding(.top, isPhone ? 4 : 0)
            .padding(.bottom, 28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .swipeableRows()
        .followsSelectedTask()
    }

    private func heading(_ day: Date) -> String {
        "\(DayText.relative(day)) · \(day.formatted(.dateTime.day().month(.abbreviated)))"
    }
}

/// One day on the Upcoming board. Drop a task or event on it to move it to that day.
private struct BoardColumn: View {
    @Environment(PlannerStore.self) private var store
    let day: Date
    @State private var isTargeted = false

    var body: some View {
        let events = store.events(on: day)
        let tasks = store.tasks(on: day)
        let done = tasks.filter(\.isDone).count

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(DayText.relative(day))
                        .font(.headline)
                        .foregroundStyle(day.isToday ? Color.appAccent : Color.primary)
                    Text(day.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !tasks.isEmpty {
                    ProgressRing(fraction: Double(done) / Double(tasks.count))
                        .animation(.snappy(duration: 0.4), value: done)
                        .help("\(done) of \(tasks.count) tasks done")
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(events) { EventRow(event: $0, compact: true) }
                    if !events.isEmpty, !tasks.isEmpty {
                        Divider().padding(.vertical, 4).padding(.horizontal, 10)
                    }
                    ForEach(tasks) { TaskRow(task: $0, showFolder: false, compact: true) }
                    if events.isEmpty, tasks.isEmpty {
                        EmptyHint(text: "Nothing planned.", symbol: "sparkles")
                    }
                }
            }
            .scrollIndicators(.never)
            .followsSelectedTask()

            QuickEntryField(placeholder: "Add…", defaultDay: day)
        }
        .animation(.smooth(duration: 0.3), value: tasks)
        .animation(.smooth(duration: 0.3), value: events)
        .padding(8)
        .frame(width: 236)
        .frame(maxHeight: .infinity, alignment: .top)
        .cardBackground()
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.appAccent, lineWidth: 2)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            items.forEach { store.move(payload: $0, to: day) }
            return !items.isEmpty
        } isTargeted: { isTargeted = $0 }
    }
}
