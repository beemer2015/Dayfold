import SwiftUI

/// Under the day's summary: how much room today still has, and how full the coming week is. Once the
/// planning hours are over it looks at tomorrow instead.
struct DayLoadCard: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @AppStorage("planStartHour") private var startHour = 9
    @AppStorage("planEndHour") private var endHour = 18
    let now: Date

    private var hours: PlanningHours { PlanningHours(start: startHour, end: endHour) }

    var body: some View {
        let day = hours.nextDay(now: now)
        let week = (0..<7).map { store.load(on: day.addingDays($0), hours: hours, now: now) }
        // Side by side where there is room for it, one above the other in a narrow window.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 20) {
                room(week[0]).frame(minWidth: 330, idealWidth: 330, maxWidth: .infinity)
                Divider()
                upcoming(week).frame(width: 320)
            }
            VStack(alignment: .leading, spacing: 14) {
                room(week[0])
                Divider()
                upcoming(week)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .cardBackground(cornerRadius: 16)
    }

    // MARK: Room left

    private func room(_ load: DayLoad) -> some View {
        let isToday = load.day.isSameDay(as: now)
        let isOver = load.over > 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(isToday ? "Room left today" : "Room tomorrow").font(.headline)
                Spacer(minLength: 8)
                if !store.showsLoading {
                    Text(isOver ? "\(DayText.duration(minutes: load.over)) too much" : "\(DayText.duration(minutes: load.free)) free")
                        .fontWeight(.semibold)
                        .foregroundStyle(isOver ? Color.red : freeColor)
                        .contentTransition(.numericText())
                }
            }
            bar(load)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    keys(load)
                    Spacer(minLength: 0)
                    hoursMenu(isToday: isToday)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 14) { keys(load) }
                    hoursMenu(isToday: isToday)
                }
            }
            .font(.caption)
            Text(store.showsLoading ? "Loading…" : verdict(load, isToday: isToday))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .animation(.smooth(duration: 0.3), value: load)
    }

    private func verdict(_ load: DayLoad, isToday: Bool) -> String {
        if load.over > 0 { return "More than fits. Move something to another day, or shorten it." }
        if load.planned == 0 { return isToday ? "Nothing planned for the rest of the day." : "Nothing planned yet." }
        if let task = store.taskWithoutGap(on: load.day, hours: hours, now: now) {
            return "No gap is long enough for “\(task.title)” (\(DayText.duration(minutes: task.estimate ?? PlannerTask.defaultMinutes)))."
        }
        let list = isToday ? "today's" : "tomorrow's"
        return store.hasWaitingTasks(on: load.day, now: now)
            ? "There is room for everything on \(list) list." : "Everything on \(list) list has its time."
    }

    /// The accent, unless that is red too: time to spare must not look like a warning.
    private var freeColor: Color { AccentChoice.current == .red ? .primary : .appAccent }

    /// Blue, as events are in the summary above, unless that is the colour tasks have.
    private var eventColor: Color { [.blue, .indigo].contains(AccentChoice.current) ? .orange : .blue }

    private func bar(_ load: DayLoad) -> some View {
        GeometryReader { geometry in
            let whole = Double(max(load.hours, load.planned, 1))
            HStack(spacing: 2) {
                if load.events > 0 {
                    Capsule().fill(eventColor).frame(width: max(4, geometry.size.width * Double(load.events) / whole - 2))
                }
                if load.tasks > 0 {
                    Capsule().fill(Color.appAccent).frame(width: max(4, geometry.size.width * Double(load.tasks) / whole - 2))
                }
                Spacer(minLength: 0)
            }
            .background(Color.secondary.opacity(0.15), in: Capsule())
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func keys(_ load: DayLoad) -> some View {
        key(eventColor, "Events", load.events)
        key(.appAccent, "Tasks", load.tasks)
    }

    private func key(_ color: Color, _ title: String, _ minutes: Int) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(.secondary)
            Text(DayText.duration(minutes: minutes)).fontWeight(.medium)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    /// The hours all of this goes by, which are the ones Plan My Day uses. They can be changed right here.
    private func hoursMenu(isToday: Bool) -> some View {
        Menu {
            Picker("Day Starts", selection: $startHour) {
                ForEach(5..<max(6, endHour), id: \.self) { Text(hourText($0)).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Day Ends", selection: $endHour) {
                ForEach(min(23, startHour + 1)...23, id: \.self) { Text(hourText($0)).tag($0) }
            }
            .pickerStyle(.menu)
        } label: {
            Text(isToday ? "until \(hourText(endHour))" : "\(hourText(startHour)) to \(hourText(endHour))")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .fixedSize()
        .help("The hours tasks are planned into. Click to change them; Plan My Day uses the same.")
    }

    private func hourText(_ hour: Int) -> String {
        DayText.time(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? now)
    }

    // MARK: The coming week

    private func upcoming(_ week: [DayLoad]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Next 7 days").font(.headline)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(week) { dayBar($0) }
            }
        }
    }

    private func dayBar(_ load: DayLoad) -> some View {
        let isToday = load.day.isSameDay(as: now)
        let height = 34.0
        // Against the hours there are: for today, those still to come.
        let share = min(1, Double(load.planned) / Double(max(1, load.hours)))
        let name = isToday ? "Today" : load.day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let planned = load.planned == 0 ? "nothing planned" : "\(DayText.duration(minutes: load.planned)) planned"
        // Today counts what is still to come.
        let span = isToday ? "until \(hourText(endHour))" : "between \(hourText(startHour)) and \(hourText(endHour))"
        return Button {
            app.calendarDate = load.day
            app.calendarMode = .day
            app.selection = .calendar
        } label: {
            VStack(spacing: 3) {
                Text(load.planned == 0 ? "–" : shortHours(load.planned))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(load.over > 0 ? Color.red : .secondary)
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.13))
                    RoundedRectangle(cornerRadius: 5)
                        .fill(load.over > 0 ? Color.red.opacity(0.8) : Color.appAccent.opacity(isToday ? 1 : 0.55))
                        .frame(height: load.planned == 0 ? 0 : max(4, height * share))
                        .overlay {
                            // Not by its colour alone, which may be the accent's.
                            if load.over > 0 { Image(systemName: "exclamationmark").font(.caption.bold()).foregroundStyle(.white) }
                        }
                }
                .frame(height: height)
                Text(load.day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? Color.appAccent : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(name): \(planned) \(span). Click to open the day.")
        .accessibilityLabel("\(name), \(planned)\(load.over > 0 ? ", more than fits" : "")")
    }

    private func shortHours(_ minutes: Int) -> String {
        let hours = (Double(minutes) / 6).rounded() / 10
        return hours.formatted(.number.precision(.fractionLength(hours == hours.rounded() ? 0 : 1))) + "h"
    }
}
