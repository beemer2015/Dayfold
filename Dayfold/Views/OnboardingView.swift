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
                    detail: "Dayfold shows what's already there and syncs every change back, so \(Self.otherDevices) stay up to date.",
                    symbol: "calendar.badge.checkmark"
                ) {
                    Task { await store.connectApple() }
                }
                choice(
                    title: "Keep everything on \(DeviceText.this)",
                    detail: "Events and tasks are stored only in Dayfold. You can connect Apple's apps later in Settings.",
                    symbol: "internaldrive"
                ) {
                    store.useLocal()
                }
            }
            .disabled(store.isConnecting)

            if store.isConnecting { ProgressView().controlSize(.small) }
            Text("Notes and habits are always stored on \(DeviceText.this).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .sheetSize(width: 480)
        .interactiveDismissDisabled()
    }

    #if os(macOS)
    private static let otherDevices = "your iPhone and Watch"
    #else
    private static let otherDevices = "your Mac and Watch"
    #endif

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
