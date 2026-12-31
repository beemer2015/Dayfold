import SwiftUI

/// The round tick box used for tasks. Shows a pie of subtask progress while the task is open.
struct CheckCircle: View {
    var isDone: Bool
    var progress: Double?
    var color: Color = .appAccent
    var size: CGFloat = 18
    var action: () -> Void
    @State private var isHovering = false
    #if os(iOS)
    @ScaledMetric private var scale: CGFloat = 1
    #endif

    var body: some View {
        #if os(iOS)
        // As large as the text beside it, up to a point.
        let size = size * min(max(scale, 1), 1.7)
        #endif
        Button(action: action) {
            ZStack {
                if isDone {
                    Circle().fill(color)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                } else {
                    if let progress, progress > 0 {
                        Pie(fraction: progress).fill(color.opacity(0.35)).padding(2.5)
                    }
                    Circle().strokeBorder(color.opacity(0.8), lineWidth: 1.5)
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(isHovering ? 1.12 : 1)
            // Easier to hit than it looks, for a fingertip as much as the pointer.
            .touchTarget(size < 16 ? 5 : 7)
            .animation(.spring(duration: 0.28, bounce: 0.45), value: isDone)
            .animation(.easeOut(duration: 0.12), value: isHovering)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(isDone ? "Mark as not done" : "Mark as done")
    }
}

struct Pie: Shape {
    var fraction: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(
            center: center, radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(1, max(0, fraction))), clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

struct ProgressRing: View {
    var fraction: Double
    var color: Color = .appAccent
    var size: CGFloat = 22
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

struct Chip: View {
    var text: String
    var systemImage: String?
    var color: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(color.opacity(0.13), in: Capsule())
    }
}

/// Lays children out left to right, wrapping onto new rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = arrange(width: bounds.width, subviews: subviews).points
        for (index, point) in points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: room(for: subviews[index], width: bounds.width))
        }
    }

    /// Each child at its natural size, but no wider than the row: one long name would push whatever holds it,
    /// a card or the whole page, past its edge.
    private func room(for subview: LayoutSubview, width: CGFloat) -> ProposedViewSize {
        subview.sizeThatFits(.unspecified).width > width + 0.5 ? ProposedViewSize(width: width, height: nil) : .unspecified
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for subview in subviews {
            let size = subview.sizeThatFits(room(for: subview, width: width))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + rowHeight), points)
    }
}

struct ScreenHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing
    #if os(iOS)
    @Environment(\.isPhoneLayout) private var isPhone
    #endif

    var body: some View {
        #if os(iOS)
        if isPhone {
            // On a phone the title belongs to the navigation bar, which folds it away as you scroll.
            // Nothing is drawn here, so the gap that would follow it is taken back.
            Color.clear
                .frame(height: 0)
                .padding(.bottom, -28)
                .navigationTitle(title)
                .navigationSubtitle(subtitle ?? "")
                .toolbar { ToolbarItemGroup(placement: .primaryAction) { trailing } }
        } else {
            header
        }
        #else
        header
        #endif
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.largeTitle.weight(.bold))
                if let subtitle {
                    Text(subtitle)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.3), value: subtitle)
                }
            }
            Spacer()
            trailing
        }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct PlannerSection<Content: View>: View {
    var title: String
    var count: Int?
    var tint: Color = .primary
    /// On an iPhone or iPad the rows of a section share a card, as they do in Apple's own apps there.
    /// Off for content that is not rows.
    var usesCard = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.headline).foregroundStyle(tint)
                if let count {
                    Text("\(count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: Double(count)))
                        .animation(.snappy(duration: 0.3), value: count)
                }
            }
            #if os(iOS)
            if usesCard {
                VStack(alignment: .leading, spacing: 2) { content }
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardBackground()
                    // A row that is swiped aside ends at the card's edge.
                    .clipShape(.rect(cornerRadius: 14))
            } else {
                rows
            }
            #else
            rows
            #endif
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 2) { content }
    }
}

struct EmptyHint: View {
    var text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(.tertiary)
            }
            Text(text)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
    }
}

