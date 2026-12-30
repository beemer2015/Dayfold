import SwiftUI

/// The project over the days: under each phase a bar for every task, from its first day to its last. Drag
/// a bar to move the task, or one of its ends to start or finish it on another day.
struct ProjectRoadmap: View {
    let project: Project
    let phases: [PhaseOutline]
    @State private var scroll = RoadmapScroll()
    @State private var position = ScrollPosition(edge: .leading)

    fileprivate static let rowHeight: CGFloat = 34

    var body: some View {
        GeometryReader { page in
            let names = min(250, max(170, page.size.width * 0.27))
            let room = page.size.width - 56 - names
            let tasks = phases.flatMap(\.tasks)
            let scale = RoadmapScale(days: tasks.span, finish: project.finish, today: Date(), room: room)
            let rows = CGFloat(phases.count + tasks.count) * Self.rowHeight + 8
            VStack(spacing: 0) {
                RoadmapDays(scale: scale, room: room, scroll: scroll).padding(.leading, names)
                Divider()
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) { ForEach(phases) { PhaseNames(project: project, outline: $0) } }
                            .frame(width: names)
                        ScrollView(.horizontal) {
                            // Down to the bottom of the page, however few the rows.
                            chart(scale, height: max(rows, page.size.height - RoadmapDays.height - 25))
                        }
                        .scrollPosition($position)
                        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in scroll.x = x }
                    }
                    .animation(.smooth(duration: 0.3), value: phases)
                }
                .followsSelectedTask()
            }
            .overlay {
                if tasks.span == nil {
                    Text(tasks.isEmpty ? "Add tasks on the board or in the list. Those with a due date show here." : "Give a task a due date and it shows here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .cardBackground(cornerRadius: 10)
                        .padding(.horizontal, 14)
                        .padding(.leading, names)
                }
            }
            .cardBackground(cornerRadius: 14)
            .clipShape(.rect(cornerRadius: 14))
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
            // Opens at today, with the last few days still in sight.
            .onAppear { position.scrollTo(x: max(0, scale.x(Date()) - 3 * scale.dayWidth)) }
        }
    }

    private func chart(_ scale: RoadmapScale, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<scale.count, id: \.self) { index in
                if Calendar.current.isDateInWeekend(scale.date(index)) {
                    Rectangle().fill(Color.secondary.opacity(0.08))
                        .frame(width: scale.dayWidth)
                        .offset(x: CGFloat(index) * scale.dayWidth)
                }
            }
            Rectangle().fill(Color.appAccent)
                .frame(width: 1.5)
                .offset(x: scale.x(Date()) + scale.dayWidth / 2 - 0.75)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(phases) { outline in
                    PhaseBar(outline: outline, scale: scale).frame(height: Self.rowHeight)
                    ForEach(outline.tasks) { TaskBar(task: $0, color: outline.phase.color, scale: scale) }
                }
            }
        }
        .frame(width: scale.width, height: height, alignment: .topLeading)
    }
}

/// How far the days are scrolled. Kept apart from the page, so that scrolling draws only the row of days
/// anew and not every bar.
@Observable
private final class RoadmapScroll {
    var x: CGFloat = 0
}

/// The row of days above the bars. It stays put while the rows scroll, and draws only the days in sight.
private struct RoadmapDays: View {
    let scale: RoadmapScale
    let room: CGFloat
    let scroll: RoadmapScroll

    static let height: CGFloat = 60

