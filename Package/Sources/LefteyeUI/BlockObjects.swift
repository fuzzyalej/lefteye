import AppKit
import LefteyeCore

struct ObjectKey: Hashable {
    let kind: Block.Kind
    let source: String
    let length: Int
    let text: TextStyle
    let isRightToLeft: Bool
    let left: CGFloat
    let right: CGFloat

    func hash(into hasher: inout Hasher) {
        hasher.combine(source)
        hasher.combine(left)
        hasher.combine(right)
    }

    static func == (one: ObjectKey, other: ObjectKey) -> Bool {
        one.kind == other.kind && one.length == other.length && one.left == other.left && one.right == other.right
            && one.isRightToLeft == other.isRightToLeft && one.text == other.text && one.source.utf8.elementsEqual(other.source.utf8)
    }
}

struct WeakAttachment {
    weak var attachment: BlockAttachment?

    var usesDefinitions: Bool { (attachment?.content as? TableContent)?.usesDefinitions ?? false }
}

extension BlockWriter {
    func object(for block: RenderedBlock, _ layout: BlockLayout) -> BlockAttachment {
        let key = ObjectKey(
            kind: block.block.kind, source: block.source, length: block.source.utf8.count, text: layout.surroundingText,
            isRightToLeft: layout.isRightToLeft, left: layout.left, right: layout.right)
        if let known = objects[key]?.attachment { return known }
        let content: any BlockContent =
            switch block.block.kind {
            case .table: table(block, layout)
            case .frontMatter: frontMatter(block)
            case .html: html(block, layout)
            case .code: unwrappedCode(block, layout)
            default: image(block, layout)
            }
        let attachment = BlockAttachment(content, left: layout.left, right: layout.right)
        if objects.count > Self.mostObjects { objects = objects.filter { $0.value.attachment != nil } }
        objects[key] = WeakAttachment(attachment: attachment)
        return attachment
    }

    private func typeset(_ text: NSAttributedString, _ style: TextStyle) -> TypesetText {
        TypesetText(text, lineHeight: style.lineHeight, baseline: self.style.font(style).baseline(inLineOf: style.lineHeight))
    }

    private func typeset(_ text: String, _ style: TextStyle, isRightToLeft: Bool = false) -> TypesetText {
        let label = NSMutableAttributedString(attributedString: self.style.label(text, style))
        label.setDirection(isRightToLeft: text.isRightToLeft ?? isRightToLeft)
        return typeset(label, style)
    }
}

extension BlockWriter {
    private func table(_ block: RenderedBlock, _ layout: BlockLayout) -> TableContent {
        let source = TableSource(block)
        let columnCount = max(1, source.header.cells.count)
        let sourceRows = [source.header] + source.rows
        let cells = sourceRows.flatMap(\.cells)
        let tableCells = TableCells(cells, definitions: definitions)
        let rendered = tableCells.rendered()
        let header = theme.tableHeader
        let body = theme.tableText(color: layout.surroundingText.color)
        var firstColumn = body
        firstColumn.weight = theme.table.firstColumnWeight
        var position = 0
        let rows = sourceRows.enumerated().map { index, row in
            let contents = (0..<columnCount).map { column -> TableContent.Cell in
                let style = index == 0 ? header : column == 0 ? firstColumn : body
                guard column < row.cells.count else { return TableContent.Cell(text: typeset("", style), rendered: nil, source: nil) }
                defer { position += 1 }
                guard let cell = rendered[position] else {
                    return TableContent.Cell(text: typeset("", style), rendered: nil, source: row.cells[column])
                }
                let isRightToLeft = cell.text.isRightToLeft ?? layout.isRightToLeft
                let text = inlineText(cell, style, isRightToLeft: isRightToLeft, insets: 0, labelShare: 1)
                text.setDirection(isRightToLeft: isRightToLeft)
                return TableContent.Cell(text: typeset(text, style), rendered: cell, source: row.cells[column])
            }
            return TableContent.Row(cells: contents, source: row)
        }
        let look = TableContent.Look(
            table: theme.table, strongLine: style.colors[.strongLine], line: style.colors[.tableLine],
            headerFill: style.colors[.tableHeaderFill], stripe: style.colors[.tableStripe])
        return TableContent(
            source, rows: rows, look: look, isRightToLeft: layout.isRightToLeft, usesDefinitions: tableCells.usesDefinitions)
    }

    private func frontMatter(_ block: RenderedBlock) -> any BlockContent {
        switch FrontMatterSource(block.source, locale: locale) {
        case .pairs(let pairs): return frontMatter(pairs)
        case .code(let lines): return code(lines)
        }
    }

