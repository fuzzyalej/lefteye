import AppKit
import LefteyeCore

@MainActor
final class BlockWriter {
    private typealias Attributes = [NSAttributedString.Key: Any]

    private struct RunKey: Hashable {
        let styles: Set<Run.Style>
        let text: TextStyle
    }

    private struct ParagraphKey: Hashable {
        let start: CGFloat
        let end: CGFloat
        let isRightToLeft: Bool
        let hang: CGFloat
        let firstLineIndent: CGFloat
        let wrapIndent: CGFloat
        let lineHeight: CGFloat
        let tabInterval: CGFloat
        let growsWithImages: Bool
    }

    private static let tabStopCount = 24
    private static let thinFont = NSFont.systemFont(ofSize: Neighborhood.thinnestLine)
    private static let objectCharacter = "\u{FFFC}"
    static let mostObjects = 1_000

    let style: PageStyle
    let images: ImageStore
    let locale: Locale
    var definitions: [RenderedBlock] = [] {
        didSet { objects = objects.filter { !$0.value.usesDefinitions } }
    }
    var objects: [ObjectKey: WeakAttachment] = [:]
    var columnWidth: CGFloat = 0
    var margin = CGFloat.greatestFiniteMagnitude
    var wrapsCode = true
    var inlineImages: [InlineImage.Key: InlineImage] = [:]
    private let bodyIndent: CGFloat
    private var layouts: [BlockContext: BlockLayout] = [:]
    private var runAttributes: [RunKey: Attributes] = [:]
    private var paragraphStyles: [ParagraphKey: NSParagraphStyle] = [:]

    var theme: Theme { style.theme }

    init(style: PageStyle, bodyIndent: CGFloat, images: ImageStore, locale: Locale) {
        self.style = style
        self.images = images
        self.locale = locale
        self.bodyIndent = bodyIndent
    }

    func write(_ block: RenderedBlock, in context: BlockContext, endsWithNewline: Bool) -> NSAttributedString {
        let text = writeText(block, in: context, endsWithNewline: endsWithNewline)
        guard context.precedesEmptyEnd, endsWithNewline else { return text }
        let marked = NSMutableAttributedString(attributedString: text)
        marked.addAttribute(.precedesEmptyEnd, value: true, range: NSRange(location: marked.length - 1, length: 1))
        return marked
    }

    func write(
        _ block: RenderedBlock, in context: BlockContext, endsWithNewline: Bool, paragraphsAround range: Range<Int>
    ) -> (text: NSAttributedString, location: Int)? {
        guard !context.isObject, !keepsLinesWhole(block), block.isActive || !(context.kind.isCode || block.runs.isEmpty) else { return nil }
        let layout = layout(for: context)
        let text = block.text as NSString
        let length = text.length
        guard range.lowerBound >= 0, range.upperBound <= length else { return nil }
        let before = text.range(of: "\n", options: [.literal, .backwards], range: NSRange(location: 0, length: range.lowerBound))
        let lower = before.location == NSNotFound ? 0 : before.location + 1
        let rest = NSRange(location: range.upperBound, length: length - range.upperBound)
        let after = text.range(of: "\n", options: .literal, range: rest).location
        let isEnd = after == NSNotFound
        let upper = isEnd ? length : after + 1
        let output = inlineText(
            block, layout.text, isRightToLeft: layout.isRightToLeft, insets: layout.left + layout.right,
            labelShare: theme.image.inlineLabelShare, endsWithNewline: isEnd && endsWithNewline, in: lower..<upper)
        addParagraphs(to: output, block, layout, from: lower, total: length + (endsWithNewline ? 1 : 0))
        if isEnd, context.precedesEmptyEnd, endsWithNewline, output.length > 0 {
            output.addAttribute(.precedesEmptyEnd, value: true, range: NSRange(location: output.length - 1, length: 1))
        }
        return (output, lower)
    }

    func emptyBlock(in context: BlockContext) -> EmptyBlock {
        let layout = layout(for: context)
        return EmptyBlock(decoration: layout.decoration(isFirst: true, isLast: true, hang: 0), lineHeight: layout.text.lineHeight)
    }