    var body: some View {
        let from = max(0, Int(scroll.x / scale.dayWidth))
        let days = from..<max(from, min(scale.count, from + Int(room / scale.dayWidth) + 2))
        ZStack(alignment: .topLeading) {
            ForEach(days, id: \.self) { index in
                let day = scale.date(index)
                VStack(spacing: 1) {
                    Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.tertiary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.caption.weight(day.isToday ? .bold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(day.isToday ? Color.white : .secondary)
                        .frame(width: 22, height: 18)
                        .background(day.isToday ? Color.appAccent : .clear, in: Capsule())
                }
                .frame(width: scale.dayWidth)
                .offset(x: CGFloat(index) * scale.dayWidth - scroll.x, y: 21)
            }
            ForEach(months(in: days), id: \.x) { month in
                Text(month.name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
                    .offset(x: month.x, y: 6)
            }
        }
        .frame(width: max(0, room), height: Self.height, alignment: .topLeading)
        .clipped()
    }

    /// Each month's name over its first day. That of the first month stays at the edge while its days scroll
    /// by, until the next one needs the room.
    private func months(in days: Range<Int>) -> [(name: String, x: CGFloat)] {
        let starts = days.filter { Calendar.current.component(.day, from: scale.date($0)) == 1 }
        var months = starts.map { (name: name(of: $0), x: CGFloat($0) * scale.dayWidth - scroll.x + 8) }
        if let first = days.first, months.first.map({ $0.x > 90 }) ?? true { months.insert((name(of: first), 8), at: 0) }
        return months
    }

    private func name(of index: Int) -> String { scale.date(index).formatted(.dateTime.month(.wide)) }
}

/// A phase and its tasks at the start of their rows. Drop a task on them to move it to the phase.
private struct PhaseNames: View {
    @Environment(AppState.self) private var app
    let project: Project
    let outline: PhaseOutline

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(outline.phase.color).frame(width: 9, height: 9)
                Text(outline.phase.name).font(.headline).lineLimit(1)
                Text("\(outline.done)/\(outline.tasks.count)").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14)
            .frame(height: ProjectRoadmap.rowHeight)
            ForEach(outline.tasks) { task in
                HStack(spacing: 8) {
                    TaskMark(task: task, color: outline.phase.color, size: 15)
                    StrikeText(text: task.title, isStruck: task.isDone)
                        .font(.callout.weight(task.isMilestone ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .frame(height: ProjectRoadmap.rowHeight - 2)
                .rowHighlight(isSelected: app.selectedTaskID == task.id)
                .modifier(ProjectTaskActions(task: task))
                .help(task.title)
                .padding(.vertical, 1)
                .padding(.leading, 6)
            }
        }
        .phaseDrop(outline.phase, of: project, cornerRadius: 8)
    }
}

/// A thin line from a phase's first day to its last, filled as far as its tasks are done.
private struct PhaseBar: View {
    let outline: PhaseOutline
    let scale: RoadmapScale

    var body: some View {
        if let days = outline.days {
            let width = scale.width(days) - 4
            Capsule().fill(outline.phase.color.opacity(0.22))
                .overlay(alignment: .leading) {
                    if outline.share > 0 { Capsule().fill(outline.phase.color).frame(width: max(8, width * outline.share)) }
                }
                .frame(width: width, height: 8)
                .offset(x: scale.x(days.lowerBound) + 2)
        } else {
            Color.clear.frame(width: 1)
        }
    }
}

/// A task's days on the roadmap: a bar, or a diamond for a milestone.
private struct TaskBar: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let task: PlannerTask
    let color: Color
    let scale: RoadmapScale
    /// What is being dragged, and by how many days so far.
    @State private var drag: (part: BarPart, days: Int)?
    @State private var isHovering = false

    var body: some View {
        Group {
            if let saved = task.workDays {
                let days = drag.map { $0.part.dragged(saved, by: $0.days) } ?? saved
                shape(days)
                    .contentShape(Rectangle())
                    .onHover { isHovering = $0 }
                    .onTapGesture { app.selectedTaskID = app.selectedTaskID == task.id ? nil : task.id }
                    .modifier(Dragging(part: .whole, isOn: !task.isDone, scale: scale, drag: $drag, drop: drop))
                    .contextMenu { TaskRowMenu(task: task) }
                    .help("\(task.title) · \(DayText.days(days))")
                    .accessibilityElement()
                    .accessibilityLabel("\(task.title), \(DayText.days(days))")
                    .debugFrame("bar-\(task.id)")
                    .overlay(alignment: .top) { if drag != nil { dayLabel(days) } }
                    .offset(x: x(days))
            } else if !task.isDone {
                Text("No date yet").font(.caption).foregroundStyle(.tertiary)
                    .offset(x: min(scale.x(Date()) + scale.dayWidth + 2, scale.width - 72))
            } else {
                Color.clear
            }
        }
        .frame(width: scale.width, height: ProjectRoadmap.rowHeight, alignment: .leading)
        .background { if app.selectedTaskID == task.id { Color.appAccent.opacity(0.08) } }
    }

    private static let diamond: CGFloat = 21

    private func x(_ days: ClosedRange<Date>) -> CGFloat {
        task.isMilestone ? scale.x(days.upperBound) + (scale.dayWidth - Self.diamond) / 2 : scale.x(days.lowerBound) + 2
    }

    @ViewBuilder
    private func shape(_ days: ClosedRange<Date>) -> some View {
        if task.isMilestone {
            // Its day stands beside it, on whichever side there is room.
            let hasRoom = x(days) + Self.diamond + 52 < scale.width
            MilestoneDiamond(isDone: task.isDone, color: color, size: Self.diamond)
                .frame(width: Self.diamond, height: Self.diamond)
                .overlay(alignment: hasRoom ? .leading : .trailing) {
                    Text(DayText.short(days.upperBound)).font(.caption.weight(.medium)).foregroundStyle(.secondary).fixedSize()
                        .offset(x: hasRoom ? 27 : -27)
                }
        } else {
            let width = scale.width(days) - 4
            RoundedRectangle(cornerRadius: 7)
                .fill(color.opacity(task.isDone ? 0.3 : task.isInProgress ? 0.85 : 0.65))
                .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .leading) {
                    if width > 104 {
                        Text(DayText.days(days)).font(.caption2.weight(.medium)).lineLimit(1)
                            .foregroundStyle(task.isDone ? Color.secondary : .white)
                            .padding(.leading, 9)
                    }
                }
                .frame(width: width, height: 20)
                .overlay(alignment: .leading) { end(.first, width: width) }
                .overlay(alignment: .trailing) { end(.last, width: width) }
        }
    }

