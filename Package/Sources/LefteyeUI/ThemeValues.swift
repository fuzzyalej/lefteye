import Foundation

@propertyWrapper
struct Points: Decodable, Equatable, Sendable {
    let wrappedValue: CGFloat

    init(from decoder: any Decoder) throws {
        wrappedValue = try CGFloat(from: decoder) * decoder.themeScale
    }
}

@propertyWrapper
struct WholePoints: Decodable, Equatable, Sendable {
    let wrappedValue: CGFloat

    init(from decoder: any Decoder) throws {
        wrappedValue = try CGFloat(from: decoder).scaled(by: decoder.themeScale, steps: 1)
    }
}

@propertyWrapper
struct ColumnPoints: Decodable, Equatable, Sendable {
    let wrappedValue: CGFloat

    init(from decoder: any Decoder) throws {
        wrappedValue = try CGFloat(from: decoder).scaled(by: decoder.themeScale * decoder.columnScale, steps: 1)
    }
}

@propertyWrapper
struct HalfPoints: Decodable, Equatable, Sendable {
    let wrappedValue: CGFloat

    init(from decoder: any Decoder) throws {
        wrappedValue = try CGFloat(from: decoder).scaled(by: decoder.themeScale, steps: 2)
    }
}

@propertyWrapper
struct OptionalWholePoints: Decodable, Equatable, Sendable {
    let wrappedValue: CGFloat?

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        wrappedValue = try value.decodeNil() ? nil : WholePoints(from: decoder).wrappedValue
    }
}

extension CodingUserInfoKey {
    static let themeScale = CodingUserInfoKey(rawValue: "com.lefteye.themeScale")!
    static let columnScale = CodingUserInfoKey(rawValue: "com.lefteye.columnScale")!
}

extension Decoder {
    fileprivate var themeScale: CGFloat {
        userInfo[.themeScale] as? CGFloat ?? 1
    }

    fileprivate var columnScale: CGFloat {
        userInfo[.columnScale] as? CGFloat ?? 1
    }
}

extension CGFloat {
    fileprivate func scaled(by scale: CGFloat, steps: CGFloat) -> CGFloat {
        guard scale != 1, self != 0 else { return self }
        let rounded = (self * scale * steps).rounded() / steps
        return rounded == 0 ? (self < 0 ? -1 : 1) / steps : rounded
    }
}

struct ThemeColor: Decodable, Equatable, Sendable {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard text.count == 7, text.first == "#", let value = Int(text.dropFirst(), radix: 16) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(text) is not a #RRGGBB color")
        }
        red = CGFloat(value >> 16 & 0xFF) / 0xFF
        green = CGFloat(value >> 8 & 0xFF) / 0xFF
        blue = CGFloat(value & 0xFF) / 0xFF
    }
}

enum ColorName: String, CaseIterable, CodingKey, Decodable, Sendable {
    case page, text, codeFill, codeText, codeSymbol, codeLine, inlineFill, inlineText
    case tableHeaderFill, tableHeaderText, tableStripe, quoteFill, secondary, symbol, link, caret
    case heading, headingMinor, headingFill, headingOnFill, quoteText, quoteLine, tableLine, strongLine, hairline
    case marker, checkboxLine, checkboxFill, checkboxMark, imageLine, imageBackdrop, selection, windowTitle, windowLine
    case changeMark, removalMark
}
