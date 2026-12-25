import SwiftUI

/// A settings section with a line that explains it: in the form on a Mac, under it on an iPhone or iPad.
struct ExplainedSection<Content: View>: View {
    var title: String
    var explanation: String
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        Section(title) {
            content
            Text(explanation).font(.caption).foregroundStyle(.secondary)
        }
        #else
        Section {
            content
        } header: {
            Text(title)
        } footer: {
            Text(explanation)
        }
        #endif
    }
}

/// Theme, accent colour and row spacing, for the settings form of either app.
struct AppearanceSettingsSections: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(AccentChoice.defaultsKey) private var accent = AccentChoice.standard.rawValue
    @AppStorage(RowDensity.defaultsKey) private var density = RowDensity.comfortable

    var body: some View {
        Section("Theme") {
            Picker("Theme", selection: $appearance) {
                Text("Match System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        ExplainedSection(
            title: "Accent colour",
            explanation: "Used for highlights, ticks and buttons. Folders and calendars keep their own colours."
        ) {
            HStack(spacing: 10) {
                ForEach(AccentChoice.allCases) { choice in
                    Button {
                        accent = choice.rawValue
                    } label: {
                        Circle()
                            .fill(choice.color)
                            .frame(width: 24, height: 24)
                            .overlay {
                                if accent == choice.rawValue {
                                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                                }
                            }
                            .overlay(Circle().strokeBorder(Color.primary.opacity(accent == choice.rawValue ? 0.35 : 0), lineWidth: 2).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .help(choice.label)
                    .accessibilityLabel(choice.label)
                    .accessibilityAddTraits(accent == choice.rawValue ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        ExplainedSection(
            title: "Lists",
            explanation: "Compact fits more on screen: one line per row, with folders and tags tucked away."
        ) {
            Picker("Row spacing", selection: $density) {
                ForEach(RowDensity.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}
