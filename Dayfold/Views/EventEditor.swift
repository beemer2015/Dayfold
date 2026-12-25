import SwiftUI

/// Sheet for adding or editing an event.
struct EventEditor: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PlannerEvent
    @State private var scope = EventScope.thisOnly
    #if os(iOS)
    @Environment(AppState.self) private var app
    @State private var asksWhatToDelete = false
    #endif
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
        sheet
            .onAppear { titleFocused = isNew }
            .onChange(of: draft.start) { old, new in
                // Moving the start keeps the event the same length.
                draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
            }
            #if os(iOS)
            .onChange(of: draft != original) { _, changed in app.isWriting = changed }
            .onDisappear { app.isWriting = false }
            #endif
    }

    private var canSave: Bool { !isReadOnly && !draft.title.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save() {
        store.saveEvent(draft, scope: isOccurrence ? scope : .thisOnly)
        dismiss()
    }

    private var form: some View {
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
                RepeatPicker(
                    rule: $draft.repeatRule, start: draft.start,
                    customName: "Custom (set in Apple Calendar)", alsoOffer: original.repeatRule
                )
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
            #if os(iOS)
            if !isNew, !isReadOnly {
                Section {
                    Button("Delete Event", role: .destructive) {
                        if isOccurrence { asksWhatToDelete = true } else { delete(.thisOnly) }
                    }
                    .confirmationDialog("This event repeats.", isPresented: $asksWhatToDelete, titleVisibility: .visible) {
                        Button("Delete This Event Only", role: .destructive) { delete(.thisOnly) }
                        Button("Delete This and Future Events", role: .destructive) { delete(.future) }
                    }
                }
            }
            #endif
        }
        .formStyle(.grouped)
        .disabled(isReadOnly)
    }

    #if os(iOS)
    private var sheet: some View {
        NavigationStack {
            form
                .navigationTitle(isNew ? "New Event" : isReadOnly ? "Event" : "Edit Event")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isNew ? "Add" : "Save", action: save).disabled(!canSave)
                    }
                }
        }
    }
    #else
    private var sheet: some View {
        VStack(spacing: 0) {
            form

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
                Button(isNew ? "Add Event" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(14)
        }
        .frame(width: 440)
    }
    #endif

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
