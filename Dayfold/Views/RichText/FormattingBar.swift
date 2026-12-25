import SwiftUI

/// Bold, lists and the rest for a note, rich or Markdown. Buttons light up for the current selection.
struct FormattingBar: View {
    var marks: RichMarks
    var kind: RichBlock.Kind
    var perform: (NoteFormatAction) -> Void
    /// The short bar for a task's notes: bold, italic, strikethrough and the three lists. Underline and
    /// highlight are left out because Reminders would show their `<u>` and `<mark>` tags.
    var isCompact = false

    private static let styles: [(kind: RichBlock.Kind, name: String)] = [
        (.paragraph, "Body"), (.heading1, "Title"), (.heading2, "Heading"), (.heading3, "Subheading"),
    ]

    var body: some View {
        if isCompact {
            HStack(spacing: 2) {
                mark(.bold, "bold", "Bold (⌘B)")
                mark(.italic, "italic", "Italic (⌘I)")
                mark(.strikethrough, "strikethrough", "Strikethrough (⇧⌘X)")
                separator
                block(.bullet, "list.bullet", "Bulleted list (⇧⌘7)")
                block(.numbered, "list.number", "Numbered list (⇧⌘9)")
                block(.todo, "checklist", "Checklist (⇧⌘L)")
            }
            .fixedSize()
            .focusable(false)
        } else {
            fullBar
        }
    }

    private var fullBar: some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(Self.styles, id: \.kind) { style in
                    Button(style.name) { if kind != style.kind { perform(.kind(style.kind)) } }
                }
                Divider()
                Toggle("Monospaced", isOn: Binding(get: { marks.contains(.code) }, set: { _ in perform(.mark(.code)) }))
            } label: {
                Text(Self.styles.first { $0.kind == kind }?.name ?? "Body")
                    .font(.callout)
                    .frame(width: 84, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Paragraph style")

            separator
            mark(.bold, "bold", "Bold (⌘B)")
            mark(.italic, "italic", "Italic (⌘I)")
            mark(.underline, "underline", "Underline (⌘U)")
            mark(.strikethrough, "strikethrough", "Strikethrough (⇧⌘X)")
            mark(.highlight, "highlighter", "Highlight (⇧⌘H)")
            separator
            block(.bullet, "list.bullet", "Bulleted list (⇧⌘7)")
            block(.numbered, "list.number", "Numbered list (⇧⌘9)")
            block(.todo, "checklist", "Checklist (⇧⌘L)")
            block(.quote, "text.quote", "Quote")
        }
        .fixedSize()
        .focusable(false)
    }

    private var separator: some View {
        Divider().frame(height: 16).padding(.horizontal, 5)
    }

    private func mark(_ mark: RichMarks, _ symbol: String, _ help: String) -> some View {
        BarButton(symbol: symbol, help: help, isOn: marks.contains(mark)) { perform(.mark(mark)) }
    }

    private func block(_ blockKind: RichBlock.Kind, _ symbol: String, _ help: String) -> some View {
        let isOn = kind == blockKind || (blockKind == .todo && kind == .done)
        return BarButton(symbol: symbol, help: help, isOn: isOn) { perform(.kind(blockKind)) }
    }
}

private struct BarButton: View {
    var symbol: String
    var help: String
    var isOn: Bool
    var action: () -> Void
    @State private var isHovering = false

    #if os(macOS)
    private static let symbolSize: CGFloat = 13
    private static let size = CGSize(width: 28, height: 24)
    #else
    private static let symbolSize: CGFloat = 17
    private static let size = CGSize(width: 38, height: 36)
    #endif

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Self.symbolSize, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color.appAccent : Color.primary.opacity(0.8))
                .frame(width: Self.size.width, height: Self.size.height)
                .background(isOn ? Color.appAccent.opacity(0.16) : isHovering ? Color.primary.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
