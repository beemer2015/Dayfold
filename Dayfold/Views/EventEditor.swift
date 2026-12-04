import SwiftUI

/// Sheet for adding or editing an event.
struct EventEditor: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PlannerEvent
    @State private var scope = EventScope.thisOnly
    @FocusState private var titleFocused: Bool
    /// The event as it was when the sheet opened.
    private let original: PlannerEvent

    init(event: PlannerEvent) {
        _draft = State(initialValue: event)
        original = event
    }

    /// An existing occurrence of a repeating event: changes can be for this one or for all later ones.
    private var isOccurrence: Bool { !isNew && original.isRepeating }
    /// A different repeat rule can only apply from this occurrence onward.
    private var ruleChanged: Bool { draft.repeatRule != original.repeatRule }

    private var isNew: Bool { store.event(draft.id) == nil }
    private var isReadOnly: Bool { !(store.calendar(draft.calendarID)?.isWritable ?? true) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                        .focused($titleFocused)
                    TextField("Location", text: $draft.location)
                }
                Section {
                    Toggle("All day", isOn: $draft.isAllDay)
                    DatePicker("Starts", selection: $draft.start, displayedComponents: components)
                    DatePicker("Ends", selection: $draft.end, in: draft.start..., displayedComponents: components)
                    Picker("Repeat", selection: $draft.repeatRule) {
                        Text("Never").tag(RepeatRule?.none)
                        Divider()
                        ForEach(RepeatRule.choices) { Text($0.label).tag(RepeatRule?.some($0)) }
                        if draft.repeatRule == .custom || original.repeatRule == .custom {
                            Text("Custom (set in Apple Calendar)").tag(RepeatRule?.some(.custom))
                        }
                    }
                    if isOccurrence {
                        Picker("Change", selection: ruleChanged ? .constant(EventScope.future) : $scope) {
                            ForEach(EventScope.allCases) { Text($0.label).tag($0) }
                        }
                        .disabled(ruleChanged)
                    }
                }
                Section {
                    Picker("Calendar", selection: $draft.calendarID) {
                        ForEach(selectableCalendars) { calendar in
                            Text(calendar.name).tag(calendar.id)
                        }
                    }
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...6)
                }
                if isReadOnly {
                    Section {
                        Label("This calendar is read-only, so the event can't be changed here.", systemImage: "lock")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isReadOnly)

            Divider()
            HStack {
                if !isNew, !isReadOnly {
                    if isOccurrence {
                        Menu("Delete") {
                            Button("This Event Only", role: .destructive) { delete(.thisOnly) }
                            Button("This and Future Events", role: .destructive) { delete(.future) }
                        }
                        .fixedSize()
                    } else {
                        Button("Delete", role: .destructive) { delete(.thisOnly) }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Event" : "Save") {
                    store.saveEvent(draft, scope: isOccurrence ? scope : .thisOnly)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isReadOnly || draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 440)
        .onAppear { titleFocused = isNew }
        .onChange(of: draft.start) { old, new in
            // Moving the start keeps the event the same length.
            draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
        }
    }

    private func delete(_ scope: EventScope) {
        store.deleteEvent(draft.id, scope: scope)
        dismiss()
    }

    private var components: DatePickerComponents {
        draft.isAllDay ? [.date] : [.date, .hourAndMinute]
    }

    /// Writable calendars, plus the event's own calendar even if it's read-only.
    private var selectableCalendars: [PlannerCalendar] {
        store.calendars.filter { $0.isWritable || $0.id == draft.calendarID }
    }
}
