import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// What can be put on paper.
enum PrintKind: String, CaseIterable, Identifiable {
    case day = "Day Plan", week = "Week Plan", review = "Weekly Review"

    var id: String { rawValue }
}

// MARK: - Pages

/// The shared frame of a printed page: white paper, a title, a rule, and a small footer.
private struct PrintPage<Content: View>: View {
    let title: String
    let subtitle: String
    let size: CGSize
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 24, weight: .bold))
                Spacer()
                Text(subtitle).font(.system(size: 10, weight: .medium)).foregroundStyle(Color(white: 0.45))
            }
            Rectangle().fill(Color.black).frame(height: 1.5).padding(.top, 6).padding(.bottom, 14)
            content
            Spacer(minLength: 0)
            HStack {
                Text("Dayfold")
                Spacer()
                Text("Printed \(Date().formatted(date: .abbreviated, time: .shortened))")
            }
            .font(.system(size: 8))
            .foregroundStyle(Color(white: 0.55))
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 36)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

private struct PrintHeading: View {
    let text: String
    var count: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text.uppercased()).font(.system(size: 9, weight: .bold)).kerning(0.6)
            Spacer()
            Text(count).font(.system(size: 9))
        }
        .foregroundStyle(Color(white: 0.4))
        .padding(.bottom, 2)
    }
}

/// A square to tick with a pen.
private struct PrintBox: View {
    var isDone = false
    var size: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .strokeBorder(Color(white: 0.25), lineWidth: 1)
            .frame(width: size, height: size)
            .overlay {
                if isDone { Image(systemName: "checkmark").font(.system(size: size * 0.7, weight: .bold)) }
            }
    }
}