    private func writeText(_ block: RenderedBlock, in context: BlockContext, endsWithNewline: Bool) -> NSAttributedString {
        let layout = layout(for: context)
        if context.isObject || keepsLinesWhole(block) { return writeObject(block, layout, endsWithNewline: endsWithNewline) }
        if !block.isActive, context.kind.isCode || block.runs.isEmpty {
            return writePlain(endsWithNewline ? block.text + "\n" : block.text, layout)
        }
        let output = inlineText(
            block, layout.text, isRightToLeft: layout.isRightToLeft, insets: layout.left + layout.right,
            labelShare: theme.image.inlineLabelShare, endsWithNewline: endsWithNewline)
        addParagraphs(to: output, block, layout)
        return output
    }

    func inlineText(
        _ block: RenderedBlock, _ style: TextStyle, isRightToLeft: Bool, insets: CGFloat, labelShare: CGFloat, endsWithNewline: Bool = false,
        in part: Range<Int>? = nil
    ) -> NSMutableAttributedString {
        let output = NSMutableAttributedString()
        let text = block.text as NSString
        let shown = part.map { $0.clamped(to: 0..<text.length) } ?? 0..<text.length
        lazy var isAlone = block.text.trimmingCharacters(in: .whitespacesAndNewlines) == Self.objectCharacter
        func append(_ range: Range<Int>, _ styles: Set<Run.Style>) {
            guard !range.isEmpty else { return }
            var attributes = attributes(styles, style)
            if let source = styles.imageSource, let alt = styles.imageText {
                let key = InlineImage.Key(
                    source: source, alt: alt, text: style, insets: insets, isAlone: isAlone, labelShare: labelShare, size: styles.htmlImage)
                attributes[.attachment] = inlineImage(source: source, alt: alt, key)
                attributes[.drawnLines] = nil
            }
            output.append(NSAttributedString(string: text.substring(with: NSRange(range)), attributes: attributes))
        }
        var position = shown.lowerBound
        let first = shown.lowerBound == 0 ? 0 : block.runs.partitioningIndex { $0.range.upperBound > shown.lowerBound }
        for run in block.runs[first...] {
            guard run.range.lowerBound < shown.upperBound else { break }
            let range = run.range.clamped(to: shown)
            append(position..<range.lowerBound, [])
            append(range, run.styles)
            position = range.upperBound
        }
        append(position..<shown.upperBound, [])
        if endsWithNewline { output.append(NSAttributedString(string: "\n", attributes: attributes([], style))) }
        if !block.block.kind.isCode { padInlineCode(in: output, isRightToLeft: isRightToLeft, whole: text, at: shown.lowerBound) }
        return output
    }

    private func writeObjectLines(_ block: RenderedBlock, _ layout: BlockLayout, endsWithNewline: Bool) -> NSAttributedString {
        let object = object(for: block, layout)
        let text = block.text as NSString
        let output = NSMutableAttributedString(string: endsWithNewline ? block.text + "\n" : block.text)
        let lineCount = block.text.utf16.count { $0 == 0x0A } + 1
        let width = max(1, columnWidth - layout.left - layout.right)
        let firstHeight = max(Neighborhood.thinnestLine, object.content.height(forWidth: width) - CGFloat(lineCount - 1) * Neighborhood.thinnestLine)
        var start = 0
        for index in 0..<lineCount {
            let end = index == lineCount - 1 ? output.length : text.range(of: "\n", range: NSRange(location: start, length: text.length - start)).location + 1
            let paragraph = NSMutableParagraphStyle()
            paragraph.setParagraphStyle(paragraphStyle(layout, hang: 0, firstLineIndent: 0))
            let height = index == 0 ? firstHeight : Neighborhood.thinnestLine
            paragraph.minimumLineHeight = height
            paragraph.maximumLineHeight = height
            paragraph.lineBreakMode = .byClipping
            var attributes: Attributes = [
                .font: Self.thinFont, .foregroundColor: NSColor.clear, .paragraphStyle: paragraph,
                .decoration: layout.decoration(isFirst: index == 0, isLast: index == lineCount - 1, hang: 0),
            ]
            if index == 0 { attributes[.object] = object }
            output.setAttributes(attributes, range: NSRange(location: start, length: end - start))
            start = end
        }
        return output
    }

