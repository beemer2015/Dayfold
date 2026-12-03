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
        case .blue: Color(nsColor: .systemBlue)
        case .indigo: Color(nsColor: .systemIndigo)
        case .purple: Color(nsColor: .systemPurple)
        case .pink: Color(nsColor: .systemPink)
        case .red: Color(nsColor: .systemRed)
        case .orange: Color(nsColor: .systemOrange)
        case .green: Color(nsColor: .systemGreen)
        case .graphite: Color(nsColor: .systemGray)
        }
    }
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
            // Views that read `Color.appAccent` directly are rebuilt when the choice changes.
            .id(choice)
    }
}

extension View {
    /// Applies the chosen accent colour to everything inside. Put it at the root of each window.
    func appAccentTint() -> some View { modifier(AccentTint()) }
}
