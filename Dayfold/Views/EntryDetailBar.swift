import SwiftUI

/// The row under an add field: the date, repeat, priority and list of what is being added, each one
/// a button, so they can be set before pressing Return rather than afterwards. It shows what the
/// typed line already says ("tomorrow !high") and lets any of it be changed by hand.
struct EntryDetailBar: View {
    @Environment(PlannerStore.self) private var store
    /// The entry as it stands: the typed line with the picks applied.
    var entry: ParsedEntry
    @Binding var choices: EntryChoices
    /// The list a task goes to unless another is picked.
    var defaultFolderID: String?
    var onAdd: () -> Void
    /// Called when the date popover closes, to hand the cursor back to the text field.
    var onDone: () -> Void = {}
    /// Opens the reminder of the menu bar panel's field. With it, a task's time shows as a bell.
    var onRemind: (() -> Void)?

    @State private var showsWhen = false
    @State private var showsCustomRepeat = false
    @Environment(\.isPhoneLayout) private var isPhone

    var body: some View {
        FlowLayout(spacing: 6) {
            Chip(text: entry.kind.label, systemImage: entry.kind.symbol, color: .appAccent)
            if entry.kind != .note {
                if let onRemind, entry.kind == .task {
                    // A task's time is when it alerts. Until it has one, its day keeps a button of its own.
                    if entry.minutes == nil || showsWhen { whenButton }
                    if !showsWhen { reminderButton(action: onRemind) }
                } else {
                    whenButton
                }
                repeatMenu
            }
            if entry.kind == .task {
                priorityMenu
                if store.folders.count > 1 { listMenu }
            }
            if let duration = entry.duration, entry.kind != .note {
                Chip(text: DayText.duration(minutes: duration), systemImage: "hourglass", color: .primary)
            }
            ForEach(entry.tags, id: \.self) { tag in
                Chip(text: tag, systemImage: "number", color: .secondary)
            }
            // A phone's add sheet has its own Add button.
            if !isPhone {
                Button(action: onAdd) {
                    Label("Add", systemImage: "return")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.appAccent, in: Capsule())
                }
                .buttonStyle(.plain)
                .touchTarget(4)
                // In the panel a reminder can be picked before there is anything to be reminded of.
                .disabled(isInPanel && entry.title.isEmpty)
                .help("Add it (Return)")
            }
        }
        .onAppear {
            #if DEBUG
            if DebugScenes.showsEntryWhen { showsWhen = true }
            #endif
        }
    }

    /// In the menu bar panel popovers open beside it, so the line being typed stays in view.
    private var isInPanel: Bool { onRemind != nil }

    // MARK: Date and time

    private var whenText: String {
        guard let day = entry.day else { return "Date" }
        guard entry.minutes != nil, let start = entry.start() else { return DayText.relative(day) }
        return "\(DayText.relative(day)), \(DayText.time(start))"
    }

    private var whenButton: some View {
        Button {
            showsWhen = true
        } label: {
            pill(whenText, systemImage: "calendar", isSet: entry.day != nil)
        }
        .buttonStyle(.plain)
        .touchTarget(4)
        .help("Set the date and time")
        .popover(isPresented: $showsWhen, arrowEdge: Edge.popoverSide(isInPanel ? .leading : .bottom)) {
            whenPopover.plainPopover(isInPanel)
        }
        .onChange(of: showsWhen) { _, isShown in
            if !isShown { onDone() }
        }
    }

    private func reminderButton(action: @escaping () -> Void) -> some View {
        let isSet = entry.isReminder, isSilent = entry.alertHasPassed(now: DebugClock.now ?? Date())
        var text = isSet ? whenText : "Remind me"
        if isSet, let early = entry.alertBefore { text += " · \(PlannerTask.alertLabel(early))" }
        return Button(action: action) {
            pill(text, systemImage: isSilent ? "bell.slash.fill" : isSet ? "bell.fill" : "bell", isSet: isSet, color: isSilent ? .orange : .appAccent)
        }
        .buttonStyle(.plain)
        .touchTarget(4)
        .help(isSilent ? "That moment has passed, so no alert will come" : "Choose when to be reminded")
    }

    private var whenPopover: some View {
        let today = Date().startOfDay
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button("Today") { choices.day = .some(today) }
                Button("Tomorrow") { choices.day = .some(today.addingDays(1)) }
                Button("Next Week") { choices.day = .some(today.addingDays(7)) }
            }
            .controlSize(.small)
            DatePicker("Date", selection: Binding(
                get: { entry.day ?? today },
                set: { choices.day = .some($0.startOfDay) }
            ), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            Divider()
            HStack {
                Toggle("Time", isOn: Binding(
                    get: { entry.minutes != nil },
                    set: { choices.minutes = .some($0 ? EntryChoices.nextHalfHour() : nil) }
                ))
                Spacer()
                if entry.minutes != nil {
                    DatePicker("Time", selection: Binding(
                        get: { entry.start() ?? today },
                        set: { date in
                            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                            choices.minutes = .some((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
                        }
                    ), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            HStack {
                if entry.day != nil {
                    Button("No Date") {
                        choices.day = .some(nil)
                        choices.minutes = .some(nil)
                        showsWhen = false
                    }
                }
                Spacer()
                Button("Done") { showsWhen = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .popoverSize(width: 270)
    }

    // MARK: Repeat, priority, list

    private var repeatMenu: some View {
        Menu {
            Button("Never") { choices.repeatRule = .some(nil) }
            Divider()
            ForEach(RepeatRule.choices, id: \.self) { rule in
                Button(rule.label) { choices.repeatRule = .some(rule) }
            }
            Divider()
            Button("Custom…") { showsCustomRepeat = true }
        } label: {
            Label(entry.repeatRule?.label ?? "Repeat", systemImage: "repeat")
        }
        .pillMenu(isSet: entry.repeatRule != nil)
        .help("Repeat it")
        .popover(isPresented: $showsCustomRepeat, arrowEdge: Edge.popoverSide(isInPanel ? .leading : .bottom)) {
            RepeatRuleEditor(rule: entry.repeatRule, start: entry.day ?? Date().startOfDay) { rule in
                choices.repeatRule = .some(rule)
                showsCustomRepeat = false
            } cancel: {
                showsCustomRepeat = false
            }
            .plainPopover(isInPanel)
        }
        .onChange(of: showsCustomRepeat) { _, isShown in
            if !isShown { onDone() }
        }
    }

    private var priorityMenu: some View {
        Menu {
            ForEach(Priority.allCases) { priority in
                Button(priority.label) { choices.priority = priority }
            }
        } label: {
            Label(entry.priority == .none ? "Priority" : entry.priority.label, systemImage: "flag.fill")
        }
        .pillMenu(isSet: entry.priority != .none, color: entry.priority == .none ? .appAccent : entry.priority.color)
        .help("Set the priority")
    }

    /// The list the task will land in: the one picked, the one this view is showing, one named by a
    /// tag in the text, or the usual list.
    private var folder: Folder? {
        if let id = choices.folderID ?? defaultFolderID, let folder = store.folder(id) { return folder }
        let named = store.folders.first { folder in
            entry.tags.contains { $0.caseInsensitiveCompare(folder.name) == .orderedSame }
        }
        return named ?? store.folder(store.defaultFolderID)
    }

    private var listMenu: some View {
        Menu {
            ForEach(store.folders) { folder in
                Button(folder.name) { choices.folderID = folder.id }
            }
        } label: {
            Label(folder?.name ?? "List", systemImage: "tray")
        }
        .pillMenu(isSet: choices.folderID != nil)
        .help("Choose the list")
    }

    private func pill(_ text: String, systemImage: String, isSet: Bool, color: Color = .appAccent) -> some View {
        Label(text, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .modifier(PillShape(isSet: isSet, color: color))
    }
}

/// The capsule the bar's buttons sit in: tinted once a value is set, quiet until then.
private struct PillShape: ViewModifier {
    var isSet: Bool
    var color: Color

    func body(content: Content) -> some View {
        content
            .font(.caption)
            .lineLimit(1)
            .foregroundStyle(isSet ? color : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background((isSet ? color : Color.secondary).opacity(0.13), in: Capsule())
            .contentShape(Capsule())
    }
}

private extension View {
    /// Makes a menu look like the bar's other pills.
    func pillMenu(isSet: Bool, color: Color = .appAccent) -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .labelStyle(.titleAndIcon)
            .fixedSize()
            .modifier(PillShape(isSet: isSet, color: color))
    }
}
