import UIKit

/// How each kind of block looks in the iPhone and iPad note editor. The counterpart of the Mac's
/// `RichTextStyler.swift`, which leans on AppKit's list and heading styles; here a paragraph's kind is
/// an attribute of its own, and `RichTextView` draws the bullets, numbers and tick circles itself.
enum RichTheme {
    static let highlight = UIColor { traits in
        UIColor.systemYellow.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.42 : 0.38)
    }

    static var bodySize: CGFloat { UIFont.preferredFont(forTextStyle: .body).pointSize }

    static func size(_ kind: RichBlock.Kind) -> CGFloat {
        let size: CGFloat = switch kind {
        case .heading1: 28
        case .heading2: 22
        case .heading3: 19
        default: 17
        }
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
    }

    static func font(kind: RichBlock.Kind, marks: RichMarks) -> UIFont {
        let size = size(kind)
        let weight: UIFont.Weight = kind == .heading1 ? .bold : (kind.isHeading || marks.contains(.bold)) ? .semibold : .regular
        let font = marks.contains(.code) ? UIFont.monospacedSystemFont(ofSize: size - 1, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        guard marks.contains(.italic), let italic = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) else { return font }
        return UIFont(descriptor: italic, size: font.pointSize)
    }

    /// How far a block's text is set in, which is where its bullet, number, circle or bar goes.
    static func indent(_ kind: RichBlock.Kind) -> CGFloat {
        guard kind.isListItem || kind == .quote else { return 0 }
        return kind == .quote ? 16 : UIFontMetrics(forTextStyle: .body).scaledValue(for: kind.isCheck ? 32 : 28)
    }

    static func paragraphStyle(_ kind: RichBlock.Kind) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = kind.isListItem ? 5 : 9
        style.paragraphSpacingBefore = switch kind {
        case .heading1: 6
        case .heading2: 10
        case .heading3: 8
        default: 0
        }
        style.firstLineHeadIndent = indent(kind)
        style.headIndent = indent(kind)
        return style
    }

    static func attributes(kind: RichBlock.Kind, marks: RichMarks, link: String? = nil, ordinal: Int? = nil) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(kind: kind, marks: marks),
            // Ticked items are dimmed and not struck through, as on the Mac.
            .foregroundColor: (kind == .done || kind == .quote) ? UIColor.secondaryLabel : UIColor.label,
            .paragraphStyle: paragraphStyle(kind),
            .richKind: kind.rawValue,
            .richMarks: marks.rawValue,
        ]
        if let ordinal { attributes[.richOrdinal] = ordinal }
        if marks.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if marks.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if marks.contains(.highlight) { attributes[.backgroundColor] = highlight }
        if let link, let url = URL(string: link) { attributes[.link] = url }
        return attributes
    }
}

extension NSAttributedString.Key {
    /// The kind of the paragraph a character is in (`RichBlock.Kind`'s raw value).
    static let richKind = NSAttributedString.Key("app.dayfold.kind")
    /// The character's own formatting (`RichMarks`' raw value).
    static let richMarks = NSAttributedString.Key("app.dayfold.marks")
    /// The number shown beside an item of a numbered list.
    static let richOrdinal = NSAttributedString.Key("app.dayfold.ordinal")
}

/// Turns a `RichDocument` into the text the editor shows, and reads one back from what it holds.
enum RichTextStyler {
    /// One paragraph as the editor shows it: the block, its number if it has one, and the line break after it.
    struct Line: Equatable {
        var block: RichBlock
        var ordinal: Int?
        var length: Int { block.utf16Count + 1 }
    }

    static func lines(of document: RichDocument) -> [Line] {
        zip(document.blocks, document.ordinals).map { Line(block: $0, ordinal: $1) }
    }

