import SwiftUI

enum PhoneTab: Hashable {
    case today, calendar, tasks, notes, habits

    /// Which tab a screen of the planner belongs to.
    init(_ item: SidebarItem) {
        switch item {
        case .today, .upcoming, .review: self = .today
        case .calendar: self = .calendar
        case .tasks, .folder, .label: self = .tasks
        case .notes: self = .notes
        case .habits: self = .habits
        }
    }

    /// The screen a tab opens on.
    var home: SidebarItem {
        switch self {
        case .today: .today
        case .calendar: .calendar
        case .tasks: .tasks
        case .notes: .notes
        case .habits: .habits
        }
    }
}

/// Dayfold on a phone. `AppState.selection` says which screen is showing, as it does everywhere else,
/// so an alert, Spotlight or a Shortcut lands in the right place; the tabs only follow it.
struct PhoneTabs: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(VoiceNotes.self) private var voice: VoiceNotes?
    @Environment(FocusTimer.self) private var focus: FocusTimer?
    /// Where each tab was left, so coming back to it finds the same folder or page.
    @State private var places: [PhoneTab: SidebarItem] = [:]

    private var tab: PhoneTab { PhoneTab(app.selection ?? .today) }

    private func place(in tab: PhoneTab) -> SidebarItem {
        if self.tab == tab, let selection = app.selection { return selection }
        return places[tab] ?? tab.home
    }

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { new in
            // Tapping the tab you are on goes back to its first screen, and the calendar back to today.
            if new == tab, new == .calendar { app.calendarDate = Date() }
            app.selection = new == tab ? new.home : place(in: new)
        })) {
            Tab("Today", systemImage: "sun.max", value: PhoneTab.today) { today }
            Tab("Calendar", systemImage: "calendar", value: PhoneTab.calendar) {
                NavigationStack { PhoneCalendar() }
            }
            Tab("Tasks", systemImage: "checklist", value: PhoneTab.tasks) {
                NavigationStack { PhoneTasks(place: place(in: .tasks)) }
            }
            Tab("Notes", systemImage: "note.text", value: PhoneTab.notes) { PhoneNotes() }
            Tab("Habits", systemImage: "flame", value: PhoneTab.habits) {
                NavigationStack { HabitsView().background(Color.screenBackground) }
            }
        }
        .addBar(isShown: showsAddBar)
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: app.selection, initial: true) { _, selection in
            if let selection { places[PhoneTab(selection)] = selection }
        }
    }

    /// A note fills the screen, so there the bar only comes up for something the note doesn't show itself.
    private var showsAddBar: Bool {
        guard tab == .notes, let noteID = app.selectedNoteID, store.notes.contains(where: { $0.id == noteID }) else { return true }
        return RunningBar.isNeeded(voice: voice, focus: focus, openNoteID: noteID)
    }

    /// Today, with Upcoming and Review one step behind it.
    private var today: some View {
        let place = place(in: .today)
        return NavigationStack(path: Binding(
            get: { place == .today ? [] : [place] },
            set: { app.selection = $0.last ?? .today }
        )) {
            TodayView()
                .background(Color.screenBackground)
                .navigationDestination(for: SidebarItem.self) { item in
                    Group {
                        if item == .review { ReviewView() } else { UpcomingView() }
                    }
                    .background(Color.screenBackground)
                }
        }
    }

}

private extension View {
    @ViewBuilder
    func addBar(isShown: Bool) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isShown) { AddBar() }
        } else {
            tabViewBottomAccessory { AddBar() }
        }
    }
}

/// What has no tab of its own, in the corner of Today.
struct PhoneMoreMenu: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Upcoming", systemImage: "calendar.day.timeline.left") { app.selection = .upcoming }
            Button("Review", systemImage: "chart.bar") { app.selection = .review }
            Divider()
            Button("Assistant", systemImage: "sparkles") { app.showAssistant = true }
            TemplateMenu(store: store, app: app)
            Divider()
            Button("Settings", systemImage: "gearshape") { app.showSettings = true }
        }
    }
}

// MARK: - Tasks

/// All tasks, or one folder's or tag's, chosen from the row of chips at the top.
private struct PhoneTasks: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let place: SidebarItem

    private var filter: TaskFilter {
        switch place {
        case .folder(let id) where store.folder(id) != nil: .folder(id)
        case .label(let tag): .label(tag)
        default: .all
        }
    }

    var body: some View {
        TasksView(filter: filter)
            .id(filter)
            .background(Color.screenBackground)
            .safeAreaBar(edge: .top) { chips }
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    chip("All", item: .tasks)
                    ForEach(store.folders) { folder in
                        chip(folder.name, item: .folder(folder.id), color: folder.color)
                            .contextMenu {
                                TemplateMenu(store: store, app: app, folderID: folder.id)
                                Button("Save as Template", systemImage: "square.on.square") {
                                    let open = store.tasks.filter { $0.folderID == folder.id && !$0.isDone }
                                    if let template = store.saveAsTemplate(open, name: folder.name) { app.openTemplates(template.id) }
                                }
                                .disabled(store.openTaskCount(folderID: folder.id) == 0)
                            }
                    }
                    ForEach(store.taskTags.prefix(10), id: \.self) { tag in chip("#\(tag)", item: .label(tag)) }
                    Button("New Folder", systemImage: "folder.badge.plus") { app.showNewFolder = true }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 34)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            .onChange(of: place, initial: true) { _, place in
                withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(place, anchor: .center) }
            }
        }
    }

    private func chip(_ title: String, item: SidebarItem, color: Color? = nil) -> some View {
        let isOn = place == item
        return Button {
            app.selection = item
        } label: {
            HStack(spacing: 6) {
                if let color {
                    Image(systemName: "folder.fill").font(.footnote).foregroundStyle(isOn ? Color.white : color)
                }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .background(isOn ? Color.appAccent : Color.cardSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .id(item)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
