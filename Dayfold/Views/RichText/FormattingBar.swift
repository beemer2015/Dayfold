import SwiftUI

/// Bold, lists and the rest for the rich note editor. Buttons light up for the current selection.
struct FormattingBar: View {
    var controller: RichEditorController

    private static let styles: [(kind: RichBlock.Kind, name: String)] = [
        (.paragraph, "Body"), (.heading1, "Title"), (.heading2, "Heading"), (.heading3, "Subheading"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(Self.styles, id: \.kind) { style in
                    Button(style.name) { if controller.kind != style.kind { controller.setKind(style.kind) } }
                }
                Divider()
                Toggle("Monospaced", isOn: Binding(get: { controller.marks.contains(.code) }, set: { _ in controller.toggle(.code) }))
            } label: {
                Text(Self.styles.first { $0.kind == controller.kind }?.name ?? "Body")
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
        BarButton(symbol: symbol, help: help, isOn: controller.marks.contains(mark)) { controller.toggle(mark) }
    }

    private func block(_ kind: RichBlock.Kind, _ symbol: String, _ help: String) -> some View {
        let isOn = controller.kind == kind || (kind == .todo && controller.kind == .done)
        return BarButton(symbol: symbol, help: help, isOn: isOn) { controller.setKind(kind) }
    }
}

private struct BarButton: View {
    var symbol: String
    var help: String
    var isOn: Bool
    var action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color.accentColor : Color.primary.opacity(0.8))
                .frame(width: 28, height: 24)
                .background(isOn ? Color.accentColor.opacity(0.16) : isHovering ? Color.primary.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