    static func attributedString(for lines: some Sequence<Line>) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for line in lines {
            for run in line.block.runs where !run.text.isEmpty {
                out.append(NSAttributedString(string: run.text, attributes: RichTheme.attributes(kind: line.block.kind, marks: run.marks, link: run.link, ordinal: line.ordinal)))
            }
            out.append(NSAttributedString(string: "\n", attributes: RichTheme.attributes(kind: line.block.kind, marks: line.block.runs.last?.marks ?? [], ordinal: line.ordinal)))
        }
        return out
    }

    /// For other apps, which know nothing of Dayfold's lists: bullets, numbers and ticks written out.
    static func exported(_ document: RichDocument) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let ordinals = document.ordinals
        for (index, block) in document.blocks.enumerated() {
            let marker = switch block.kind {
            case .bullet: "•\t"
            case .numbered: "\(ordinals[index] ?? 1).\t"
            case .todo: "☐\t"
            case .done: "☑\t"
            default: ""
            }
            // Part of a single line is only its words.
            let prefix = document.blocks.count > 1 ? marker : ""
            for run in [RichRun(prefix)] + block.runs + (index < document.blocks.count - 1 ? [RichRun("\n")] : []) {
                var attributes = RichTheme.attributes(kind: block.kind, marks: run.marks, link: run.link)
                for key in [NSAttributedString.Key.richKind, .richMarks, .foregroundColor, .paragraphStyle] { attributes[key] = nil }
                out.append(NSAttributedString(string: run.text, attributes: attributes))
            }
        }
        return out
    }

    static func kind(of attributes: [NSAttributedString.Key: Any]?) -> RichBlock.Kind {
        (attributes?[.richKind] as? String).flatMap(RichBlock.Kind.init(rawValue:)) ?? .paragraph
    }

    /// A paragraph goes by the first of its characters that says what it is part of.
    private static func kind(in range: NSRange, of text: NSAttributedString) -> RichBlock.Kind {
        var kind: RichBlock.Kind?
        text.enumerateAttribute(.richKind, in: range) { value, _, stop in
            kind = (value as? String).flatMap(RichBlock.Kind.init(rawValue:))
            if kind != nil { stop.pointee = true }
        }
        return kind ?? .paragraph
    }

    static func marks(of attributes: [NSAttributedString.Key: Any]) -> RichMarks {
        RichMarks(rawValue: attributes[.richMarks] as? Int ?? 0)
    }

    /// Reads the document back. The line break at the very end belongs to the last paragraph and doesn't start another.
    static func document(from text: NSAttributedString) -> RichDocument {
        let string = text.string as NSString
        var blocks: [RichBlock] = []
        var location = 0
        repeat {
            let rest = NSRange(location: location, length: string.length - location)
            let newline = string.range(of: "\n", options: .literal, range: rest)
            let end = newline.location == NSNotFound ? string.length : newline.location
            let kind = kind(in: NSRange(location: location, length: min(end + 1, string.length) - location), of: text)
            var runs: [RichRun] = []
            if end > location {
                text.enumerateAttributes(in: NSRange(location: location, length: end - location)) { attributes, range, _ in
                    let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
                    runs.append(RichRun(string.substring(with: range), marks(of: attributes), link: link))
                }
            }
            blocks.append(RichBlock(kind, runs).normalized())
            location = end + 1
        } while location < string.length
        return RichDocument(blocks: blocks)
    }

    // MARK: Text from other apps

    /// What pasted rich text means in Dayfold's terms, keeping only the formatting notes support.
    static func foreignDocument(_ foreign: NSAttributedString) -> RichDocument {
        let cleaned = NSMutableAttributedString(attributedString: foreign)
        for (target, replacement) in [("\r\n", "\n"), ("\r", "\n"), ("\u{2029}", "\n"), ("\u{2028}", "\n"), ("\u{FFFC}", "")] {
            cleaned.mutableString.replaceOccurrences(of: target, with: replacement, options: [], range: NSRange(location: 0, length: cleaned.length))
        }
        let string = cleaned.string as NSString
        var blocks: [RichBlock] = []
        var location = 0
        while location <= string.length {
            let rest = NSRange(location: location, length: string.length - location)
            let newline = string.range(of: "\n", options: .literal, range: rest)
            let end = newline.location == NSNotFound ? string.length : newline.location
            var kind = RichBlock.Kind.paragraph
            var start = location
            if location < string.length {
                let attributes = cleaned.attributes(at: location, effectiveRange: nil)
                kind = foreignKind(of: attributes)
                // A list's marker comes as text of its own, "<tab>•<tab>"; the editor draws its own.
                let line = string.substring(with: NSRange(location: location, length: end - location))
                if let marker = line.range(of: #"^\t?[^\t\n]{1,8}\t"#, options: .regularExpression),
                   (attributes[.paragraphStyle] as? NSParagraphStyle)?.textLists.isEmpty == false {
                    start += line.utf16.distance(from: line.startIndex, to: marker.upperBound)
                }
            }
            var runs: [RichRun] = []
            if end > start {
                cleaned.enumerateAttributes(in: NSRange(location: start, length: end - start)) { attributes, range, _ in
                    let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
                    runs.append(RichRun(string.substring(with: range), foreignMarks(of: attributes, kind: kind), link: link))
                }
            }
            blocks.append(RichBlock(kind, runs).normalized())
            location = end + 1
        }
        // A copied line usually ends in a line break, which would leave an empty paragraph behind.
        if blocks.count > 1, blocks.last?.text.isEmpty == true { blocks.removeLast() }
        return RichDocument(blocks: blocks)
    }

    private static func foreignKind(of attributes: [NSAttributedString.Key: Any]) -> RichBlock.Kind {
        if let list = (attributes[.paragraphStyle] as? NSParagraphStyle)?.textLists.last {
            switch list.markerFormat {
            case .box: return .todo
            case .check: return .done
            default: return list.isOrdered ? .numbered : .bullet
            }
        }
        // Headings arrive as nothing but large bold paragraphs.
        guard let font = attributes[.font] as? UIFont, font.fontDescriptor.symbolicTraits.contains(.traitBold) else { return .paragraph }
        switch font.pointSize {
        case 24...: return .heading1
        case 19...: return .heading2
        case 17.5...: return .heading3
        default: return .paragraph
        }
    }

    /// A page's own background is not highlighting, nor is the underline every link has an underline.
    private static func foreignMarks(of attributes: [NSAttributedString.Key: Any], kind: RichBlock.Kind) -> RichMarks {
        var marks: RichMarks = []
        if let font = attributes[.font] as? UIFont {
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.traitBold), !kind.isHeading { marks.insert(.bold) }
            if traits.contains(.traitItalic) { marks.insert(.italic) }
            if traits.contains(.traitMonoSpace) { marks.insert(.code) }
        }
        if let value = attributes[.underlineStyle] as? Int, value != 0, attributes[.link] == nil { marks.insert(.underline) }
        if let value = attributes[.strikethroughStyle] as? Int, value != 0 { marks.insert(.strikethrough) }
        if let color = attributes[.backgroundColor] as? UIColor {
            var saturation: CGFloat = 0, alpha: CGFloat = 0
            if color.getHue(nil, saturation: &saturation, brightness: nil, alpha: &alpha), alpha > 0.1, saturation > 0.2 { marks.insert(.highlight) }
        }
        return marks
    }
}
