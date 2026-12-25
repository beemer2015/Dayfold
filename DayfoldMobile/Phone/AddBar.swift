import SwiftUI

/// The bar above a phone's tabs. It opens the add sheet and starts a voice note from any screen, and
/// while something is running (a recording, a focus countdown) it shows that instead.
struct AddBar: View {
    @Environment(AppState.self) private var app
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    /// Inline when the tabs have shrunk to make room while scrolling.
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.dynamicTypeSize) private var textSize

    private var isInline: Bool { placement == .inline }

    var body: some View {
        Group {
            if RunningBar.isNeeded(voice: voice, focus: focus, openNoteID: nil) {
                RunningBar(isInline: isInline) { app.openQuickAdd() }
            } else {
                HStack(spacing: 4) { add }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The bar keeps its height whatever the text size, like the tabs under it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private var add: some View {
        Button { app.openQuickAdd() } label: {
            HStack(spacing: 9) {
                Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.tint)
                Text(isInline || textSize > .xLarge ? "Add or find…" : "Add a task, event or note…")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a task, event or note, or search")
        if let voice, voice.canRecord, !isInline {
            RunningBarButton("Record a voice note", "mic.fill") { Task { await voice.startRecording(into: nil) } }
                .foregroundStyle(.secondary)
                .disabled(voice.isStarting)
        }
    }
}

// MARK: - The sheet it opens

/// The phone's version of the ⌘K panel. Something added without a day or folder goes to the ones on screen.
struct QuickAddSheet: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var contentHeight: CGFloat = 200

    private var day: Date? {
        switch app.selection {
        case .today: Date()
        case .calendar: app.calendarDate
        default: nil
        }
    }

    private var folderID: String? {
        guard case .folder(let id) = app.selection, store.folder(id) != nil else { return nil }
        return id
    }

    var body: some View {
        ScrollView {
            QuickAddPanel(defaultDay: day, defaultFolderID: folderID) { app.closeQuickAdd() }
                .padding(.top, 8)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Just tall enough for the line and what it makes, so the screen it came from stays in view.
        .presentationDetents([.height(min(max(contentHeight, 180), 420))])
        .presentationDragIndicator(.visible)
        // With the phone on its side too, where a sheet otherwise fills the screen and can't be pulled away.
        .presentationCompactAdaptation(horizontal: .automatic, vertical: .sheet)
        .presentationBackground(Color.cardSurface)
    }
}
