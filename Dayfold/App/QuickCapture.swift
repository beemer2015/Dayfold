import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The system-wide shortcuts on offer for opening the quick-capture panel from any app.
enum CaptureShortcut: String, CaseIterable, Identifiable {
    case off, controlOptionK, controlOptionCommandK, optionShiftSpace

    static let defaultsKey = "captureShortcut"
    static let standard = CaptureShortcut.controlOptionK

    static var current: CaptureShortcut {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(CaptureShortcut.init(rawValue:)) ?? standard
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .controlOptionK: "⌃⌥K"
        case .controlOptionCommandK: "⌃⌥⌘K"
        case .optionShiftSpace: "⌥⇧Space"
        }
    }

    fileprivate var keyCode: UInt32 {
        self == .optionShiftSpace ? UInt32(kVK_Space) : UInt32(kVK_ANSI_K)
    }

    fileprivate var modifiers: UInt32 {
        switch self {
        case .off: 0
        case .controlOptionK: UInt32(controlKey | optionKey)
        case .controlOptionCommandK: UInt32(controlKey | optionKey | cmdKey)
        case .optionShiftSpace: UInt32(optionKey | shiftKey)
        }
    }
}

/// Registers one system-wide keyboard shortcut. This is the long-standing Carbon hot key call: it
/// works inside the sandbox and needs no Accessibility permission, because macOS only tells us
/// that our own combination was pressed, never what else is typed.
@MainActor
final class GlobalHotKey {
    static let shared = GlobalHotKey()

    var onPress: () -> Void = {}
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Switches to `shortcut`. Returns false if macOS refused it, usually because another app has it.
    @discardableResult
    func apply(_ shortcut: CaptureShortcut) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard shortcut != .off else { return true }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4459_464C) /* "DYFL" */, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        hotKey = ref
        return true
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in GlobalHotKey.shared.onPress() }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

/// A small floating field, in the style of Spotlight, for adding a task, event or note without
/// bringing the planner forward. It takes the keyboard without making Dayfold the active app.
@MainActor
final class QuickCapturePanel: NSObject, NSWindowDelegate {
    static let shared = QuickCapturePanel()

    var store: PlannerStore?
    private var panel: KeyablePanel?

    func toggle() {
        if panel?.isVisible == true { close() } else { show() }
    }

    /// - Parameter prefill: Text to start with. Normally empty; debug scenes use it to show the preview row.
    func show(prefill: String = "") {
        guard let store else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // The panel is a fixed, see-through canvas tall enough for the field and its preview row; the
        // glass card sits at its top and grows downward inside it, so the window never has to resize.
        let size = NSSize(width: 640, height: 190)
        // A fresh view each time, so the field always starts empty.
        let content = QuickCaptureView(text: prefill, close: { [weak self] in self?.close() })
            .frame(width: size.width, height: size.height, alignment: .top)
            .environment(store)
        panel.contentView = NSHostingView(rootView: content)
        // On the screen the pointer is on, about a quarter of the way down, where the eye already is.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - visible.height * 0.24 - size.height)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 80),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        return panel
    }
}

/// A borderless panel refuses the keyboard unless told otherwise.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

private struct QuickCaptureView: View {
    @Environment(PlannerStore.self) private var store
    @State var text = ""
    var close: () -> Void

    @State private var confirmation: String?
    @FocusState private var isFocused: Bool

    private var parsed: ParsedEntry { QuickParser().parse(text) }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let confirmation {
                Label(confirmation, systemImage: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .lineLimit(1)
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    Image("MenuBarIcon").foregroundStyle(.tint)
                    TextField("Add to Dayfold — “Call the bank tomorrow 3pm”", text: $text)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($isFocused)
                        .onSubmit(add)
                        .onKeyPress(.escape) {
                            close()
                            return .handled
                        }
                }
                .padding(18)
                if hasText {
                    Divider()
                    HStack(alignment: .center, spacing: 10) {
                        ParsePreview(entry: parsed)
                        Spacer(minLength: 0)
                        Text("Return to add").font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            }
        }
        .frame(width: 580)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
        // Room for the shadow, which the transparent panel would otherwise clip.
        .padding(.horizontal, 30)
        .padding(.top, 20)
        .padding(.bottom, 40)
        .appAccentTint()
        .onAppear { isFocused = true }
    }

    private func add() {
        let entry = parsed
        guard store.add(entry) != nil else { return }
        confirmation = "Added \(entry.kind.label.lowercased()): \(entry.title)"
        Task {
            try? await Task.sleep(for: .milliseconds(850))
            close()
        }
    }
}