/// Row background that lights up under the pointer and when selected.
struct RowHighlight: ViewModifier {
    var isSelected = false
    var cornerRadius: CGFloat = 8
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private var fill: Color {
        if isSelected { return Color.appAccent.opacity(0.16) }
        return isHovering ? Color.primary.opacity(0.055) : .clear
    }
}

extension View {
    func rowHighlight(isSelected: Bool = false, cornerRadius: CGFloat = 8) -> some View {
        modifier(RowHighlight(isSelected: isSelected, cornerRadius: cornerRadius))
    }
}

/// The "Completed … · Undo" pill at the bottom of the window.
struct ToastView: View {
    @Environment(PlannerStore.self) private var store
    let toast: Toast

    #if os(iOS)
    /// A phone is too narrow for the longer messages.
    private static let lines = 2
    #else
    private static let lines = 1
    #endif

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.symbol).foregroundStyle(.tint)
            Text(toast.message).lineLimit(Self.lines)
            if toast.canUndo {
                Divider().frame(height: 14)
                Button(toast.action) { store.undoLast() }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .keyboardShortcut(toast.action == "Undo" ? KeyboardShortcut("z", modifiers: .command) : nil)
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.interactive(), in: Capsule())
        .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
        .frame(maxWidth: 460)
        .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { store.dismissToast(toast.id) }
        }
    }
}

/// The message about what was just done, with its Undo, at the bottom of a window, page or sheet.
struct ToastLayer: View {
    @Environment(PlannerStore.self) private var store
    /// The room to leave below it, or nil to show none here.
    let inset: () -> CGFloat?

    var body: some View {
        // The stack stays while messages come and go, which lets them slide in and out.
        ZStack {
            if let toast = store.toast, let inset = inset() {
                ToastView(toast: toast)
                    .padding(.horizontal, 16)
                    .padding(.bottom, inset)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: store.toast)
    }
}

extension View {
    /// The quiet card surface used for tiles and columns.
    func cardBackground(cornerRadius: CGFloat = 14) -> some View {
        #if os(iOS)
        // The grouped background behind already sets a card apart, so it needs no outline.
        background(Color.cardSurface, in: RoundedRectangle(cornerRadius: cornerRadius))
        #else
        background(Color.cardSurface, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.hairline.opacity(0.6)))
        #endif
    }
}

/// Shows what the quick-add parser understood from a line of text.
struct ParsePreview: View {
    var entry: ParsedEntry

    var body: some View {
        FlowLayout(spacing: 6) {
            Chip(text: entry.kind.label, systemImage: entry.kind.symbol, color: .appAccent)
            if let day = entry.day {
                Chip(text: DayText.relative(day), systemImage: "calendar", color: .primary)
            }
            if let start = entry.start(), entry.minutes != nil {
                Chip(text: DayText.time(start), systemImage: "clock", color: .primary)
            }
            if let duration = entry.duration, entry.kind != .note {
                Chip(text: DayText.duration(minutes: duration), systemImage: "hourglass", color: .primary)
            }
            if let rule = entry.repeatRule, entry.kind != .note {
                Chip(text: rule.label, systemImage: "repeat", color: .primary)
            }
            if entry.priority != .none, entry.kind == .task {
                Chip(text: entry.priority.label, systemImage: "flag.fill", color: entry.priority.color)
            }
            ForEach(entry.tags, id: \.self) { tag in
                Chip(text: tag, systemImage: "number", color: .secondary)
            }
        }
    }
}

/// A one-line field that understands natural language and adds a task or event when you press Return.
struct QuickEntryField: View {
    @Environment(PlannerStore.self) private var store
    var placeholder: String
    var defaultDay: Date?
    var forceKind: ParsedEntry.Kind?
    var folderID: String?
    /// Where the tasks added here go in a project.
    var place: ProjectPlace?
    /// Just a plus and the placeholder until it is typed in, for a column that already frames it.
    var isQuiet = false
    /// Puts the cursor in the field as soon as it appears, so you can just start typing.
    var startsFocused = false
    /// Puts a bell in the field, to be reminded at a date and time. For the menu bar panel: what it
    /// opens sits to the left of the field.
    var showsReminder = false

