import SwiftUI

/// The colour used for highlights, ticks and buttons. Chosen in Settings.
enum AccentChoice: String, CaseIterable, Identifiable {
    case teal, blue, indigo, purple, pink, red, orange, green, graphite

    static let defaultsKey = "accentChoice"
    static let standard = AccentChoice.teal

    static var current: AccentChoice {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AccentChoice.init(rawValue:)) ?? standard
    }

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// Each colour has its own light and dark variant.
    var color: Color {
        switch self {
        case .teal: Color("AccentColor")
        case .blue: Self.system(.systemBlue)
        case .indigo: Self.system(.systemIndigo)
        case .purple: Self.system(.systemPurple)
        case .pink: Self.system(.systemPink)
        case .red: Self.system(.systemRed)
        case .orange: Self.system(.systemOrange)
        case .green: Self.system(.systemGreen)
        case .graphite: Self.system(.systemGray)
        }
    }

    #if os(macOS)
    private static func system(_ color: NSColor) -> Color { Color(nsColor: color) }
    #else
    private static func system(_ color: UIColor) -> Color { Color(uiColor: color) }
    #endif
}

extension Color {
    /// Dayfold's accent colour. Use this, not `Color.appAccent`, so the choice in Settings applies everywhere.
    static var appAccent: Color { AccentChoice.current.color }
}

/// How much room list rows take.
enum RowDensity: String, CaseIterable, Identifiable {
    case comfortable, compact

    static let defaultsKey = "rowDensity"

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Vertical padding inside a task or event row.
    var rowPadding: CGFloat { self == .compact ? 3 : 6.5 }
    /// Whether rows show their second line of chips (folder, tags, subtasks).
    var showsDetails: Bool { self == .comfortable }
}

private struct AccentTint: ViewModifier {
    @AppStorage(AccentChoice.defaultsKey) private var choice = AccentChoice.standard.rawValue

    func body(content: Content) -> some View {
        content
            .tint(AccentChoice(rawValue: choice)?.color ?? AccentChoice.standard.color)
            #if os(macOS)
            // Views that read `Color.appAccent` directly are rebuilt when the choice changes. (On an iPhone or
            // iPad, where the choice is made in a sheet over them, `MobileRootView` does this.)
            .id(choice)
            #endif
    }
}

extension View {
    /// Applies the chosen accent colour to everything inside. Put it at the root of each window.
    func appAccentTint() -> some View { modifier(AccentTint()) }
}
