import AppKit

@testable import LefteyeUI

@MainActor
struct Look {
    private let text: NSAttributedString
    private static var descriptions: [ObjectIdentifier: (object: AnyObject, text: String)] = [:]

    init(_ page: AttributedPage) {
        text = NSAttributedString(attributedString: page.storage.textStorage!)
    }

    func firstDifference(from other: Look) -> String? {
        guard text.string == other.text.string else { return "text" }
        var location = 0
        while location < text.length {
            var range = NSRange()
            var otherRange = NSRange()
            let one = text.attributes(at: location, effectiveRange: &range)
            let two = other.text.attributes(at: location, effectiveRange: &otherRange)
            for key in Set(one.keys).union(two.keys) {
                let values = [one[key], two[key]].map { $0.map(Self.describe) ?? "none" }
                if values[0] != values[1] { return "\(key.rawValue) at \(location): \(values[0]) instead of \(values[1])" }
            }
            location = min(range.location + range.length, otherRange.location + otherRange.length)
        }
        return nil
    }

    private static func describe(_ value: Any) -> String {
        guard type(of: value) is AnyClass else { return plainDescription(value) }
        let object = value as AnyObject
        if let known = descriptions[ObjectIdentifier(object)] { return known.text }
        let text = objectDescription(object)
        descriptions[ObjectIdentifier(object)] = (object, text)
        return text
    }

    private static func objectDescription(_ object: AnyObject) -> String {
        switch object {
        case let color as NSColor:
            return [NSAppearance.Name.aqua, .darkAqua].map { name in
                var text = ""
                NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                    let color = color.usingColorSpace(.sRGB)!
                    text = "\(color.redComponent) \(color.greenComponent) \(color.blueComponent) \(color.alphaComponent)"
                }
                return text
            }.joined(separator: "/")
        case let font as NSFont: return "\(font.fontName) \(font.pointSize) \(font.fontDescriptor.matrix.map { "\($0)" } ?? "")"
        case let text as NSAttributedString:
            var parts = [text.string]
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
                parts += attributes.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue)=\(describe($0.value))" }
            }
            return parts.joined(separator: ",")
        case let image as InlineImage: return "\(image.key)"
        case let object as BlockAttachment: return "\(object.left) \(object.right) \(describe(object.content))"
        case is NSParagraphStyle, is NSNumber, is NSString: return "\(object)"
        default: return plainDescription(object)
        }
    }

    private static func describe(_ content: any BlockContent) -> String {
        switch content {
        case let table as TableContent:
            return "table \(table.isRightToLeft) " + table.rows.flatMap(\.cells).map { describe($0.text.text) }.joined(separator: "|")
        case let matter as FrontMatterContent:
            return "front matter " + matter.items.map { describe($0.whole.text) + "\($0.labelSource)\($0.valueSource)" }.joined(separator: "|")
        case let code as CodeContent: return "code " + code.lines.map { describe($0.text) }.joined(separator: "|")
        case let image as ImageContent: return "image \(image.source) \(describe(image.caption.text))"
        case let html as HTMLLinesContent: return "html " + html.lines.map { $0.map { "\($0.key)" }.joined(separator: ",") }.joined(separator: "|")
        default: return "unknown"
        }
    }

    private static func plainDescription(_ value: Any) -> String {
        let mirror = Mirror(reflecting: value)
        guard !mirror.children.isEmpty else { return "\(value)" }
        return "\(type(of: value))(" + mirror.children.map { "\($0.label ?? ""):\(describe($0.value))" }.joined(separator: " ") + ")"
    }
}