private struct PrintLine: View {
    let line: PrintPlan.Line
    var timeWidth: CGFloat = 58
    var isCompact = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if !line.time.isEmpty || timeWidth > 0 {
                Text(line.time)
                    .font(.system(size: isCompact ? 8.5 : 10).monospacedDigit())
                    .foregroundStyle(Color(white: 0.35))
                    .frame(width: timeWidth, alignment: .trailing)
            }
            if line.isTask {
                PrintBox(isDone: line.isDone, size: isCompact ? 8 : 10)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            } else {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color(hex: line.colorHex))
                    .frame(width: 3, height: isCompact ? 9 : 12)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title)
                    .font(.system(size: isCompact ? 9 : 11, weight: line.isTask ? .regular : .medium))
                    .strikethrough(line.isDone)
                    .lineLimit(isCompact ? 1 : 2)
                if !line.detail.isEmpty, !isCompact {
                    Text(line.detail).font(.system(size: 8.5)).foregroundStyle(Color(white: 0.45)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct PrintMore: View {
    let count: Int
    var indent: CGFloat = 0

    var body: some View {
        if count > 0 {
            Text("and \(count) more in Dayfold")
                .font(.system(size: 8.5))
                .italic()
                .foregroundStyle(Color(white: 0.45))
                .padding(.leading, indent)
        }
    }
}

/// One day on one sheet: the schedule down the left, and tasks, habits and room for notes on the right.
struct PrintDayPage: View {
    let plan: PrintPlan
    let overdue: [PrintPlan.Line]
    let habits: [(name: String, isDone: Bool)]
    let size: CGSize

    var body: some View {
        PrintPage(
            title: plan.date.formatted(.dateTime.weekday(.wide).month(.wide).day()),
            subtitle: plan.date.formatted(.dateTime.year()) + " · Day plan", size: size
        ) {
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 7) {
                    PrintHeading(text: "Schedule", count: plan.schedule.isEmpty ? "" : "\(plan.schedule.count + plan.hiddenSchedule)")
                    if plan.schedule.isEmpty {
                        Text("Nothing on the calendar.").font(.system(size: 10)).foregroundStyle(Color(white: 0.45))
                    }
                    ForEach(plan.schedule) { PrintLine(line: $0) }
                    PrintMore(count: plan.hiddenSchedule, indent: 65)
                }
                .frame(width: (size.width - 106) * 0.54, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 7) {
                    if !overdue.isEmpty {
                        PrintHeading(text: "Overdue", count: "\(overdue.count)")
                        ForEach(overdue) { PrintLine(line: $0, timeWidth: 0) }
                        Color.clear.frame(height: 4)
                    }
                    PrintHeading(text: "Tasks", count: plan.tasks.isEmpty ? "" : "\(plan.tasks.count + plan.hiddenTasks)")
                    if plan.tasks.isEmpty {
                        Text("No tasks for the day.").font(.system(size: 10)).foregroundStyle(Color(white: 0.45))
                    }
                    ForEach(plan.tasks) { PrintLine(line: $0, timeWidth: 0) }
                    PrintMore(count: plan.hiddenTasks)
                    if !habits.isEmpty {
                        Color.clear.frame(height: 4)
                        PrintHeading(text: "Habits")
                        ForEach(Array(habits.enumerated()), id: \.offset) { _, habit in
                            HStack(spacing: 7) {
                                PrintBox(isDone: habit.isDone)
                                Text(habit.name).font(.system(size: 11)).lineLimit(1)
                            }
                        }
                    }
                    Color.clear.frame(height: 4)
                    PrintHeading(text: "Notes")
                    // Ruled lines take whatever room the lists leave.
                    GeometryReader { geometry in
                        Path { path in
                            var y: CGFloat = 18
                            while y < geometry.size.height {
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                                y += 20
                            }
                        }
                        .stroke(Color(white: 0.78), lineWidth: 0.5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// A week on one sheet: a band for each day, with what is on and what is to do.
struct PrintWeekPage: View {
    let plans: [PrintPlan]
    let size: CGSize

    var body: some View {
        let first = plans.first?.date ?? Date()
        let last = plans.last?.date ?? first
        PrintPage(
            title: "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))",
            subtitle: last.formatted(.dateTime.year()) + " · Week plan", size: size
        ) {
            VStack(spacing: 0) {
                ForEach(plans) { plan in
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(plan.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color(white: 0.4))
                            Text(plan.date.formatted(.dateTime.day())).font(.system(size: 20, weight: .semibold))
                        }
                        .frame(width: 40, alignment: .leading)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(plan.schedule) { PrintLine(line: $0, timeWidth: 50, isCompact: true) }
                            PrintMore(count: plan.hiddenSchedule, indent: 57)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(plan.tasks) { PrintLine(line: $0, timeWidth: 0, isCompact: true) }
                            PrintMore(count: plan.hiddenTasks)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .padding(.vertical, 7)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.75)).frame(height: 0.75) }
                }
            }
        }
    }
}

/// The week looked back on, on one sheet.
struct PrintReviewPage: View {
    let review: WeekReview
    let size: CGSize

    var body: some View {
        let last = review.days.last?.date ?? review.start
        PrintPage(
            title: "Week of \(review.start.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))",
            subtitle: last.formatted(.dateTime.year()) + " · Weekly review", size: size
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    tile("\(review.completed.count)", "tasks ticked off", "\(review.completedWeekBefore) the week before")
                    tile(DayText.duration(minutes: review.scheduledMinutes), "in events", review.busiestDay.map {
                        "busiest \($0.date.formatted(.dateTime.weekday(.wide)))"
                    } ?? "")
                    tile(DayText.duration(minutes: review.focusMinutes), "focused", "\(review.focusSessions) \(review.focusSessions == 1 ? "session" : "sessions")")
                    tile(review.habitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–", "of habits kept", "\(review.habits.count) tracked")
                }
                VStack(alignment: .leading, spacing: 6) {
                    PrintHeading(text: "Ticked off each day")
                    bars
                }
                HStack(alignment: .top, spacing: 26) {
                    VStack(alignment: .leading, spacing: 5) {
                        PrintHeading(text: "Done", count: "\(review.completed.count)")
                        list(review.completed.prefix(16).map(\.title), isDone: true, empty: "Nothing ticked off this week.")
                        PrintMore(count: max(0, review.completed.count - 16))
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 5) {
                        PrintHeading(text: "Slipped", count: "\(review.slipped.count)")
                        list(review.slipped.prefix(8).map(\.title), isDone: false, empty: "Nothing slipped.")
                        PrintMore(count: max(0, review.slipped.count - 8))
                        if !review.focus.isEmpty {
                            Color.clear.frame(height: 6)
                            PrintHeading(text: "Focus by task")
                            ForEach(review.focus.prefix(6)) { line in
                                HStack {
                                    Text(line.title).font(.system(size: 10)).lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text(DayText.duration(minutes: line.minutes)).font(.system(size: 10).monospacedDigit())
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if !review.habits.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        PrintHeading(text: "Habits")
                        ForEach(review.habits.prefix(8)) { habit in
                            HStack(spacing: 6) {
                                Text(habit.name).font(.system(size: 10)).lineLimit(1).frame(width: 170, alignment: .leading)
                                ForEach(Array(habit.days.enumerated()), id: \.offset) { index, isDone in
                                    VStack(spacing: 1) {
                                        Circle()
                                            .fill(isDone ? Color.black : Color.clear)
                                            .overlay(Circle().strokeBorder(Color(white: 0.5), lineWidth: 0.75))
                                            .frame(width: 11, height: 11)
                                    }
                                    .frame(width: 22)
                                    .opacity(index < review.daysElapsed ? 1 : 0.35)
                                }
                                Text("\(habit.count) of \(review.daysElapsed)").font(.system(size: 9)).foregroundStyle(Color(white: 0.4))
                            }
                        }
                    }
                }
            }
        }
    }

    private func tile(_ value: String, _ label: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 9, weight: .medium))
            Text(note.isEmpty ? " " : note).font(.system(size: 8)).foregroundStyle(Color(white: 0.45)).lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.7), lineWidth: 0.75))
    }

    private var bars: some View {
        let most = max(1, review.days.map(\.completed).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(review.days) { day in
                VStack(spacing: 3) {
                    Text(day.isFuture ? "" : "\(day.completed)").font(.system(size: 8.5).monospacedDigit())
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(white: day.completed == 0 ? 0.85 : 0.2))
                        .frame(height: max(2, CGFloat(day.completed) / CGFloat(most) * 46))
                    Text(day.date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 8.5)).foregroundStyle(Color(white: 0.4))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 74, alignment: .bottom)
    }

    @ViewBuilder
    private func list(_ titles: [String], isDone: Bool, empty: String) -> some View {
        if titles.isEmpty {
            Text(empty).font(.system(size: 10)).foregroundStyle(Color(white: 0.45))
        }
        ForEach(Array(titles.enumerated()), id: \.offset) { _, title in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                PrintBox(isDone: isDone, size: 9).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(title).font(.system(size: 10)).lineLimit(1)
            }
        }
    }
}

