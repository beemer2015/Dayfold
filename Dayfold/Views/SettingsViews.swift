import SwiftUI

/// First-run choice of where events and tasks live.
struct OnboardingView: View {
    @Environment(PlannerStore.self) private var store

    var body: some View {
        VStack(spacing: 18) {
            Image("MenuBarIcon")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .foregroundStyle(.tint)
            Text("Welcome to Dayfold").font(.title.weight(.bold))
            Text("Your calendar, tasks, habits and notes in one place. Where should your events and tasks live?")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                choice(
                    title: "Use Apple Calendar and Reminders",
                    detail: "Dayfold shows what's already there and syncs every change back, so your iPhone and Watch stay up to date.",
                    symbol: "calendar.badge.checkmark"
                ) {
                    Task { await store.connectApple() }
                }
                choice(
                    title: "Keep everything on this Mac",
                    detail: "Events and tasks are stored only in Dayfold. You can connect Apple's apps later in Settings.",
                    symbol: "internaldrive"
                ) {
                    store.useLocal()
                }
            }
            .disabled(store.isConnecting)

            if store.isConnecting { ProgressView().controlSize(.small) }
            Text("Notes and habits are always stored on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 480)
        .interactiveDismissDisabled()
    }

    private func choice(title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground(cornerRadius: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// The tabs of the Settings window. A feature that needs settings adds a case here and one `Tab` below.
enum SettingsTab: Hashable {
    case general, notifications

    /// Which tab a freshly opened Settings window shows. Debug builds can open straight onto a tab
    /// with `--scene settings-<name>`, for checking it by eye.
    static var initial: SettingsTab {
        #if DEBUG
        if CommandLine.arguments.contains("settings-notifications") { return .notifications }
        #endif
        return .general
    }
}

/// The Settings window: one tab per area, so each feature adds a tab instead of lengthening one form.
struct SettingsView: View {
    @State private var tab = SettingsTab.initial

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) { GeneralSettingsPane() }
            Tab("Notifications", systemImage: "bell.badge", value: SettingsTab.notifications) { NotificationSettingsPane() }
        }
    }
}

struct GeneralSettingsPane: View {
    @Environment(PlannerStore.self) private var store
    @State private var confirmSample = false
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("menuBarShowsCount") private var menuBarShowsCount = true

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    Text("Match System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
            }
            Section("Menu bar") {
                Toggle("Show how many tasks are left today", isOn: $menuBarShowsCount)
            }
            NotesSettingsSection()
            Section("Events and tasks") {
                LabeledContent("Stored in") {
                    Text(store.mode == .apple ? "Apple Calendar and Reminders" : "This Mac")
                }
                if store.mode == .apple {
                    Button("Switch to This Mac") { store.useLocal() }
                } else {
                    Button("Connect Apple Calendar and Reminders…") {
                        Task { await store.connectApple() }
                    }
                    .disabled(store.isConnecting)
                }
                Text("Switching doesn't delete anything. Each place keeps its own events and tasks; notes and habits always stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Sample data") {
                Button("Load Sample Data…") { confirmSample = true }
                Text("Replaces the events, tasks, notes and habits stored on this Mac with an example week.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Replace what's stored on this Mac with sample data?", isPresented: $confirmSample) {
            Button("Replace", role: .destructive) { store.loadSampleData() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current local events, tasks, notes and habits will be removed. Apple Calendar and Reminders aren't affected.")
        }
    }
}
