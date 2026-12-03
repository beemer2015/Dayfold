import AppKit

/// Fonts, colours and paragraph styles for each kind of block: the one place the note editor's look is decided.
enum RichTheme {
    static let bodySize: CGFloat = NSFont.systemFontSize  // 13, the size SwiftUI's .body uses on macOS
    static let bulletMarker = NSTextList.MarkerFormat.disc
    static let numberMarker = NSTextList.MarkerFormat("{decimal}.")
    static let todoMarker = NSTextList.MarkerFormat("○")
    static let doneMarker = NSTextList.MarkerFormat("✓")
    static let quoteMarker = NSTextList.MarkerFormat("“")

    static let highlight = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor.systemYellow.withAlphaComponent(dark ? 0.42 : 0.38)
    }

    static func size(_ kind: RichBlock.Kind) -> CGFloat {
        switch kind {
        case .heading1: 22
        case .heading2: 17
        case .heading3: 15
        default: bodySize
        }
    }

    static func font(kind: RichBlock.Kind, marks: RichMarks) -> NSFont {
        let size = size(kind)
        let weight: NSFont.Weight = kind == .heading1 ? .bold : (kind.isHeading || marks.contains(.bold)) ? .semibold : .regular
        var font = marks.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        if marks.contains(.italic) {
            let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
            font = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        }
        return font
    }

    static func marker(_ kind: RichBlock.Kind) -> NSTextList.MarkerFormat? {
        switch kind {
        case .bullet: bulletMarker
        case .numbered: numberMarker
        case .todo: todoMarker
        case .done: doneMarker
        case .quote: quoteMarker
        default: nil
        }
    }

    /// `list` is shared by neighbouring items of one list so that numbering runs on.
    static func paragraphStyle(_ kind: RichBlock.Kind, list: NSTextList? = nil) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = kind.isListItem ? 3 : 8
        switch kind {
        case .heading1: style.headerLevel = 1; style.paragraphSpacingBefore = 6
        case .heading2: style.headerLevel = 2; style.paragraphSpacingBefore = 10
        case .heading3: style.headerLevel = 3; style.paragraphSpacingBefore = 8
        default: break
        }
        if let format = marker(kind) { style.textLists = [list ?? NSTextList(markerFormat: format, options: 0)] }
        return style
    }

    static func attributes(kind: RichBlock.Kind, marks: RichMarks, link: String? = nil, paragraphStyle: NSParagraphStyle? = nil) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(kind: kind, marks: marks),
            // A ticked item is dimmed, not struck through: TextKit 2 draws the list marker with the first
            // character's attributes, so a strikethrough would run through the tick as well.
            .foregroundColor: (kind == .done || kind == .quote) ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .paragraphStyle: paragraphStyle ?? self.paragraphStyle(kind),
        ]
        if marks.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if marks.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if marks.contains(.highlight) { attributes[.backgroundColor] = highlight }
        if let link, let url = URL(string: link) { attributes[.link] = url }
        return attributes
    }
}

