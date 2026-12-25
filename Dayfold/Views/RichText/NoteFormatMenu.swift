import SwiftUI
#if os(macOS)
import AppKit
#endif

/// What the app's Format menu formats: the note open in the planner, while it can be typed in and its
/// window is the one in front. The open note editor publishes itself here and withdraws when it goes.
@MainActor
@Observable
final class NoteFormatTarget {
    static let shared = NoteFormatTarget()

    private(set) var marks: RichMarks = []
    private(set) var kind: RichBlock.Kind = .paragraph
    private(set) var isAvailable = false

    @ObservationIgnored private var perform: ((NoteFormatAction) -> Void)?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var canFormat = false
    #if os(macOS)
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshAvailability() }
            })
        }
    }

    func setWindow(_ window: NSWindow?, owner: UUID) {
        guard self.owner == owner else { return }
        self.window = window
        refreshAvailability()
    }
    #else
    private init() {}
    #endif

    func publish(owner: UUID, canFormat: Bool, marks: RichMarks, kind: RichBlock.Kind, perform: @escaping (NoteFormatAction) -> Void) {
        self.owner = owner
        self.canFormat = canFormat
        self.perform = perform
        if self.marks != marks { self.marks = marks }
        if self.kind != kind { self.kind = kind }
        refreshAvailability()
    }

    func withdraw(owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        perform = nil
        canFormat = false
        #if os(macOS)
        window = nil
        #endif
        refreshAvailability()
    }

    func run(_ action: NoteFormatAction) {
        guard isAvailable else { return }
        perform?(action)
    }

    #if DEBUG && os(macOS)
    var debugState: String {
        "available \(isAvailable), canFormat \(canFormat), perform \(perform != nil), window \(window.map { "\($0.windowNumber) key \($0.isKeyWindow)" } ?? "none"), key \(NSApp.keyWindow?.windowNumber ?? -1)"
    }
    #endif

    private func refreshAvailability() {
        #if os(macOS)
        let available = canFormat && perform != nil && (window?.isKeyWindow ?? false)
        #else
        let available = canFormat && perform != nil
        #endif
        if isAvailable != available { isAvailable = available }
    }
}

#if os(macOS)
/// Tells the Format menu which window the note editor is in.
struct WindowReader: NSViewRepresentable {
    var onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: NSView {
        var onChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onChange?(window)
        }
    }
}
#endif

/// The Format menu in the menu bar. Everything is greyed out unless a note is open to type in.
struct FormatCommands: View {
    private var target = NoteFormatTarget.shared

    var body: some View {
        Group {
            mark("Bold", .bold, "b")
            mark("Italic", .italic, "i")
            mark("Underline", .underline, "u")
            mark("Strikethrough", .strikethrough, "x", shift: true)
            mark("Highlight", .highlight, "h", shift: true)
            mark("Monospaced", .code)
            Divider()
            style("Title", .heading1)
            style("Heading", .heading2)
            style("Subheading", .heading3)
            style("Body", .paragraph)
            Divider()
            style("Bulleted List", .bullet, "7")
            style("Numbered List", .numbered, "9")
            style("Checklist", .todo, "l")
            Button("Tick Checklist Item") { target.run(.toggleCheck) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            style("Quote", .quote)
        }
        .disabled(!target.isAvailable)
    }

    @ViewBuilder
    private func mark(_ title: String, _ mark: RichMarks, _ key: KeyEquivalent? = nil, shift: Bool = false) -> some View {
        let toggle = Toggle(title, isOn: Binding(
            get: { target.isAvailable && target.marks.contains(mark) },
            set: { _ in target.run(.mark(mark)) }
        ))
        if let key {
            toggle.keyboardShortcut(key, modifiers: shift ? [.command, .shift] : .command)
        } else {
            toggle
        }
    }

    @ViewBuilder
    private func style(_ title: String, _ kind: RichBlock.Kind, _ key: KeyEquivalent? = nil) -> some View {
        let isOn = target.isAvailable && (target.kind == kind || (kind == .todo && target.kind == .done))
        let toggle = Toggle(title, isOn: Binding(
            get: { isOn },
            set: { _ in
                // A paragraph style is chosen, not switched off; a list chosen again ends the list.
                let isStyle = [.paragraph, .heading1, .heading2, .heading3].contains(kind)
                if !(isStyle && isOn) { target.run(.kind(kind)) }
            }
        ))
        if let key {
            toggle.keyboardShortcut(key, modifiers: [.command, .shift])
        } else {
            toggle
        }
    }
}