// MARK: - Making the sheet of paper

@MainActor
enum PrintRenderer {
    /// The paper chosen in the system's print settings (Letter, A4…), upright.
    static var paperSize: CGSize {
        let size = NSPrintInfo.shared.paperSize
        guard size.width > 100, size.height > 100 else { return CGSize(width: 612, height: 792) }
        return CGSize(width: min(size.width, size.height), height: max(size.width, size.height))
    }

    /// The page for a kind and date, drawn from what the planner holds now.
    @ViewBuilder
    static func page(_ kind: PrintKind, date: Date, store: PlannerStore, size: CGSize) -> some View {
        let calendarColor: (String) -> String = { store.calendar($0)?.colorHex ?? "#0E9C8F" }
        let folder: (String) -> (name: String, colorHex: String)? = { id in store.folder(id).map { ($0.name, $0.colorHex) } }
        switch kind {
        case .day:
            let plan = PrintPlan.make(
                day: date, events: store.events(on: date), tasks: store.tasks(on: date),
                scheduleLimit: 20, taskLimit: 14, calendarColor: calendarColor, folder: folder
            )
            let overdue = date.isToday ? PrintPlan.make(day: date, events: [], tasks: store.overdueTasks.map { task in
                var copy = task
                copy.hasTime = false
                return copy
            }, taskLimit: 6, folder: folder).tasks : []
            PrintDayPage(
                plan: plan, overdue: overdue,
                habits: store.habits.prefix(8).map { ($0.name, $0.isDone(on: date)) }, size: size
            )
        case .week:
            let start = Calendar.current.dateInterval(of: .weekOfYear, for: date)?.start ?? date.startOfDay
            PrintWeekPage(plans: (0..<7).map { offset in
                let day = start.addingDays(offset)
                return PrintPlan.make(
                    day: day, events: store.events(on: day), tasks: store.tasks(on: day),
                    scheduleLimit: 6, taskLimit: 6, calendarColor: calendarColor, folder: folder
                )
            }, size: size)
        case .review:
            PrintReviewPage(review: WeekReview.make(
                weekOf: date, tasks: store.tasks, events: store.events, habits: store.habits,
                focus: store.focusSessions, hiddenCalendarIDs: store.hiddenCalendarIDs
            ), size: size)
        }
    }

