import Foundation
import LefteyeCore

public struct Theme: Decodable, Sendable {
    public let number: Int
    public let id: String
    public let name: String
    public let purpose: String
    let fonts: Fonts
    let layout: Layout
    let body: Body
    let strong: Strong
    let emphasis: Emphasis
    let strike: Strike
    let link: Link
    let inlineCode: InlineCode
    let headings: [Heading]
    let list: List
    let checkbox: Checkbox
    let quote: Quote
    let callout: CalloutBox
    let code: Code
    let table: Table
    let image: Image
    let frontMatter: FrontMatter
    let rule: Rule
    let editing: Editing
    let changes: Changes
    let window: Window
    let colors: Appearances
}

extension Theme {
    enum FontRole: String, Decodable, Sendable {
        case body, heading, code, label
    }

    struct Fonts: Decodable, Sendable {
        let body: String
        let heading: String
        let code: String
        let label: String

        subscript(role: FontRole) -> String {
            switch role {
            case .body: body
            case .heading: heading
            case .code: code
            case .label: label
            }
        }
    }

    struct Layout: Decodable, Sendable {
        @ColumnPoints var columnWidth: CGFloat
        @WholePoints var bodyIndent: CGFloat
        @WholePoints var gutter: CGFloat
        @WholePoints var topInset: CGFloat
        @WholePoints var bottomInset: CGFloat
        @WholePoints var paragraphGap: CGFloat
        @WholePoints var listGap: CGFloat
        @WholePoints var blockGap: CGFloat
        @WholePoints var firstLineIndent: CGFloat
        let wideBlocks: Bool
        @WholePoints var narrowColumn: CGFloat
        let narrowWindow: CGFloat
        let narrowMargin: CGFloat
    }

    struct Body: Decodable, Sendable {
        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let weight: Int
        @Points var tracking: CGFloat
    }

    struct Strong: Decodable, Sendable {
        let weight: Int
    }

    struct Emphasis: Decodable, Sendable {
        enum Style: String, Decodable, Sendable { case italic, slant, underline }

        let style: Style
        let angle: CGFloat
        @HalfPoints var lineWidth: CGFloat
        @HalfPoints var lineOffset: CGFloat
    }

    struct Strike: Decodable, Sendable {
        @HalfPoints var lineWidth: CGFloat
        let heightShare: CGFloat
        let color: ColorName
    }

    struct Link: Decodable, Sendable {
        @HalfPoints var underline: CGFloat
        @HalfPoints var underlineOffset: CGFloat
        let weight: Int
    }

    struct InlineCode: Decodable, Sendable {
        @Points var size: CGFloat
        let weight: Int
        let fill: Bool
        @HalfPoints var padX: CGFloat
        @HalfPoints var padY: CGFloat
        @Points var radius: CGFloat
        @HalfPoints var lineWidth: CGFloat
        let unbrokenLength: Int
    }

    struct Heading: Decodable, Sendable {
        let level: Int
        let font: FontRole
        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let weight: Int
        let italic: Bool
        @Points var tracking: CGFloat
        let color: ColorName
        @WholePoints var spaceBefore: CGFloat
        @WholePoints var spaceAfter: CGFloat
        @HalfPoints var underline: CGFloat
        @HalfPoints var underlineOffset: CGFloat
        @WholePoints var ruleAbove: CGFloat
        @WholePoints var ruleBelow: CGFloat
        @WholePoints var ruleGap: CGFloat
        let ruleColor: ColorName
        let fill: ColorName?
        @WholePoints var fillBleed: CGFloat
        let outdent: Bool
    }
}

extension Theme {
    struct List: Decodable, Sendable {
        enum Bullet: String, Decodable, Sendable { case disc, ring, square, dash, plus }

        @WholePoints var indent: CGFloat
        @HalfPoints var markerGap: CGFloat
        @WholePoints var itemGap: CGFloat
        let bullets: [Bullet]
        @HalfPoints var bulletSize: CGFloat
        @HalfPoints var bulletDrop: CGFloat
        let numberWeight: Int
        @Points var ringWidth: CGFloat
        @Points var dashWidth: CGFloat
    }