    @Environment(NotificationCoordinator.self) private var notifications: NotificationCoordinator?
    @State private var text = ""
    @State private var choices = EntryChoices()
    @State private var showsReminderPicker = false
    /// Said for a moment after a reminder was added: it may have gone to a day that is not on show.
    @State private var confirmation: Confirmation?
    @FocusState private var isFocused: Bool

    private struct Confirmation: Equatable {
        var id = UUID()
        var text: String
    }

    /// The line as it reads, before any picks.
    private var typed: ParsedEntry {
        var entry = QuickParser().parse(text)
        if let forceKind { entry.kind = forceKind }
        if entry.day == nil, let defaultDay { entry.day = defaultDay.startOfDay }
        return entry
    }

    private var parsed: ParsedEntry { choices.applied(to: typed) }

    var body: some View {
        let isEmpty = text.trimmingCharacters(in: .whitespaces).isEmpty
        let isBare = isQuiet && isEmpty && !isFocused
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isQuiet ? "plus" : "plus.circle.fill")
                    .foregroundStyle(isBare ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                TextField(placeholder, text: $text, prompt: isQuiet ? Text(placeholder).foregroundStyle(.secondary) : nil)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(submit)
                if showsReminder { bell }
            }
            .padding(.horizontal, isQuiet ? 8 : 12)
            .padding(.vertical, isQuiet ? 7 : 9)
            .background(isBare ? Color.clear : Color.cardSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isFocused ? Color.appAccent : isBare ? .clear : Color.hairline, lineWidth: 1)
            )
            .popover(isPresented: $showsReminderPicker, arrowEdge: Edge.popoverSide(.leading)) {
                ReminderPicker(typed: typed, entry: parsed, choices: $choices) { showsReminderPicker = false }
                    .plainPopover()
            }
            .onChange(of: showsReminderPicker) { _, isShown in
                if !isShown { isFocused = true }
            }
            // A reminder can also be picked before anything is typed.
            if !isEmpty || (showsReminder && parsed.isReminder) {
                EntryDetailBar(
                    entry: parsed, choices: $choices, defaultFolderID: folderID,
                    onAdd: submit, onDone: { isFocused = true },
                    onRemind: showsReminder ? { showsReminderPicker = true } : nil
                )
                .padding(.leading, 4)
            } else if let confirmation {
                Label(confirmation.text, systemImage: "bell")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
                    .transition(.opacity)
            }
        }
        .onChange(of: text) { _, new in
            // Picks belong to the line they were made for: clearing it clears them.
            if new.trimmingCharacters(in: .whitespaces).isEmpty { choices = EntryChoices() } else { confirmation = nil }
        }
        .task(id: confirmation) {
            guard confirmation != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation { confirmation = nil }
        }
        .onAppear {
            #if DEBUG
            if let seed = DebugScenes.entryText {
                text = seed
                choices = DebugScenes.entryChoices
            }
            #endif
        }
        .task {
            // Wait a beat so this wins over the window's own choice of first control.
            guard startsFocused else { return }
            try? await Task.sleep(for: .milliseconds(200))
            isFocused = true
        }
    }

    private var bell: some View {
        let isSet = parsed.isReminder
        return Button {
            showsReminderPicker = true
        } label: {
            Image(systemName: isSet ? "bell.fill" : "bell")
                .foregroundStyle(isSet ? Color.appAccent : .secondary)
                .touchTarget(6)
        }
        .buttonStyle(.plain)
        .help("Remind me at a date and time")
        .accessibilityLabel("Remind me")
    }

    private func submit() {
        let entry = parsed
        guard store.add(entry, folderID: choices.folderID ?? folderID, place: place) != nil else { return }
        text = ""
        choices = EntryChoices()
        guard showsReminder else { return }
        let said = entry.reminderConfirmation(isHeard: notifications?.speaksUpForTasks(in: store.mode) ?? true)
        withAnimation { confirmation = said.map { Confirmation(text: $0) } }
    }
}
