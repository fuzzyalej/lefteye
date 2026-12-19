import AppKit

extension NSAttributedString.Key {
    static let decoration = NSAttributedString.Key("com.lefteye.decoration")
    static let object = NSAttributedString.Key("com.lefteye.object")
    static let inlineCode = NSAttributedString.Key("com.lefteye.inlineCode")
    static let drawnLines = NSAttributedString.Key("com.lefteye.drawnLines")
    static let precedesEmptyEnd = NSAttributedString.Key("com.lefteye.precedesEmptyEnd")
    static let linkDestination = NSAttributedString.Key("com.lefteye.linkDestination")
}

final class ParagraphDecoration: NSObject {
    let topMargin: CGFloat
    let bottomMargin: CGFloat
    let leadingPadding: CGFloat
    let baseline: CGFloat
    let lineHeight: CGFloat
    let overhang: CGFloat
    let rightInset: CGFloat
    let hidesText: Bool
    let padsWrappedCode: Bool
    let background: [any Ornament]
    let foreground: [any Ornament]

    init(
        topMargin: CGFloat, bottomMargin: CGFloat, leadingPadding: CGFloat, baseline: CGFloat, lineHeight: CGFloat,
        overhang: CGFloat, rightInset: CGFloat, hidesText: Bool, padsWrappedCode: Bool, background: [any Ornament], foreground: [any Ornament]
    ) {
        self.topMargin = topMargin
        self.bottomMargin = bottomMargin
        self.leadingPadding = leadingPadding
        self.baseline = baseline
        self.lineHeight = lineHeight
        self.overhang = overhang
        self.rightInset = rightInset
        self.hidesText = hidesText
        self.padsWrappedCode = padsWrappedCode
        self.background = background
        self.foreground = foreground
    }
}

final class InlineCodeStyle: NSObject {
    let ascent: CGFloat
    let descent: CGFloat
    let style: Theme.InlineCode
    let fill: NSColor
    let line: NSColor

    init(font: NSFont, style: Theme.InlineCode, fill: NSColor, line: NSColor) {
        ascent = font.roundedAscent
        descent = font.roundedDescent
        self.style = style
        self.fill = fill
        self.line = line
    }
}

final class DrawnLines: NSObject {
    struct Line: Equatable {
        enum Position: Equatable {
            case below(CGFloat)
            case through(CGFloat)
        }

        let position: Position
        let width: CGFloat
        let color: NSColor
    }

    let lines: [Line]

    init(_ lines: [Line]) {
        self.lines = lines
    }

    override var hash: Int { lines.count }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? DrawnLines)?.lines == lines
    }
}