    private func writeObject(_ block: RenderedBlock, _ layout: BlockLayout, endsWithNewline: Bool) -> NSAttributedString {
        guard block.block.kind != .html, !keepsLinesWhole(block) else {
            return writeObjectLines(block, layout, endsWithNewline: endsWithNewline)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.setParagraphStyle(paragraphStyle(layout, hang: 0, firstLineIndent: 0, growsWithImages: true))
        paragraph.minimumLineHeight = 0
        let attributes: Attributes = [
            .font: Self.thinFont, .foregroundColor: style.color(layout.text.color), .paragraphStyle: paragraph,
            .decoration: layout.decoration(isFirst: true, isLast: true, hang: 0),
        ]
        let output = NSMutableAttributedString(string: endsWithNewline ? block.text + "\n" : block.text, attributes: attributes)
        output.addAttribute(.attachment, value: object(for: block, layout), range: NSRange(location: 0, length: 1))
        return output
    }

    private func writePlain(_ text: String, _ layout: BlockLayout) -> NSAttributedString {
        let string = text as NSString
        let first = string.paragraphRange(for: NSRange(location: 0, length: 0))
        guard layout.context.kind.isCode, first.length < string.length else {
            return NSAttributedString(string: text, attributes: plainAttributes(layout, isFirst: true, isLast: true))
        }
        let last = string.paragraphRange(for: NSRange(location: string.length - 1, length: 0))
        let output = NSMutableAttributedString(string: text, attributes: plainAttributes(layout, isFirst: false, isLast: false))
        output.setAttributes(plainAttributes(layout, isFirst: true, isLast: false), range: first)
        output.setAttributes(plainAttributes(layout, isFirst: false, isLast: true), range: last)
        return output
    }

    private func plainAttributes(_ layout: BlockLayout, isFirst: Bool, isLast: Bool) -> Attributes {
        let key = [isFirst, isLast]
        if let attributes = layout.plainAttributes[key] { return attributes }
        var attributes = attributes([], layout.text)
        attributes[.paragraphStyle] = paragraphStyle(layout, hang: 0, firstLineIndent: isFirst ? layout.firstLineIndent : 0)
        attributes[.decoration] = layout.decoration(isFirst: isFirst, isLast: isLast, hang: 0)
        layout.plainAttributes[key] = attributes
        return attributes
    }

    private func layout(for context: BlockContext) -> BlockLayout {
        if let layout = layouts[context] { return layout }
        let layout = BlockLayout(context, style: style, bodyIndent: bodyIndent)
        layouts[context] = layout
        return layout
    }
}

extension BlockWriter {
    private func keepsLinesWhole(_ block: RenderedBlock) -> Bool {
        guard !wrapsCode, !block.isActive, !block.text.isEmpty, case .code = block.block.kind else { return false }
        return true
    }

    func unwrappedCode(_ block: RenderedBlock, _ layout: BlockLayout) -> UnwrappedCode {
        var attributes = attributes([], layout.text)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        if layout.tabInterval > 0 {
            paragraph.tabStops = (1...Self.tabStopCount).map { NSTextTab(textAlignment: .left, location: layout.tabInterval * CGFloat($0)) }
            paragraph.defaultTabInterval = layout.tabInterval
        }
        attributes[.paragraphStyle] = paragraph
        let text = block.text as NSString
        var lines: [UnwrappedCode.Line] = []
        var start = 0
        while start <= text.length {
            let breakAt = text.range(of: "\n", range: NSRange(location: start, length: text.length - start)).location
            let end = breakAt == NSNotFound ? text.length : breakAt
            let line = NSAttributedString(string: text.substring(with: NSRange(location: start, length: end - start)), attributes: attributes)
            let typeset = TypesetText(line, lineHeight: layout.text.lineHeight, baseline: style.font(layout.text).baseline(inLineOf: layout.text.lineHeight))
            lines.append(UnwrappedCode.Line(text: typeset, start: start))
            start = end + 1
        }
        let map = block.map
        return UnwrappedCode(lines, lineHeight: layout.text.lineHeight) { map.source(forDisplay: $0) }
    }

