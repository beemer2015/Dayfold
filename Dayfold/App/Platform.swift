import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// What differs between the Mac app and the iPhone and iPad app, in one place, so the screens both of
// them share don't have to ask which one they are in.

/// Words that name the device, for text shown to the person.
enum DeviceText {
    /// "this Mac", "this iPhone" or "this iPad".
    @MainActor static var this: String { "this \(name)" }

    /// "a Mac", "an iPhone" or "an iPad".
    @MainActor static var one: String {
        #if os(macOS)
        "a Mac"
        #else
        "an \(name)"
        #endif
    }

    @MainActor static var name: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// The same for code that may run off the main thread, where an iPhone can't be told from an iPad.
    static var anywhere: String {
        #if os(macOS)
        "this Mac"
        #else
        "this device"
        #endif
    }

    /// What the system calls its settings app.
    static var settingsApp: String {
        #if os(macOS)
        "System Settings"
        #else
        "Settings"
        #endif
    }

    /// The system itself, as in "macOS asks for permission".
    static var system: String {
        #if os(macOS)
        "macOS"
        #else
        "iOS"
        #endif
    }
}

/// The moments in an app's life that Dayfold saves or reloads at.
enum AppLifecycle {
    /// The app may be gone after this: write everything down. An iPhone rarely says when it ends an
    /// app, only when the app leaves the screen, so there that counts too.
    static var mayEnd: [Notification.Name] {
        #if os(macOS)
        [NSApplication.willTerminateNotification]
        #else
        [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification]
        #endif
    }

    static var willTerminate: Notification.Name {
        #if os(macOS)
        NSApplication.willTerminateNotification
        #else
        UIApplication.willTerminateNotification
        #endif
    }

    static var didBecomeActive: Notification.Name {
        #if os(macOS)
        NSApplication.didBecomeActiveNotification
        #else
        UIApplication.didBecomeActiveNotification
        #endif
    }
}

/// Pages of the system's settings that Dayfold sends people to.
@MainActor
enum SystemSettings {
    case notifications, microphone, assistant

    func open() {
        #if os(macOS)
        let address = switch self {
        case .notifications: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        case .microphone: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .assistant: "x-apple.systempreferences:com.apple.Siri-Settings.extension"
        }
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
        #else
        // An iPhone app can only open its own page, which is where its permissions are.
        let address = self == .notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
        if let url = URL(string: address) { UIApplication.shared.open(url) }
        #endif
    }
}

@MainActor
enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension Color {
    /// The surface of cards, tiles and fields.
    static var cardSurface: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }

    /// The thin line around cards and between cells.
    static var hairline: Color {
        #if os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color(uiColor: .separator)
        #endif
    }

    /// What everything else sits on.
    static var screenBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemGroupedBackground)
        #endif
    }

    /// The inside of a box for writing in.
    static var textSurface: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }
}

// MARK: Phone layout

extension EnvironmentValues {
    /// True on the narrow screens with tabs along the bottom: an iPhone, or an iPad window made small.
    /// The Mac and a full-size iPad window have the sidebar, and this is false there.
    @Entry var isPhoneLayout = false
}

extension PlannerStore {
    /// Whether an empty list of tasks should say it is still loading. An iPhone or iPad may have to start
    /// Reminders up first; on a Mac it answers in an instant, so the words there stay as they are.
    var showsLoading: Bool {
        #if os(macOS)
        false
        #else
        isAwaitingTasks
        #endif
    }
}

/// The margins of a full screen of content: roomy on the Mac and iPad, tighter on a phone.
private struct ScreenPadding: ViewModifier {
    @Environment(\.isPhoneLayout) private var isPhone

    func body(content: Content) -> some View {
        if isPhone {
            content.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
        } else {
            content.padding(28)
        }
    }
}

/// A sheet's size. A Mac sheet is as big as it is told to be; an iPhone's fills the screen, and an
/// iPad's has a size of its own.
private struct SheetSize: ViewModifier {
    var width: CGFloat?
    var height: CGFloat?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.frame(width: width, height: height)
        #else
        content
        #endif
    }
}

/// The column of times down the side of a day. An iPhone's text can be set to any size, so there the
/// column grows with it, and a time never breaks across two lines.
private struct TimeColumn: ViewModifier {
    @ScaledMetric private var width: CGFloat

    init(width: CGFloat) { _width = ScaledMetric(wrappedValue: width, relativeTo: .callout) }

    func body(content: Content) -> some View {
        content
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: min(width, 130), alignment: .trailing)
    }
}

extension View {
    @ViewBuilder
    func timeColumn(width: CGFloat, touchWidth: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width, alignment: .trailing)
        #else
        modifier(TimeColumn(width: touchWidth))
        #endif
    }

    /// For a button that shares a form's row with others. An iPhone gives a tap anywhere in a row to
    /// its plain buttons, all of them at once, unless each has a shape of its own.
    @ViewBuilder
    func formRowButton() -> some View {
        #if os(iOS)
        buttonStyle(.bordered).controlSize(.small).lineLimit(1)
        #else
        self
        #endif
    }

    /// A button that reads as a link inside a line of text.
    @ViewBuilder
    func linkButton() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }

    func screenPadding() -> some View { modifier(ScreenPadding()) }
    func sheetSize(width: CGFloat, height: CGFloat? = nil) -> some View { modifier(SheetSize(width: width, height: height)) }

    /// Sizes a popover's content. On an iPhone a popover is a small sheet instead, which takes the
    /// height of what is in it.
    @ViewBuilder
    func popoverSize(width: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width)
        #else
        modifier(FittedPopover(width: width))
        #endif
    }

    /// Gives a popover that opens beside the menu bar panel a plain background. It lies over whatever
    /// other apps show there, and the usual glass takes on so much of that that its text can get lost.
    @ViewBuilder
    func plainPopover(_ isPlain: Bool = true) -> some View {
        #if os(macOS)
        if isPlain { presentationBackground(Color(nsColor: .windowBackgroundColor)) } else { self }
        #else
        self
        #endif
    }

    /// Lets the rows inside be swiped sideways for their actions. From iOS 27; before that the same
    /// actions are in the menu that a touch-and-hold brings up.
    @ViewBuilder
    func swipeableRows() -> some View {
        #if os(iOS)
        if #available(iOS 27.0, *) { swipeActionsContainer() } else { self }
        #else
        self
        #endif
    }
}

extension Edge {
    /// The side a popover opens on: the one asked for on the Mac, and the one with room for it on an iPad.
    static func popoverSide(_ edge: Edge) -> Edge? {
        #if os(macOS)
        edge
        #else
        nil
        #endif
    }
}

#if os(iOS)
private struct FittedPopover: ViewModifier {
    let width: CGFloat
    /// Not the size class: inside an iPad's popover that says "compact" too.
    @Environment(\.isPhoneLayout) private var isPhone
    @State private var height: CGFloat = 320

    func body(content: Content) -> some View {
        if isPhone {
            // It scrolls where it can't be as tall as it would like: on a phone on its side, or in large text.
            ScrollView {
                content
                    .frame(idealWidth: 420, maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .padding(.top, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .presentationDetents([.height(height + 16)])
            .presentationDragIndicator(.visible)
            // On its side the phone would fill the whole screen with it, and leave no way to pull it away.
            .presentationCompactAdaptation(horizontal: .automatic, vertical: .sheet)
            .presentationBackground(Color.cardSurface)
        } else {
            // A month to pick a day from is laid out for fingers, and needs more room than on the Mac. With the
            // keyboard up there may still be too little, and then it scrolls.
            ScrollView { content }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: max(width, 320))
        }
    }
}
#endif