    /// A one-page PDF of a view, as sharp text and lines rather than a picture.
    static func pdf(of view: some View, size: CGSize) -> Data? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.proposedSize = ProposedViewSize(size)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var didDraw = false
        renderer.render { _, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
            didDraw = true
        }
        return didDraw ? data as Data : nil
    }

    static func fileName(_ kind: PrintKind, date: Date) -> String {
        let stamp = date.formatted(.iso8601.year().month().day())
        return "Dayfold \(kind.rawValue) \(stamp).pdf"
    }
}

// MARK: - The sheet

/// Chooses what to print and for when, shows the page, and prints it or saves it as a PDF.
struct PrintSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var kind = PrintKind.day
    @State private var date = Date().startOfDay
    @State private var problem: String?

    var body: some View {
        let paper = PrintRenderer.paperSize
        let scale = 400 / paper.height
        HStack(alignment: .top, spacing: 20) {
            PrintRenderer.page(kind, date: date, store: store, size: paper)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: paper.width * scale, height: paper.height * scale, alignment: .topLeading)
                .clipped()
                .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.15)))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .accessibilityLabel("Preview of the page")

            VStack(alignment: .leading, spacing: 14) {
                Text("Print").font(.title3.weight(.semibold))
                Picker("Page", selection: $kind) {
                    ForEach(PrintKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                DatePicker(kind == .day ? "Day" : "Week of", selection: $date, displayedComponents: .date)
                    .fixedSize()
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    Button(action: printPage) {
                        Text("Print…").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    Button(action: savePDF) {
                        Text("Save as PDF…").frame(maxWidth: .infinity)
                    }
                    Button(role: .cancel) { dismiss() } label: {
                        Text("Cancel").frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(.cancelAction)
                }
                .controlSize(.large)
            }
            .frame(width: 210, height: 400, alignment: .topLeading)
        }
        .padding(22)
        .onAppear {
            // Start from what is on screen: the review, the calendar's week or day, or today.
            switch app.selection {
            case .review: kind = .review
            case .calendar:
                kind = app.calendarMode == .day ? .day : .week
                date = app.calendarDate.startOfDay
            case .upcoming: kind = .week
            default: kind = .day
            }
        }
        .onChange(of: date) { store.ensureEventsLoaded(around: date) }
    }

    private var caption: String {
        switch kind {
        case .day: "The day's schedule, its tasks and habits with boxes to tick, and room for notes."
        case .week: "Seven days on one sheet: what is on each day and what is to do."
        case .review: "The week looked back on: what got done, what slipped, focus and habits."
        }
    }

    private func document() -> Data? {
        let paper = PrintRenderer.paperSize
        return PrintRenderer.pdf(of: PrintRenderer.page(kind, date: date, store: store, size: paper), size: paper)
    }

    private func printPage() {
        guard let data = document(), let pdf = PDFDocument(data: data) else {
            problem = "Dayfold couldn't draw the page."
            return
        }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        guard let operation = pdf.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: false) else {
            problem = "Dayfold couldn't start printing."
            return
        }
        operation.jobTitle = PrintRenderer.fileName(kind, date: date).replacingOccurrences(of: ".pdf", with: "")
        // The print dialog takes over from this sheet, on the planner window.
        let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if let window {
                operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                operation.run()
            }
        }
    }

    private func savePDF() {
        guard let data = document() else {
            problem = "Dayfold couldn't draw the page."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = PrintRenderer.fileName(kind, date: date)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            dismiss()
            store.announce("Saved \(url.lastPathComponent)", symbol: "doc.richtext")
        } catch {
            problem = "Couldn't save the PDF: \(error.localizedDescription)"
        }
    }
}
