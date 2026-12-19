import AppKit
import LefteyeCore

struct TextStyle: Hashable {
    enum Color: Hashable {
        case named(ColorName)
        case calloutText(Callout)
        case calloutTitle(Callout)
    }

    var family: String
    var size: CGFloat
    var lineHeight: CGFloat
    var weight: Int
    var isItalic = false
    var tracking: CGFloat
    var color: Color
    var isHeading = false
    var isCode = false
    var symbol = ColorName.symbol
    var hasTabularFigures = false
    var underline: CGFloat = 0
    var underlineOffset: CGFloat = 0
    var codeSize: CGFloat?

    var request: FontBook.Request {
        FontBook.Request(family: family, size: size, weight: weight, isItalic: isItalic, hasTabularFigures: hasTabularFigures)
    }
}

@MainActor
final class PageStyle {
    let theme: Theme
    let colors: Palette
    let fonts: FontBook

    init(theme: Theme, colors: Palette? = nil, fonts: FontBook? = nil) {
        self.theme = theme
        self.colors = colors ?? Palette(theme.colors)
        self.fonts = fonts ?? FontBook()
    }

    func color(_ color: TextStyle.Color) -> NSColor {
        switch color {
        case .named(let name): colors[name]
        case .calloutText(let kind): colors[kind].text
        case .calloutTitle(let kind): colors[kind].title
        }
    }

    func font(_ style: TextStyle) -> NSFont {
        fonts.font(style.request)
    }

    func label(_ text: String, _ style: TextStyle) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: font(style), .foregroundColor: color(style.color)]
        if style.tracking != 0 { attributes[.tracking] = style.tracking }
        return NSAttributedString(string: text, attributes: attributes)
    }
}

extension Theme {
    var bodyText: TextStyle {
        TextStyle(
            family: fonts.body, size: body.size, lineHeight: body.lineHeight, weight: body.weight, tracking: body.tracking,
            color: .named(.text))
    }

    var quoteText: TextStyle {
        TextStyle(
            family: fonts.body, size: quote.size, lineHeight: quote.lineHeight, weight: quote.weight, isItalic: quote.italic,
            tracking: quote.tracking, color: .named(.quoteText))
    }

    func calloutText(_ kind: Callout) -> TextStyle {
        TextStyle(
            family: fonts.body, size: callout.size, lineHeight: callout.lineHeight, weight: body.weight, tracking: body.tracking,
            color: .calloutText(kind))
    }

    func calloutTitle(_ kind: Callout) -> TextStyle {
        TextStyle(
            family: fonts[callout.titleFont], size: callout.titleSize, lineHeight: callout.lineHeight, weight: callout.titleWeight,
            isItalic: callout.titleItalic, tracking: body.tracking, color: .calloutTitle(kind))
    }

    func headingText(_ level: Int) -> TextStyle {
        let heading = headings[level - 1]
        return TextStyle(
            family: fonts[heading.font], size: heading.size, lineHeight: heading.lineHeight, weight: heading.weight,
            isItalic: heading.italic, tracking: heading.tracking, color: .named(heading.color), isHeading: true,
            underline: heading.underline, underlineOffset: heading.underlineOffset)
    }

    func codeText(_ color: ColorName) -> TextStyle {
        TextStyle(
            family: fonts.code, size: code.size, lineHeight: code.lineHeight, weight: code.weight, tracking: 0, color: .named(color),
            isCode: true)
    }

    var placeholderText: TextStyle {
        TextStyle(
            family: fonts.label, size: image.altSize, lineHeight: image.altLineHeight, weight: body.weight, isItalic: image.altItalic,
            tracking: image.altTracking, color: .named(.secondary))
    }
}