    /// An end of the bar, to start or finish on another day.
    @ViewBuilder
    private func end(_ part: BarPart, width: CGFloat) -> some View {
        if !task.isDone, task.canHaveStartDay {
            Color.clear
                .frame(width: min(10, width / 3))
                .overlay {
                    if isHovering || drag?.part == part { Capsule().fill(.white.opacity(0.75)).frame(width: 2, height: 9) }
                }
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: part == .first ? .leading : .trailing))
                .modifier(Dragging(part: part, isOn: true, scale: scale, drag: $drag, drop: drop))
        }
    }

    /// The days while the bar is dragged, since a short one has no room for them.
    private func dayLabel(_ days: ClosedRange<Date>) -> some View {
        Text(DayText.days(days))
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
            .offset(y: -20)
            .allowsHitTesting(false)
    }

    private func drop() {
        guard let saved = task.workDays, let drag else { return }
        store.setWorkDays(drag.part.dragged(saved, by: drag.days), of: task.id)
        self.drag = nil
    }

    /// Drags all of the bar or one end of it, a whole day at a time.
    private struct Dragging: ViewModifier {
        let part: BarPart
        let isOn: Bool
        let scale: RoadmapScale
        @Binding var drag: (part: BarPart, days: Int)?
        let drop: () -> Void

        func body(content: Content) -> some View {
            if isOn {
                content.pointerOrHeldTouchDrag(minimumDistance: 3) { moved in
                    drag = (part, scale.days(moved.width))
                } onEnded: { _ in drop() }
            } else {
                content
            }
        }
    }
}
