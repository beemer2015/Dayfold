import SwiftUI

/// A column for each phase. Drag a card to another column to move the task there.
struct ProjectBoard: View {
    @Environment(AppState.self) private var app
    let project: Project
    let phases: [PhaseOutline]
    private static let gap: CGFloat = 14

    var body: some View {
        GeometryReader { page in
            let count = CGFloat(max(1, phases.count))
            let width = max(250, min(400, (page.size.width - 56 - Self.gap * (count - 1)) / count))
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Self.gap) {
                        ForEach(phases) { PhaseColumn(project: project, outline: $0).frame(width: width).id($0.id) }
                    }
                    .padding(.bottom, 24)
                    .frame(height: page.size.height, alignment: .top)
                    .animation(.smooth(duration: 0.3), value: phases)
                }
                .contentMargins(.horizontal, 28, for: .scrollContent)
                // The panel beside the page takes room from the board, and the arrow keys walk out of it: the
                // column with the open task stays in sight.
                .task(id: "\(app.selectedTaskID ?? "") \(page.size.width)") {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, let shown = phases.first(where: { $0.tasks.contains { $0.id == app.selectedTaskID } }) else { return }
                    withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(shown.id) }
                }
            }
        }
    }
}

private struct PhaseColumn: View {
    let project: Project
    let outline: PhaseOutline
    @State private var cardsHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading.padding(.horizontal, 2)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(outline.tasks) { ProjectCard(task: $0, color: outline.phase.color) }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0 }
                }
                .scrollIndicators(.never)
                .followsSelectedTask()
                // As tall as its cards; it scrolls only when they don't fit on the page.
                .frame(maxHeight: cardsHeight)
                .onChange(of: outline.tasks.map(\.id)) { old, new in
                    guard let added = new.first(where: { !old.contains($0) }) else { return }
                    withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(added) }
                }
            }
            PhaseAddField(project: project, phase: outline.phase)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .phaseDrop(outline.phase, of: project)
    }

    /// The phase with its colour, its days and how far it is.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle().fill(outline.phase.color).frame(width: 9, height: 9)
                Text(outline.phase.name).font(.headline).lineLimit(1)
                Text("\(outline.tasks.count)").foregroundStyle(.secondary)
                Spacer(minLength: 4)
                ProgressRing(fraction: outline.share, color: outline.phase.color, size: 16, lineWidth: 2.5)
                    .animation(.snappy(duration: 0.4), value: outline.share)
                    .help("\(outline.done) of \(outline.tasks.count) tasks done")
            }
            if let days = outline.days {
                Text(DayText.days(days)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A task on the board.
private struct ProjectCard: View {
    @Environment(AppState.self) private var app
    let task: PlannerTask
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            TaskMark(task: task, color: color, size: 17)
            VStack(alignment: .leading, spacing: 6) {
                StrikeText(text: task.title, isStruck: task.isDone)
                    .fontWeight(task.isMilestone ? .semibold : .regular)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                if !task.isDone { ProjectTaskChips(task: task) }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .opacity(task.isDone ? 0.65 : 1)
        .cardBackground(cornerRadius: 10)
        .overlay {
            if app.selectedTaskID == task.id { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.appAccent, lineWidth: 2) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .modifier(ProjectTaskActions(task: task))
    }
}