    private func frontMatter(_ pairs: [FrontMatterSource.Pair]) -> FrontMatterContent {
        let matter = theme.frontMatter
        let labelStyle = theme.frontMatterText(weight: matter.labelWeight, .secondary)
        let valueStyle = theme.frontMatterText(weight: matter.valueWeight, .text)
        let items = pairs.map { pair in
            let label = style.label(pair.label.text, labelStyle)
            let whole = NSMutableAttributedString(attributedString: label)
            let last = (pair.label.text as NSString).rangeOfComposedCharacterSequence(at: label.length - 1)
            whole.addAttribute(.kern, value: matter.labelGap, range: last)
            whole.append(style.label(pair.value.text, valueStyle))
            return FrontMatterContent.Item(
                label: typeset(pair.label.text, labelStyle), value: typeset(pair.value.text, valueStyle), whole: typeset(whole, labelStyle),
                labelSource: pair.label, valueSource: pair.value)
        }
        let outer = matter.lineOuter
        let lines =
            outer > 0
            ? Panel.Lines(top: outer, end: outer, bottom: outer, start: outer)
            : Panel.Lines(top: matter.lineTop, bottom: matter.lineBottom)
        let panel = Panel(
            start: 0, top: 0, bottom: 0, radius: matter.radius, fill: matter.fill ? style.colors[.codeFill] : nil, lines: lines,
            lineColor: style.colors[.hairline])
        let narrowWidth = theme.layout.narrowWindow - 2 * theme.layout.narrowMargin
        return FrontMatterContent(items, style: matter, narrowWidth: narrowWidth, panel: panel)
    }

    private func code(_ lines: [MappedText]) -> CodeContent {
        let code = theme.code
        let text = theme.codeText(.codeText)
        let wrapIndent = ("0" as NSString).size(withAttributes: [.font: style.font(text)]).width * CGFloat(code.wrapIndent)
        let start = code.lineLeft > 0 ? code.lineLeft : code.lineWidth
        let panel = Panel(
            start: 0, top: 0, bottom: 0, radius: code.radius, fill: code.fill ? style.colors[.codeFill] : nil,
            lines: Panel.Lines(top: code.lineWidth, end: code.lineWidth, bottom: code.lineWidth, start: start),
            lineColor: style.colors[.codeLine])
        let typesetLines = lines.map { line in
            let line = typeset(line.text, text)
            line.continuationIndent = wrapIndent.rounded(.up)
            return line
        }
        let insets = (
            left: start + code.padX, top: code.lineWidth + code.padY, right: code.lineWidth + code.padX, bottom: code.lineWidth + code.padY
        )
        return CodeContent(typesetLines, sources: lines, panel: panel, insets: insets)
    }

    private func image(_ block: RenderedBlock, _ layout: BlockLayout) -> ImageContent {
        let source = block.runs.lazy.compactMap(\.imageSource).first ?? ""
        let alt = block.runs.lazy.compactMap(\.imageText).first ?? ""
        let start = block.map.source(forDisplay: 0)
        return image(source: source, alt: alt, size: nil, layout, sourceRange: start..<block.source.utf16.count, altStart: block.offset(ofAlt: alt, from: start))
    }

    private func html(_ block: RenderedBlock, _ layout: BlockLayout) -> any BlockContent {
        switch HTMLImages(block.source) {
        case .single(let image):
            return self.image(
                source: image.source, alt: image.alt, size: image, layout, sourceRange: 0..<block.source.utf16.count, altStart: nil)
        case .lines(let lines, let isCentered):
            let style = layout.surroundingText
            let gap = (" " as NSString).size(withAttributes: [.font: self.style.font(style)]).width
            let items = lines.map { line in
                line.map { image in
                    let key = InlineImage.Key(
                        source: image.source, alt: image.alt, text: style, insets: layout.left + layout.right, isAlone: line.count == 1,
                        labelShare: theme.image.inlineLabelShare, size: image)
                    return inlineImage(source: image.source, alt: image.alt, key)
                }
            }
            return HTMLLinesContent(items, gap: gap, lineHeight: style.lineHeight, isCentered: isCentered, isMirrored: layout.isRightToLeft)
        case nil:
            return HTMLLinesContent([], gap: 0, lineHeight: layout.text.lineHeight, isCentered: false, isMirrored: false)
        }
    }