/// Turns a `RichDocument` into the attributed text the editor shows, and reads one back from whatever the editor holds.
enum RichTextStyler {
    static func attributedString(for document: RichDocument) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var previousKind: RichBlock.Kind?
        var list: NSTextList?
        for (index, block) in document.blocks.enumerated() {
            // One NSTextList per unbroken stretch of the same kind.
            if block.kind != previousKind { list = RichTheme.marker(block.kind).map { NSTextList(markerFormat: $0, options: 0) } }
            previousKind = block.kind
            let style = RichTheme.paragraphStyle(block.kind, list: list)
            for run in block.runs where !run.text.isEmpty {
                out.append(NSAttributedString(string: run.text, attributes: RichTheme.attributes(kind: block.kind, marks: run.marks, link: run.link, paragraphStyle: style)))
            }
            if index < document.blocks.count - 1 {
                out.append(NSAttributedString(string: "\n", attributes: RichTheme.attributes(kind: block.kind, marks: block.runs.last?.marks ?? [], paragraphStyle: style)))
            }
        }
        return out
    }

    /// Attributes for text typed into a block that has no characters of its own yet (the empty last line).
    static func typingAttributes(for kind: RichBlock.Kind, marks: RichMarks = []) -> [NSAttributedString.Key: Any] {
        RichTheme.attributes(kind: kind, marks: marks)
    }

    static func kind(of style: NSParagraphStyle?) -> RichBlock.Kind {
        guard let style else { return .paragraph }
        if let list = style.textLists.last {
            switch list.markerFormat {
            case RichTheme.todoMarker, .box: return .todo
            case RichTheme.doneMarker, .check: return .done
            case RichTheme.quoteMarker: return .quote
            default: return list.isOrdered ? .numbered : .bullet
            }
        }
        switch style.headerLevel {
        case 1: return .heading1
        case 2: return .heading2
        case 3...: return .heading3
        default: return .paragraph
        }
    }

    /// Text from elsewhere (and Dayfold's own text after a trip through RTF, which drops `headerLevel`)
    /// has no heading levels, so large bold paragraphs are taken to be headings.
    static func foreignKind(of attributes: [NSAttributedString.Key: Any]?) -> RichBlock.Kind {
        let kind = self.kind(of: attributes?[.paragraphStyle] as? NSParagraphStyle)
        guard kind == .paragraph, let font = attributes?[.font] as? NSFont, font.fontDescriptor.symbolicTraits.contains(.bold) else { return kind }
        switch font.pointSize {
        case 20...: return .heading1
        case 16.5...: return .heading2
        case 14.5...: return .heading3
        default: return .paragraph
        }
    }

    /// `foreign` is for text from other apps: a page's white or grey background is not highlighting,
    /// and the underline every link arrives with is not an underline the person asked for.
    static func marks(of attributes: [NSAttributedString.Key: Any], kind: RichBlock.Kind, foreign: Bool = false) -> RichMarks {
        var marks: RichMarks = []
        if let font = attributes[.font] as? NSFont {
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.bold), !kind.isHeading { marks.insert(.bold) }
            if traits.contains(.italic) { marks.insert(.italic) }
            if traits.contains(.monoSpace) { marks.insert(.code) }
        }
        if let value = attributes[.underlineStyle] as? Int, value != 0, !(foreign && attributes[.link] != nil) { marks.insert(.underline) }
        if let value = attributes[.strikethroughStyle] as? Int, value != 0 { marks.insert(.strikethrough) }
        if let background = attributes[.backgroundColor], !foreign || isHighlighter(background) { marks.insert(.highlight) }
        return marks
    }

    private static func isHighlighter(_ value: Any) -> Bool {
        guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return false }
        return color.alphaComponent > 0.1 && color.saturationComponent > 0.2
    }

    /// Reads the document back. `trailing` supplies the kind of an empty last line, which has no characters to carry it.
    static func document(from text: NSAttributedString, trailing: [NSAttributedString.Key: Any]? = nil, foreign: Bool = false) -> RichDocument {
        let string = text.string as NSString
        var blocks: [RichBlock] = []
        var location = 0
        while location <= string.length {
            var end = location
            while end < string.length, string.character(at: end) != 0x0A { end += 1 }
            let attributes: [NSAttributedString.Key: Any]? = location < string.length ? text.attributes(at: location, effectiveRange: nil) : trailing
            let kind = foreign ? foreignKind(of: attributes) : self.kind(of: attributes?[.paragraphStyle] as? NSParagraphStyle)
            var runs: [RichRun] = []
            if end > location {
                text.enumerateAttributes(in: NSRange(location: location, length: end - location)) { attributes, range, _ in
                    let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
                    runs.append(RichRun(string.substring(with: range), marks(of: attributes, kind: kind, foreign: foreign), link: link))
                }
            }
            blocks.append(RichBlock(kind, runs).normalized())
            location = end + 1
        }
        return RichDocument(blocks: blocks)
    }

    /// Pasted or dropped text restyled in Dayfold's own fonts and colours, keeping only the formatting notes support.
    static func sanitized(_ foreign: NSAttributedString) -> NSAttributedString {
        attributedString(for: foreignDocument(foreign))
    }

    /// What pasted or dropped text means in Dayfold's terms.
    static func foreignDocument(_ foreign: NSAttributedString) -> RichDocument {
        let cleaned = NSMutableAttributedString(attributedString: foreign)
        for (target, replacement) in [("\r\n", "\n"), ("\r", "\n"), ("\u{2029}", "\n"), ("\u{FFFC}", "")] {
            cleaned.mutableString.replaceOccurrences(of: target, with: replacement, options: [], range: NSRange(location: 0, length: cleaned.length))
        }
        // Some converters (web pages) put a list's marker into the text itself as "<tab>•<tab>"; the editor draws its own.
        if let marker = try? NSRegularExpression(pattern: "^\\t[^\\t\\n]{1,8}\\t", options: [.anchorsMatchLines]) {
            for match in marker.matches(in: cleaned.string, range: NSRange(location: 0, length: cleaned.length)).reversed() {
                let style = cleaned.attribute(.paragraphStyle, at: match.range.location, effectiveRange: nil) as? NSParagraphStyle
                if style?.textLists.isEmpty == false { cleaned.deleteCharacters(in: match.range) }
            }
        }
        return document(from: cleaned, foreign: true)
    }
}
