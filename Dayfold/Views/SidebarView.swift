import SwiftUI

struct SidebarView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var newFolderColor = Palette.hexes[4]

    var body: some View {
        @Bindable var app = app
        List(selection: $app.selection) {
            Section {
                Label("Today", systemImage: "sun.max")
                    .badge(todayCount)
                    .tag(SidebarItem.today)
                Label("Upcoming", systemImage: "calendar.day.timeline.left").tag(SidebarItem.upcoming)
                Label("Calendar", systemImage: "calendar").tag(SidebarItem.calendar)
                Label("Tasks", systemImage: "checklist")
                    .badge(store.tasks.filter { !$0.isDone }.count)
                    .tag(SidebarItem.tasks)
                Label("Habits", systemImage: "flame").tag(SidebarItem.habits)
                Label("Notes", systemImage: "note.text").tag(SidebarItem.notes)
                Label("Review", systemImage: "chart.bar").tag(SidebarItem.review)
            }
            #if os(macOS)
            SidebarProjects()
            #endif
            Section("Folders") {
                ForEach(store.folders) { folder in
                    Label {
                        Text(folder.name)
                    } icon: {
                        Image(systemName: "folder.fill").foregroundStyle(folder.color)
                    }
                    .badge(store.openTaskCount(folderID: folder.id))
                    .tag(SidebarItem.folder(folder.id))
                    .dropDestination(for: String.self) { items, _ in
                        _ = moveTasks(items, to: folder)
                    }
                    .contextMenu {
                        TemplateMenu(store: store, app: app, folderID: folder.id)
                        Button("Save as Template", systemImage: "square.on.square") {
                            let open = store.tasks.filter { $0.folderID == folder.id && !$0.isDone }
                            if let template = store.saveAsTemplate(open, name: folder.name) { app.openTemplates(template.id) }
                        }
                        .disabled(store.openTaskCount(folderID: folder.id) == 0)
                    }
                }
            }
            if !store.taskTags.isEmpty {
                Section("Tags") {
                    ForEach(store.taskTags.prefix(10), id: \.self) { tag in
                        Label(tag, systemImage: "number")
                            .badge(store.tasks.filter { !$0.isDone && $0.tags.contains(tag) }.count)
                            .tag(SidebarItem.label(tag))
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        // Sidebar icons take the system accent unless told otherwise.
        .labelStyle(SidebarLabelStyle())
        // A bar, not a plain inset: the list fades out as it scrolls beneath the month.
        .safeAreaBar(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                SidebarMonth()
                    #if os(iOS)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    #endif
                    .padding(.bottom, 4)
                Button {
                    showNewFolder = true
                } label: {
                    Label("New Folder", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .popover(isPresented: $showNewFolder, arrowEdge: .top) {
                    NewFolderForm(name: $newFolderName, color: $newFolderColor) { showNewFolder = false }
                        .frame(width: 280)
                }

                Label(
                    store.mode == .apple ? "Apple Calendar & Reminders" : "Stored on \(DeviceText.this)",
                    systemImage: store.mode == .apple ? "arrow.triangle.2.circlepath" : "internaldrive"
                )
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help(store.mode == .apple
                    ? "Events and tasks sync with Apple Calendar and Reminders. Change this in Settings."
                    : "Events and tasks are kept only in Dayfold. Change this in Settings.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            #if os(iOS)
            // Coloured folders sliding by underneath would smudge the days.
            .background(.thickMaterial)
            #endif
        }
        #if os(iOS)
        // The sidebar stays as wide as it is, so its text stops growing before words have to be broken.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        #endif
    }

    private var todayCount: Int {
        store.tasks(on: Date()).filter { !$0.isDone }.count + store.overdueTasks.count
    }

    private func moveTasks(_ payloads: [String], to folder: Folder) -> Bool {
        var moved = false
        for payload in payloads where payload.hasPrefix("task:") {
            guard var task = store.task(String(payload.dropFirst(5))) else { continue }
            task.folderID = folder.id
            store.saveTask(task)
            moved = true
        }
        return moved
    }
}

/// Names a new folder and gives it a colour. The folder is then shown.
struct NewFolderForm: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @Binding var name: String
    @Binding var color: String
    var close: () -> Void
    #if os(iOS)
    @FocusState private var isNameFocused: Bool
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Folder").font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                #if os(iOS) // The Mac does this by itself.
                .focused($isNameFocused)
                .onAppear { isNameFocused = true }
                #endif
                .onSubmit(create)
            ColorSwatches(selection: $color)
            HStack {
                Spacer()
                Button("Cancel", action: close)
                Button("Create", action: create)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
    }

    private func create() {
        guard let folder = store.addFolder(name: name, colorHex: color) else { return }
        name = ""
        close()
        app.selection = .folder(folder.id)
    }
}

struct ColorSwatches: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Palette.hexes, id: \.self) { hex in
                Button {
                    selection = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 20, height: 20)
                        .overlay {
                            if selection == hex {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Colour \(hex)")
            }
        }
    }
}

/// Colours sidebar icons with the accent chosen in Settings. An icon that sets its own colour keeps it.
private struct SidebarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            #if os(macOS)
            configuration.icon.foregroundStyle(Color.appAccent)
            #else
            SidebarIcon(icon: configuration.icon)
            #endif
        }
    }
}

#if os(iOS)
/// An iPad can fill the chosen row with the accent colour, where an icon in the same colour would vanish.
private struct SidebarIcon<Icon: View>: View {
    let icon: Icon
    @Environment(\.backgroundProminence) private var prominence

    var body: some View { icon.foregroundStyle(prominence == .increased ? Color.white : Color.appAccent) }
}
#endif