    private func image(
        source: String, alt: String, size: HTMLImage?, _ layout: BlockLayout, sourceRange: Range<Int>, altStart: Int?
    ) -> ImageContent {
        let quiet = theme.placeholderText
        var strong = quiet
        strong.color = layout.surroundingText.color
        let isRightToLeft = layout.isRightToLeft
        let title = alt.isEmpty ? [] : [typeset(alt, strong, isRightToLeft: isRightToLeft)]
        let host = if case .remote(let host, _) = images.state(of: source) { host } else { "" }
        func status(_ text: String, _ color: ColorName) -> TypesetText {
            var action = quiet
            action.color = .named(color)
            let line = NSMutableAttributedString(attributedString: style.label(host + " · ", quiet))
            line.append(style.label(text, action))
            line.setDirection(isRightToLeft: isRightToLeft)
            return typeset(line, quiet)
        }
        let look = ImageContent.Look(
            image: theme.image, panel: quietPanel(radius: theme.image.radius), padX: theme.code.padX, padY: theme.code.padY,
            isMirrored: isRightToLeft, backdrop: style.colors[.imageBackdrop])
        return ImageContent(
            source: source, size: size, caption: typeset(alt, quiet, isRightToLeft: isRightToLeft),
            missing: title + [typeset(source.shortImageSource, quiet)],
            remote: [
                .waiting: title + [status("Click to load", .link)], .loading: title + [status("Loading…", .secondary)],
                .failed: title + [status("Couldn’t load. Click to try again", .link)],
            ], look: look, sourceRange: sourceRange, altStart: altStart, store: images)
    }

    private func quietPanel(radius: CGFloat) -> Panel {
        let width = theme.image.lineWidth
        return Panel(
            start: 0, top: 0, bottom: 0, radius: radius, fill: style.colors[.inlineFill],
            lines: Panel.Lines(top: width, end: width, bottom: width, start: width), lineColor: style.colors[.imageLine])
    }

    func inlineImage(source: String, alt: String, _ key: InlineImage.Key) -> InlineImage {
        if let image = inlineImages[key] { return image }
        let quiet = theme.placeholderText
        let font = style.font(quiet)
        let path = source.shortImageSource
        let look = InlineImage.Look(
            descent: (-style.font(key.text).descender).rounded(.up), panel: quietPanel(radius: theme.inlineCode.radius),
            padding: max(theme.inlineCode.padX, theme.image.lineWidth), iconSize: (quiet.size * theme.callout.iconScale).rounded(),
            iconColor: style.colors[.secondary], labelAscent: font.roundedAscent, labelDescent: font.roundedDescent,
            waiting: style.label(alt.isEmpty ? URL(string: source)?.host() ?? path : alt, quiet),
            missing: style.label(alt.isEmpty ? path : "\(alt) · \(path)", quiet), tallestShareOfLine: theme.image.inlineHeightShare,
            htmlSizeLimit: theme.image.htmlSizeLimit, backdrop: style.colors[.imageBackdrop], backdropRadius: theme.image.radius)
        let image = InlineImage(key, look: look, store: images)
        if inlineImages.count > Self.mostObjects { inlineImages = [:] }
        inlineImages[key] = image
        return image
    }
}

extension RenderedBlock {
    fileprivate func offset(ofAlt alt: String, from start: Int) -> Int? {
        let opening = "!["
        let text = (source as NSString).substring(from: start)
        return !alt.isEmpty && text.hasPrefix(opening + alt) ? start + opening.utf16.count : nil
    }
}

extension NSMutableAttributedString {
    fileprivate func setDirection(isRightToLeft: Bool) {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
        addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: length))
    }
}

extension Theme {
    private var cellCodeSize: CGFloat { (inlineCode.size * table.size / body.size).roundedToHalf() }

    func tableText(color: TextStyle.Color) -> TextStyle {
        TextStyle(
            family: fonts[table.font], size: table.size, lineHeight: table.lineHeight, weight: body.weight, tracking: 0, color: color,
            hasTabularFigures: true, codeSize: cellCodeSize)
    }

    var tableHeader: TextStyle {
        TextStyle(
            family: fonts[table.headerFont], size: table.headerSize, lineHeight: table.lineHeight, weight: table.headerWeight,
            isItalic: table.headerItalic, tracking: 0, color: .named(.tableHeaderText), hasTabularFigures: true,
            underline: table.headerUnderline, underlineOffset: table.headerUnderlineOffset, codeSize: cellCodeSize)
    }

    var tableHeaderRow: TextStyle {
        var style = tableHeader
        style.lineHeight += 2 * (table.cellPadY + table.lineTop + table.lineOuter)
        return style
    }

    func frontMatterText(weight: Int, _ color: ColorName) -> TextStyle {
        TextStyle(
            family: fonts[frontMatter.font], size: frontMatter.size, lineHeight: frontMatter.lineHeight, weight: weight, tracking: 0,
            color: .named(color))
    }
}
