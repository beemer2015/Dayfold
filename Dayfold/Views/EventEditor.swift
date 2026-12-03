import SwiftUI

/// Sheet for adding or editing an event.
struct EventEditor: View {
    @Environment(PlannerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PlannerEvent
    @FocusState private var titleFocused: Bool

    init(event: PlannerEvent) {
        _draft = State(initialValue: event)
    }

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
                    Button("Delete", role: .destructive) {
                        store.deleteEvent(draft.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Event" : "Save") {
                    store.saveEvent(draft)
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

    private var components: DatePickerComponents {
        draft.isAllDay ? [.date] : [.date, .hourAndMinute]
    }

    /// Writable calendars, plus the event's own calendar even if it's read-only.
    private var selectableCalendars: [PlannerCalendar] {
        store.calendars.filter { $0.isWritable || $0.id == draft.calendarID }
    }
}