    private func attributes(_ styles: Set<Run.Style>, _ base: TextStyle) -> Attributes {
        let key = RunKey(styles: styles, text: base)
        if let attributes = runAttributes[key] { return attributes }
        let attributes = makeAttributes(styles, base)
        runAttributes[key] = attributes
        return attributes
    }

    private func makeAttributes(_ styles: Set<Run.Style>, _ base: TextStyle) -> Attributes {
        var text = base
        var lines: [DrawnLines.Line] = []
        var slant: CGFloat = 0
        let isSymbol = styles.contains(.symbol)
        let isCode = styles.contains(.code) && !isSymbol
        if base.underline > 0, !isSymbol {
            lines.append(.init(position: .below(base.underlineOffset), width: base.underline, color: style.color(base.color)))
        }
        if isSymbol {
            text.weight = theme.editing.symbolWeight
            text.isItalic = false
            text.color = .named(base.symbol)
        } else {
            if styles.contains(.strong) { text.weight = max(text.weight, theme.strong.weight) }
            if styles.contains(.emphasis), !isCode { addEmphasis(to: &text, &lines, &slant) }
            if styles.contains(.strike) { text.color = .named(theme.strike.color) }
            if styles.linkDestination != nil {
                text.weight = max(text.weight, theme.link.weight)
                text.color = .named(.link)
                if theme.link.underline > 0 {
                    lines.append(
                        .init(position: .below(theme.link.underlineOffset), width: theme.link.underline, color: style.colors[.link]))
                }
            }
            if isCode, !base.isCode {
                let keepsColor = base.isHeading || styles.contains(.strike) || styles.linkDestination != nil
                useInlineCode(&text, isStrong: styles.contains(.strong), keepsColor: keepsColor)
            }
        }
        var request = text.request
        request.slant = slant
        let font = style.fonts.font(request)
        var attributes: Attributes = [.font: font, .foregroundColor: style.color(text.color)]
        if text.tracking != 0 { attributes[.tracking] = text.tracking }
        if styles.contains(.strike), !isSymbol {
            let position = DrawnLines.Line.Position.through(style.font(base).roundedAscent * theme.strike.heightShare)
            lines.append(.init(position: position, width: theme.strike.lineWidth, color: style.color(text.color)))
        }
        if !lines.isEmpty { attributes[.drawnLines] = DrawnLines(lines) }
        if isCode, !base.isCode {
            attributes[.inlineCode] = InlineCodeStyle(
                font: font, style: theme.inlineCode, fill: style.colors[.inlineFill], line: style.colors[.codeLine])
        }
        if let link = styles.linkDestination { attributes[.linkDestination] = link }
        return attributes
    }

    private func addEmphasis(to text: inout TextStyle, _ lines: inout [DrawnLines.Line], _ slant: inout CGFloat) {
        let emphasis = theme.emphasis
        switch emphasis.style {
        case .italic: text.isItalic = !text.isItalic
        case .slant: slant = emphasis.angle
        case .underline:
            lines.append(.init(position: .below(emphasis.lineOffset), width: emphasis.lineWidth, color: style.color(text.color)))
        }
    }

    private func useInlineCode(_ text: inout TextStyle, isStrong: Bool, keepsColor: Bool) {
        let code = theme.inlineCode
        text.family = theme.fonts.code
        text.size = text.codeSize ?? (text.isHeading ? code.size * text.size / theme.body.size : code.size)
        text.weight = isStrong || text.isHeading || text.codeSize != nil ? max(code.weight, text.weight) : code.weight
        text.isItalic = false
        text.tracking = 0
        if !keepsColor { text.color = .named(.inlineText) }
    }

