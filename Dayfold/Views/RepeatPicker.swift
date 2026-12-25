import SwiftUI

/// The Repeat choice in a form: Never, the usual rules, and Custom… for anything else (every 3 days,
/// Mon, Wed and Fri, the last Friday of the month).
struct RepeatPicker: View {
    @Binding var rule: RepeatRule?
    /// When the series begins, so Custom starts from its day.
    var start: Date?
    /// What a pattern from Apple that Dayfold can't show is called here.
    var customName = "Custom (set in Reminders)"
    /// A rule to keep offering even once another is picked: the one the event had when its editor opened.
    var alsoOffer: RepeatRule?

    @State private var isEditing = false

    private enum Choice: Hashable {
        case never, rule(RepeatRule), customize
    }

    /// The rules beyond the usual ones to list: the current one, and the one it started as.
    private var extras: [RepeatRule] {
        var list: [RepeatRule] = []
        for candidate in [alsoOffer, rule].compactMap({ $0 }) where !candidate.isChoice && !list.contains(candidate) {
            list.append(candidate)
        }
        return list
    }

    var body: some View {
        Picker("Repeat", selection: Binding<Choice>(
            get: { rule.map(Choice.rule) ?? .never },
            set: { choice in
                switch choice {
                case .never: rule = nil
                case .rule(let picked): rule = picked
                case .customize: isEditing = true
                }
            }
        )) {
            Text("Never").tag(Choice.never)
            Divider()
            ForEach(RepeatRule.choices) { Text($0.label).tag(Choice.rule($0)) }
            ForEach(extras) { Text($0.isCustom ? customName : $0.label).tag(Choice.rule($0)) }
            Divider()
            Text("Custom…").tag(Choice.customize)
        }
        .popover(isPresented: $isEditing, arrowEdge: Edge.popoverSide(.trailing)) {
            RepeatRuleEditor(rule: rule, start: start) { picked in
                rule = picked
                isEditing = false
            } cancel: {
                isEditing = false
            }
        }
    }
}

/// Sets up a repeat that isn't one of the usual choices: every so many days, weeks, months or years,
/// on chosen days of the week, or on "the last Friday" of the month.
struct RepeatRuleEditor: View {
    let start: Date?
    let done: (RepeatRule) -> Void
    let cancel: () -> Void

    @State private var unit: RepeatRule.Unit
    @State private var interval: Int
    @State private var weekdays: Set<Int>
    /// For a monthly repeat: on a day of the week ("the second Tuesday") rather than the same date.
    @State private var byWeekday: Bool
    @State private var weekOfMonth: Int
    @State private var monthWeekday: Int

    private let calendar = Calendar.current

    init(rule: RepeatRule?, start: Date?, done: @escaping (RepeatRule) -> Void, cancel: @escaping () -> Void) {
        self.start = start
        self.done = done
        self.cancel = cancel
        let calendar = Calendar.current
        let base = (rule?.isCustom ?? true) ? RepeatRule.weekly : (rule ?? .weekly)
        let startDay = start.map { calendar.component(.weekday, from: $0) } ?? 2
        let startWeek = start.map { calendar.component(.day, from: $0) }.map { ($0 - 1) / 7 + 1 } ?? 1
        _unit = State(initialValue: base.unit)
        _interval = State(initialValue: base.interval)
        _weekdays = State(initialValue: base.unit == .week && !base.weekdays.isEmpty ? base.weekdays : [startDay])
        _byWeekday = State(initialValue: base.weekOfMonth != nil)
        _weekOfMonth = State(initialValue: base.weekOfMonth ?? (startWeek > 4 ? -1 : startWeek))
        _monthWeekday = State(initialValue: base.weekOfMonth != nil ? (base.weekdays.first ?? startDay) : startDay)
    }

    /// The rule as set up so far.
    private var result: RepeatRule {
        switch unit {
        case .week: RepeatRule(unit: .week, interval: interval, weekdays: weekdays).normalized(start: start)
        case .month where byWeekday: RepeatRule(unit: .month, interval: interval, weekdays: [monthWeekday], weekOfMonth: weekOfMonth)
        default: RepeatRule(unit: unit, interval: interval)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Custom Repeat").font(.headline)
            HStack(spacing: 6) {
                Text("Every")
                TextField("Interval", value: $interval, format: .number)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 40)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .onChange(of: interval) { _, value in
                        if value < 1 { interval = 1 } else if value > 99 { interval = 99 }
                    }
                Stepper("Interval", value: $interval, in: 1...99)
                    .labelsHidden()
                Picker("Unit", selection: $unit) {
                    ForEach(RepeatRule.Unit.allCases) { Text($0.name(interval)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }

            if unit == .week { weekdayButtons }
            if unit == .month { monthChoice }

            Text(result.label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Done") { done(result) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .popoverSize(width: 300)
    }

    private var weekdayButtons: some View {
        HStack(spacing: 6) {
            ForEach(RepeatRule.weekOrder(calendar: calendar), id: \.self) { day in
                let isOn = weekdays.contains(day)
                Button {
                    // A weekly repeat falls on at least one day.
                    if isOn { if weekdays.count > 1 { weekdays.remove(day) } } else { weekdays.insert(day) }
                } label: {
                    Text(calendar.veryShortWeekdaySymbols[day - 1])
                        .font(.callout.weight(.medium))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .background(isOn ? Color.appAccent : Color.secondary.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
                .help(RepeatRule.dayName(day))
                .accessibilityLabel(RepeatRule.dayName(day))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var monthChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("On", selection: $byWeekday) {
                Text(start.map { "On day \(calendar.component(.day, from: $0))" } ?? "On the same date").tag(false)
                Text("On a day of the week").tag(true)
            }
            #if os(macOS)
            .pickerStyle(.radioGroup)
            #endif
            .labelsHidden()
            if byWeekday {
                HStack(spacing: 6) {
                    Text("The")
                    Picker("Week", selection: $weekOfMonth) {
                        ForEach(RepeatRule.ordinals, id: \.self) { Text(RepeatRule.ordinalName($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Picker("Day", selection: $monthWeekday) {
                        ForEach(RepeatRule.weekOrder(calendar: calendar), id: \.self) { Text(RepeatRule.dayName($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(.leading, 20)
            }
        }
    }
}