    struct Checkbox: Decodable, Sendable {
        enum Shape: String, Decodable, Sendable { case box, circle, brackets }
        enum Mark: String, Decodable, Sendable { case check, cross, x }

        static let smallestHitSide: CGFloat = 24

        let shape: Shape
        @HalfPoints var size: CGFloat
        @Points var radius: CGFloat
        @Points var lineWidth: CGFloat
        let mark: Mark
        @Points var markWidth: CGFloat
        let doneText: ColorName
        let markLines: [[CGPoint]]
    }

    struct Quote: Decodable, Sendable {
        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let weight: Int
        @Points var tracking: CGFloat
        let italic: Bool
        @WholePoints var insetLeft: CGFloat
        @WholePoints var insetRight: CGFloat
        @WholePoints var padLeft: CGFloat
        @WholePoints var padRight: CGFloat
        @WholePoints var padY: CGFloat
        let fill: Bool
        @Points var radius: CGFloat
        @WholePoints var barWidth: CGFloat
        @Points var barRadius: CGFloat
        @WholePoints var barOffset: CGFloat
    }

    struct CalloutBox: Decodable, Sendable {
        enum Placement: String, Decodable, Sendable { case above, runIn, side, frame, margin }

        let layout: Placement
        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let fill: Bool
        @Points var radius: CGFloat
        @WholePoints var padX: CGFloat
        @WholePoints var padY: CGFloat
        @WholePoints var lineTop: CGFloat
        @WholePoints var lineRight: CGFloat
        @WholePoints var lineBottom: CGFloat
        @WholePoints var lineLeft: CGFloat
        @WholePoints var lineOffset: CGFloat
        let lineColor: LineColor
        let icon: Bool
        @HalfPoints var iconSize: CGFloat
        @HalfPoints var iconGap: CGFloat
        @Points var titleSize: CGFloat
        let titleWeight: Int
        let titleItalic: Bool
        let titleFont: FontRole
        @WholePoints var titleGap: CGFloat
        @WholePoints var sideWidth: CGFloat
        @WholePoints var sidePadX: CGFloat
        let sideFill: Bool
        let iconScale: CGFloat
    }

    enum LineColor: Decodable, Equatable, Sendable {
        case type
        case named(ColorName)

        init(from decoder: any Decoder) throws {
            let text = try decoder.singleValueContainer().decode(String.self)
            self = text == "type" ? .type : .named(try ColorName(from: decoder))
        }
    }

    struct Code: Decodable, Sendable {
        enum LanguageLabel: String, Decodable, Sendable { case none, corner, frame }

        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let weight: Int
        let fill: Bool
        @Points var radius: CGFloat
        @WholePoints var padX: CGFloat
        @WholePoints var padY: CGFloat
        @WholePoints var lineWidth: CGFloat
        @WholePoints var lineLeft: CGFloat
        @WholePoints var insetLeft: CGFloat
        let languageLabel: LanguageLabel
        let wrapIndent: Int
        let tabWidth: Int
    }
}

extension Theme {
    struct Table: Decodable, Sendable {
        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let font: FontRole
        @WholePoints var cellPadX: CGFloat
        @WholePoints var cellPadY: CGFloat
        @WholePoints var edgePad: CGFloat
        @Points var headerSize: CGFloat
        let headerFont: FontRole
        let headerWeight: Int
        let headerItalic: Bool
        @HalfPoints var headerUnderline: CGFloat
        @HalfPoints var headerUnderlineOffset: CGFloat
        let headerFill: Bool
        let stripes: Bool
        @Points var radius: CGFloat
        @HalfPoints var lineTop: CGFloat
        @HalfPoints var lineBottom: CGFloat
        @HalfPoints var lineHeader: CGFloat
        @HalfPoints var lineRow: CGFloat
        @HalfPoints var lineColumn: CGFloat
        @HalfPoints var lineOuter: CGFloat
        let firstColumnWeight: Int
        @WholePoints var shortColumn: CGFloat
        @WholePoints var scrollingColumn: CGFloat
        let longWordShare: CGFloat
    }

    struct Image: Decodable, Sendable {
        enum Alignment: String, Decodable, Sendable { case left, center }