    private func padInlineCode(in output: NSMutableAttributedString, isRightToLeft: Bool, whole: NSString, at start: Int) {
        guard theme.inlineCode.padX > 0 else { return }
        let text = output.string as NSString
        func pad(_ offset: Int) {
            guard offset >= 0, offset < text.length, !text.character(at: offset).isLineBreak,
                output.attribute(.attachment, at: offset, effectiveRange: nil) == nil
            else { return }
            let range = text.rangeOfComposedCharacterSequence(at: offset)
            let tracking = output.attribute(.tracking, at: offset, effectiveRange: nil) as? CGFloat ?? 0
            output.removeAttribute(.tracking, range: range)
            output.addAttribute(.kern, value: theme.inlineCode.padX + tracking, range: range)
        }
        output.enumerateAttribute(.inlineCode, in: NSRange(location: 0, length: output.length)) { value, range, _ in
            guard value != nil else { return }
            let end = range.location + range.length
            let isCodeRightToLeft = text.substring(with: range).isRightToLeft ?? false
            pad(isCodeRightToLeft ? range.location : end - 1)
            guard isRightToLeft || isCodeRightToLeft else { return pad(range.location - 1) }
            let before = String(whole.substring(to: start + range.location).reversed())
            let after = start + end < whole.length ? whole.substring(from: start + end) : ""
            if isCodeRightToLeft {
                let isLast = !isRightToLeft && after.isRightToLeft != true
                pad(isLast ? range.location - 1 - before.prefixLength(isRightToLeft: true) : end)
            } else {
                let isFirst = before.isRightToLeft ?? true
                pad(isFirst ? end + after.prefixLength(isRightToLeft: false) : range.location - 1)
            }
        }
    }
}

extension BlockWriter {
    private func addParagraphs(
        to output: NSMutableAttributedString, _ block: RenderedBlock, _ layout: BlockLayout, from offset: Int = 0, total: Int? = nil
    ) {
        let text = output.string as NSString
        let length = text.length
        let total = total ?? length
        var start = 0
        while start < length {
            let newline = text.range(of: "\n", options: .literal, range: NSRange(location: start, length: length - start))
            let end = newline.location == NSNotFound ? length : newline.location + 1
            let range = NSRange(location: start, length: end - start)
            let isFirst = offset + start == 0
            let isLast = offset + end == total
            let hang = block.isActive ? hangingWidth(output, range, block, isFirst: isFirst) : 0
            let room = max(0, margin + (layout.isRightToLeft ? layout.right : layout.left))
            let decoration = layout.decoration(isFirst: isFirst, isLast: isLast, hang: min(hang, room))
            let startsWithCode = !layout.isRightToLeft && output.attribute(.inlineCode, at: start, effectiveRange: nil) != nil
            let indent = (isFirst ? layout.firstLineIndent : 0) + (startsWithCode ? theme.inlineCode.padX : 0)
            let style = paragraphStyle(
                layout, hang: hang, firstLineIndent: indent, endInset: hasLongCode(output, range) ? 2 * theme.inlineCode.padX : 0,
                growsWithImages: output.containsAttachments(in: range))
            output.addAttributes([.paragraphStyle: style, .decoration: decoration], range: range)
            start = end
        }
    }

    private func hasLongCode(_ output: NSAttributedString, _ range: NSRange) -> Bool {
        var isLong = false
        output.enumerateAttribute(.inlineCode, in: range) { value, piece, stop in
            guard value != nil, piece.length > theme.inlineCode.unbrokenLength else { return }
            isLong = true
            stop.pointee = true
        }
        return isLong
    }

    private func hangingWidth(_ output: NSAttributedString, _ range: NSRange, _ block: RenderedBlock, isFirst: Bool) -> CGFloat {
        let paragraph = (output.string as NSString).substring(with: range)
        let length = BlockSymbols.length(in: paragraph, of: block.block, isFirstLine: isFirst)
        guard length > 0 else { return 0 }
        let prefix = output.attributedSubstring(from: NSRange(location: range.location, length: length))
        let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(prefix), nil, nil, nil)
        return CGFloat(width)
    }

