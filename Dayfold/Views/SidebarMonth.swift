import SwiftUI

/// A small month at the foot of the sidebar. Today is filled in, days with something planned carry
/// a dot, and a click opens the calendar on that day.
struct SidebarMonth: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var month = Date()
    /// Plain view state saved by hand, so opening and closing animates every time (see `MiniMonth`).
    @State private var isShown = UserDefaults.standard.object(forKey: SidebarMonth.shownKey) as? Bool ?? true
    private static let shownKey = "sidebarMonthShown"

    var body: some View {
        let calendar = Calendar.current
        let monthStart = calendar.dateInterval(of: .month, for: month)?.start ?? month.startOfDay
        let gridStart = monthStart.startOfWeek
        let days = (0..<42).map { gridStart.addingDays($0) }
        let planned = isShown ? store.plannedDays(in: DateInterval(start: gridStart, end: gridStart.addingDays(42))) : []
        let showsThisMonth = calendar.isDate(month, equalTo: Date(), toGranularity: .month)

        VStack(spacing: 4) {
            HStack(spacing: 2) {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { isShown.toggle() }
                    UserDefaults.standard.set(isShown, forKey: Self.shownKey)
                } label: {
                    HStack(spacing: 4) {
                        Text(month.formatted(.dateTime.month(.wide).year()))
                            .font(.subheadline.weight(.semibold))
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isShown ? 0 : -90))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isShown ? "Hide the month" : "Show the month")
                Spacer(minLength: 2)
                if isShown {
                    if !showsThisMonth {
                        Button("Today") { withAnimation(.smooth(duration: 0.25)) { month = Date() } }
                            .font(.caption)
                            .help("Back to this month")
                    }
                    Button { step(-1) } label: { Image(systemName: "chevron.left").touchTarget(7) }
                        .help("Previous month")
                    Button { step(1) } label: { Image(systemName: "chevron.right").touchTarget(7) }
                        .help("Next month")
                }
            }
            .buttonStyle(.borderless)

            if isShown {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(days[index].formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 2)
                VStack(spacing: 1) {
                    ForEach(0..<6, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                let day = days[row * 7 + column]
                                cell(
                                    day, inMonth: calendar.isDate(day, equalTo: monthStart, toGranularity: .month),
                                    isPlanned: planned.contains(day)
                                )
                            }
                        }
                    }
                }
                .periodNudge(monthStart, mode: 0)
                .clipped()
            }
        }
        // The month follows the calendar, so stepping through weeks there keeps the two in step.
        .onChange(of: app.calendarDate) { _, date in
            if !calendar.isDate(date, equalTo: month, toGranularity: .month) { month = date }
        }
        .onChange(of: month) { _, month in store.ensureEventsLoaded(around: month) }
    }

    private func cell(_ day: Date, inMonth: Bool, isPlanned: Bool) -> some View {
        let isToday = day.isToday
        // The day the calendar is showing, when the calendar is the screen in view.
        let isShowing = app.selection == .calendar && day.isSameDay(as: app.calendarDate)
        return Button {
            app.calendarDate = day
            app.selection = .calendar
        } label: {
            VStack(spacing: 1) {
                Text(day.formatted(.dateTime.day()))
                    .font(.caption.weight(isToday ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(textColor(day, inMonth: inMonth, isToday: isToday))
                    .frame(width: 20, height: 20)
                    .background(isToday ? Color.appAccent : Color.clear, in: Circle())
                    .overlay {
                        if isShowing, !isToday { Circle().strokeBorder(Color.appAccent, lineWidth: 1.5) }
                    }
                Circle()
                    .fill(isPlanned ? Color.appAccent : Color.clear)
                    .frame(width: 3, height: 3)
                    .opacity(inMonth ? 1 : 0.4)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (isPlanned ? ", has plans" : ""))
    }

    private func textColor(_ day: Date, inMonth: Bool, isToday: Bool) -> Color {
        if isToday { return .white }
        if !inMonth { return Color.secondary.opacity(0.5) }
        return Calendar.current.isDateInWeekend(day) ? .secondary : .primary
    }

    private func step(_ direction: Int) {
        withAnimation(.smooth(duration: 0.25)) {
            month = Calendar.current.date(byAdding: .month, value: direction, to: month) ?? month
        }
    }
}