        @Points var radius: CGFloat
        @HalfPoints var lineWidth: CGFloat
        @Points var altSize: CGFloat
        @WholePoints var altLineHeight: CGFloat
        let altItalic: Bool
        @Points var altTracking: CGFloat
        @WholePoints var altGap: CGFloat
        let altAlign: Alignment
        @OptionalWholePoints var maxWidth: CGFloat?
        let inlineLabelShare: CGFloat
        let inlineHeightShare: CGFloat
        let htmlSizeLimit: CGFloat
        let dimming: CGFloat
    }

    struct FrontMatter: Decodable, Sendable {
        enum Arrangement: String, Decodable, Sendable { case row, stack, grid }

        let layout: Arrangement
        @Points var size: CGFloat
        @WholePoints var lineHeight: CGFloat
        let labelWeight: Int
        let valueWeight: Int
        let font: FontRole
        @WholePoints var labelWidth: CGFloat
        @WholePoints var labelGap: CGFloat
        @WholePoints var columnGap: CGFloat
        @WholePoints var rowGap: CGFloat
        @WholePoints var padX: CGFloat
        @WholePoints var padY: CGFloat
        let fill: Bool
        @Points var radius: CGFloat
        @HalfPoints var lineTop: CGFloat
        @HalfPoints var lineBottom: CGFloat
        @HalfPoints var lineOuter: CGFloat
        @WholePoints var padBottom: CGFloat
        @WholePoints var spaceAfter: CGFloat
        let columns: Int
    }

    struct Rule: Decodable, Sendable {
        enum Shape: String, Decodable, Sendable { case line, dots }
        enum Alignment: String, Decodable, Sendable { case left, center }

        let shape: Shape
        @HalfPoints var lineWidth: CGFloat
        let color: ColorName
        @Points var radius: CGFloat
        @OptionalWholePoints var width: CGFloat?
        let align: Alignment
        @HalfPoints var dotSize: CGFloat
        @HalfPoints var dotGap: CGFloat
        @WholePoints var space: CGFloat
        let dotCount: Int
    }

    struct Editing: Decodable, Sendable {
        enum Markers: String, Decodable, Sendable { case gutter }

        let markers: Markers
        let symbolWeight: Int
        @HalfPoints var caretWidth: CGFloat
        let blockFill: Bool
    }

    struct Changes: Decodable, Sendable {
        @HalfPoints var barWidth: CGFloat
        @WholePoints var barOffset: CGFloat
        @Points var barRadius: CGFloat
        @HalfPoints var removalSize: CGFloat
        let holdTime: Double
        let fadeTime: Double
    }

    struct Window: Decodable, Sendable {
        let titleFont: String
        @Points var titleSize: CGFloat
        let titleWeight: Int
        let lineWidth: CGFloat
        let minWidth: CGFloat
        let minHeight: CGFloat
    }
}

extension Theme {
    struct Appearances: Decodable, Sendable {
        let light: Colors
        let dark: Colors
    }

    struct Colors: Decodable, Sendable {
        struct CalloutColors: Decodable, Sendable {
            let title: ThemeColor
            let line: ThemeColor
            let fill: ThemeColor
            let text: ThemeColor
        }

        private struct CalloutKey: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }

            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        private let named: [ColorName: ThemeColor]
        private let callouts: [Callout: CalloutColors]

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: ColorName.self)
            named = try Dictionary(
                uniqueKeysWithValues: ColorName.allCases.map { ($0, try container.decode(ThemeColor.self, forKey: $0)) })
            let all = try decoder.container(keyedBy: CalloutKey.self)
            let nested = try all.nestedContainer(keyedBy: CalloutKey.self, forKey: CalloutKey(stringValue: "callouts"))
            callouts = try Dictionary(
                uniqueKeysWithValues: Callout.allCases.map {
                    ($0, try nested.decode(CalloutColors.self, forKey: CalloutKey(stringValue: $0.rawValue)))
                })
        }

        subscript(name: ColorName) -> ThemeColor { named[name]! }
        subscript(callout: Callout) -> CalloutColors { callouts[callout]! }
    }
}

extension Callout {
    static let allCases: [Callout] = [.note, .tip, .important, .warning, .caution]
}