    private func paragraphStyle(
        _ layout: BlockLayout, hang: CGFloat, firstLineIndent: CGFloat, endInset: CGFloat = 0, growsWithImages: Bool = false
    ) -> NSParagraphStyle {
        let key = ParagraphKey(
            start: layout.isRightToLeft ? layout.right : layout.left, end: (layout.isRightToLeft ? layout.left : layout.right) + endInset,
            isRightToLeft: layout.isRightToLeft, hang: hang, firstLineIndent: firstLineIndent, wrapIndent: layout.wrapIndent,
            lineHeight: layout.text.lineHeight, tabInterval: layout.tabInterval,
            growsWithImages: growsWithImages)
        if let style = paragraphStyles[key] { return style }
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = key.isRightToLeft ? .rightToLeft : .leftToRight
        style.firstLineHeadIndent = key.start + key.firstLineIndent
        style.headIndent = key.start + key.hang + key.wrapIndent
        style.tailIndent = -key.end
        style.minimumLineHeight = key.lineHeight
        style.maximumLineHeight = key.growsWithImages ? 0 : key.lineHeight
        if key.tabInterval > 0 {
            style.tabStops = (1...Self.tabStopCount).map {
                NSTextTab(textAlignment: .left, location: key.start + key.hang + key.tabInterval * CGFloat($0))
            }
            style.defaultTabInterval = key.tabInterval
        }
        paragraphStyles[key] = style
        return style
    }
}

enum BlockSymbols {
    static func length(in line: String, of block: Block, isFirstLine: Bool) -> Int {
        var scanner = Scanner(line)
        scanner.skipWhitespace()
        for container in block.containers {
            switch container {
            case .quote, .callout:
                guard scanner.skip(">") else { continue }
            case .bullet, .ordered, .task:
                guard isFirstLine, container.isFirst, scanner.skipListMarker() else { continue }
                scanner.skipWhitespace()
                if case .task = container { scanner.skipCheckbox() }
            }
            scanner.skipWhitespace()
        }
        if isFirstLine, case .heading = block.kind, scanner.skipNumberSigns() { scanner.skipWhitespace() }
        return scanner.offset
    }

    private struct Scanner {
        private let units: [UInt16]
        private(set) var offset = 0

        init(_ line: String) {
            units = Array(line.utf16)
        }

        private var next: Character? {
            offset < units.count ? Unicode.Scalar(units[offset]).map(Character.init) : nil
        }

        mutating func skip(_ character: Character) -> Bool {
            guard next == character else { return false }
            offset += 1
            return true
        }

        mutating func skipWhitespace() {
            while next == " " || next == "\t" { offset += 1 }
        }

        mutating func skipNumberSigns() -> Bool {
            let start = offset
            while next == "#" { offset += 1 }
            return offset > start
        }

        mutating func skipListMarker() -> Bool {
            if skip("-") || skip("*") || skip("+") { return true }
            let start = offset
            while let digit = next, digit.isASCII, digit.isNumber { offset += 1 }
            guard offset > start, skip(".") || skip(")") else {
                offset = start
                return false
            }
            return true
        }

        mutating func skipCheckbox() {
            guard offset + 2 < units.count, next == "[", units[offset + 2] == 0x5D else { return }
            offset += 3
        }
    }
}

extension Set<Run.Style> {
    fileprivate var linkDestination: String? {
        for case .link(let destination) in self { return destination }
        return nil
    }

    fileprivate var imageText: String? { Run(range: 0..<0, styles: self).imageText }
    fileprivate var imageSource: String? { Run(range: 0..<0, styles: self).imageSource }
    fileprivate var htmlImage: HTMLImage? { Run(range: 0..<0, styles: self).htmlImage }
}

extension String {
    fileprivate func prefixLength(isRightToLeft: Bool) -> Int {
        var offset = 0
        var length = 0
        for scalar in unicodeScalars {
            if scalar.isRightToLeft == !isRightToLeft || scalar.value == 0x0A || scalar.value == 0x2028 { break }
            offset += UTF16.width(scalar)
            if scalar.isRightToLeft == isRightToLeft { length = offset }
        }
        return length
    }
}
