import AppKit
import LefteyeCore

struct BlockContext: Hashable {
    let kind: Block.Kind
    let containers: [Block.Container]
    let isActive: Bool
    let gap: CGFloat
    let ruleInset: CGFloat
    let separatorHeight: CGFloat?
    let titleLine: TitleLine?
    let direction: TextDirection
    let sharedBefore: Int
    let sharedAfter: Int
    let hasFirstLineIndent: Bool
    let hasMarkerLine: Bool
    let precedesEmptyEnd: Bool
    let isHTMLImage: Bool

    @MainActor
    init(_ index: Int, in neighborhood: Neighborhood, after previous: BlockContext?) {
        let blocks = neighborhood.blocks
        let rendered = blocks[index]
        kind = rendered.block.kind
        containers = rendered.block.containers
        isActive = rendered.isActive
        gap = neighborhood.gap(above: index)
        ruleInset = neighborhood.ruleInset(index)
        separatorHeight = neighborhood.separatorHeight(index)
        titleLine = neighborhood.titleLine(index)
        direction = TextDirection(of: index, in: blocks, after: previous?.direction)
        sharedBefore = neighborhood.sharedBefore(index)
        sharedAfter = neighborhood.sharedAfter(index)
        hasFirstLineIndent = index > 0 && kind == .paragraph && containers.isEmpty && blocks[index - 1].block.kind == .paragraph
            && blocks[index - 1].block.containers.isEmpty
        hasMarkerLine = rendered.isActive && rendered.startsWithCalloutMarker
        precedesEmptyEnd = index + 2 == blocks.count && blocks[index + 1].text.isEmpty
        isHTMLImage = kind == .html && !rendered.isActive && HTMLImages(rendered.source) != nil
    }

    var isObject: Bool { !isActive && [.table, .image, .frontMatter].contains(kind) || isHTMLImage }

    func hash(into hasher: inout Hasher) {
        hasher.combine(containers.count)
        hasher.combine(gap)
        hasher.combine(sharedBefore)
        hasher.combine(sharedAfter)
        hasher.combine(isActive)
        hasher.combine(direction)
        hasher.combine(isHTMLImage)
        if case .heading(let level) = kind { hasher.combine(level) }
    }
}

extension RenderedBlock {
    var startsWithCalloutMarker: Bool {
        guard case .callout(let kind)? = block.containers.last else { return false }
        let firstLine = text.prefix { $0 != "\n" }
        return firstLine.lowercased().contains("[!\(kind.rawValue)]")
    }
}

extension Run {
    var imageText: String? {
        for style in styles {
            switch style {
            case .image(_, let alt): return alt
            case .htmlImage(let image): return image.alt
            default: continue
            }
        }
        return nil
    }

    var imageSource: String? {
        for style in styles {
            switch style {
            case .image(let source, _): return source
            case .htmlImage(let image): return image.source
            default: continue
            }
        }
        return nil
    }

    var htmlImage: HTMLImage? {
        for case .htmlImage(let image) in styles { return image }
        return nil
    }
}

@MainActor
final class BlockLayout {
    private struct DecorationKey: Hashable {
        let isFirst: Bool
        let isLast: Bool
        let hang: CGFloat
    }

    private struct PendingMarker {
        let container: Block.Container
        let level: Int
        let end: CGFloat
    }

    let context: BlockContext
    private(set) var text: TextStyle
    private(set) var surroundingText: TextStyle
    private(set) var left: CGFloat
    private(set) var right: CGFloat = 0
    private(set) var firstLineIndent: CGFloat = 0
    private(set) var firstParagraphGap: CGFloat = 0
    private(set) var hidesText = false
    private var top: CGFloat
    private var bottom: CGFloat = 0
    private var panels: [Panel] = []
    private var ornaments: [any Ornament] = []
    private var markers: [PendingMarker] = []
    private let style: PageStyle
    private var decorations: [DecorationKey: ParagraphDecoration] = [:]
    var plainAttributes: [[Bool]: [NSAttributedString.Key: Any]] = [:]

    private var theme: Theme { style.theme }
    private var wrapsAsCode: Bool { context.kind.isCode }
    private var isMirrored: Bool { context.direction.isRightToLeft }
    private var isBoxMirrored: Bool { context.direction.isBoxRightToLeft }
    var isRightToLeft: Bool { isMirrored && !wrapsAsCode }

    init(_ context: BlockContext, style: PageStyle, bodyIndent: CGFloat) {
        self.context = context
        self.style = style
        text = style.theme.bodyText
        surroundingText = text
        left = 0
        top = context.gap
        let startsWithBox = context.containers.first?.isBox ?? false
        let startsMirrored = startsWithBox ? context.direction.isBoxRightToLeft : context.direction.isRightToLeft
        if !context.startsAtColumnEdge(in: style.theme) { inset(start: bodyIndent, isMirrored: startsMirrored) }
        for (depth, container) in context.containers.enumerated() {
            add(container, at: depth, bodyIndent: bodyIndent)
        }
        addContent()
        for marker in markers { add(marker) }
    }

    private(set) lazy var wrapIndent = wrapsAsCode ? (characterWidth * CGFloat(theme.code.wrapIndent)).rounded(.up) : 0
    private(set) lazy var tabInterval = wrapsAsCode ? characterWidth * CGFloat(theme.code.tabWidth) : 0

    private lazy var characterWidth = ("0" as NSString).size(withAttributes: [.font: style.font(text)]).width

    private var baseline: CGFloat {
        style.font(text).baseline(inLineOf: text.lineHeight)
    }

    func decoration(isFirst: Bool, isLast: Bool, hang: CGFloat) -> ParagraphDecoration {
        let key = DecorationKey(isFirst: isFirst, isLast: isLast, hang: hang)
        if let decoration = decorations[key] { return decoration }
        let decoration = ParagraphDecoration(
            topMargin: isFirst ? top : 0, bottomMargin: (isLast ? bottom : 0) + (isFirst ? firstParagraphGap : 0),
            leadingPadding: -hang, baseline: baseline, lineHeight: text.lineHeight, overhang: theme.inlineCode.padX,
            rightInset: right, hidesText: hidesText, padsWrappedCode: !context.isActive, background: panels.compactMap { $0.clipped(isFirst: isFirst, isLast: isLast) },
            foreground: isFirst ? ornaments : [])
        decorations[key] = decoration
        return decoration
    }

    private func start(_ isMirrored: Bool) -> CGFloat { isMirrored ? right : left }
    private func end(_ isMirrored: Bool) -> CGFloat { isMirrored ? left : right }

    private func inset(start: CGFloat, end: CGFloat = 0, isMirrored: Bool) {
        left += isMirrored ? end : start
        right += isMirrored ? start : end
    }
}

extension BlockLayout {
    private func add(_ container: Block.Container, at depth: Int, bodyIndent: CGFloat) {
        let starts = depth >= context.sharedBefore
        let ends = depth >= context.sharedAfter
        switch container {
        case .quote: addQuote(starts: starts, ends: ends)
        case .callout(let kind): addCallout(kind, starts: starts, ends: ends, bodyIndent: depth == 0 ? bodyIndent : 0)
        case .bullet, .ordered, .task:
            inset(start: theme.list.indent, isMirrored: isMirrored)
            guard container.isFirst, !context.isActive else { break }
            let level = context.containers.prefix(depth).filter { !$0.isBox }.count
            markers.append(PendingMarker(container: container, level: level, end: start(isMirrored) - theme.list.markerGap))
        }
    }

    private func addQuote(starts: Bool, ends: Bool) {
        let quote = theme.quote
        inset(start: quote.insetLeft, end: quote.insetRight, isMirrored: isBoxMirrored)
        let edge = start(isBoxMirrored)
        let edges = (top: starts ? top : nil, bottom: ends ? bottom : nil)
        if quote.fill {
            panels.append(
                Panel(
                    start: edge, end: end(isBoxMirrored), isMirrored: isBoxMirrored, top: edges.top, bottom: edges.bottom,
                    radius: quote.radius, fill: style.colors[.quoteFill]))
        }
        if quote.barWidth > 0 {
            panels.append(
                Panel(
                    start: edge + quote.barOffset, isMirrored: isBoxMirrored, width: quote.barWidth, top: edges.top, bottom: edges.bottom,
                    radius: quote.barRadius, fill: style.colors[.quoteLine]))
        }
        inset(start: quote.barWidth + quote.padLeft, end: quote.padRight, isMirrored: isBoxMirrored)
        top += starts ? quote.padY : 0
        bottom += ends ? quote.padY : 0
        text = theme.quoteText
    }

    private func addContent() {
        if let height = context.separatorHeight {
            text.lineHeight = height
            return
        }
        guard context.titleLine == nil else { return }
        switch context.kind {
        case .paragraph:
            if let container = context.containers.last, case .task(done: true, _) = container, !context.isActive {
                text.color = .named(theme.checkbox.doneText)
            }
            if context.hasFirstLineIndent { firstLineIndent += theme.layout.firstLineIndent }
        case .heading(let level): addHeading(theme.headings[level - 1])
        case .code(let language): addCode(language: language)
        case .html where context.isHTMLImage:
            surroundingText = text
            hidesText = true
        case .html: addCode(language: nil)
        case .linkDefinitions: text = theme.codeText(.symbol)
        case .rule:
            text.lineHeight = context.ruleInset + theme.ruleHeight + theme.ruleSlack.below
            guard !context.isActive else { break }
            hidesText = true
            ornaments.append(
                RuleMarker(
                    style: theme.rule, color: style.colors[theme.rule.color], top: top + context.ruleInset, left: left, right: right))
        case .table, .image, .frontMatter:
            surroundingText = text
            if context.isActive {
                text = context.kind == .image ? text : theme.codeText(.text)
            } else {
                hidesText = true
                if context.kind == .table { text = theme.tableHeaderRow }
            }
        }
    }

    private func addHeading(_ heading: Theme.Heading) {
        text = theme.headingText(heading.level)
        let outerBottom = bottom
        if heading.ruleAbove > 0 {
            panels.append(Panel(start: left, end: right, height: heading.ruleAbove, top: top, fill: style.colors[heading.ruleColor]))
            top += heading.ruleAbove + heading.ruleGap
        }
        if heading.ruleBelow > 0 {
            panels.append(
                Panel(start: left, end: right, height: heading.ruleBelow, bottom: outerBottom, fill: style.colors[heading.ruleColor]))
            bottom += heading.ruleBelow + heading.ruleGap
        }
        if let fill = heading.fill {
            panels.append(
                Panel(
                    start: left - heading.fillBleed, end: right - heading.fillBleed, top: top, bottom: bottom, fill: style.colors[fill]))
        }
    }

    private func addCode(language: String?) {
        let code = theme.code
        text = theme.codeText(.codeText)
        text.symbol = .codeSymbol
        left += code.insetLeft
        let leftLine = code.lineLeft > 0 ? code.lineLeft : code.lineWidth
        let lines = Panel.Lines(top: code.lineWidth, end: code.lineWidth, bottom: code.lineWidth, start: leftLine)
        let box = (left: left, top: top)
        if code.fill || !lines.isEmpty {
            panels.append(
                Panel(
                    start: left, end: right, top: top, bottom: bottom, radius: code.radius,
                    fill: code.fill ? style.colors[.codeFill] : nil, lines: lines, lineColor: style.colors[.codeLine]))
        }
        left += leftLine + code.padX
        right += code.lineWidth + code.padX
        top += code.lineWidth + code.padY
        bottom += code.lineWidth + code.padY
        guard let language, !language.isEmpty, !context.isActive else { return }
        switch code.languageLabel {
        case .none: break
        case .corner:
            var labelStyle = theme.codeText(.secondary)
            labelStyle.family = theme.fonts.label
            let baseline = top + style.font(labelStyle).baseline(inLineOf: code.lineHeight)
            ornaments.append(Label(text: style.label(language, labelStyle), anchor: .trailing(right), baseline: baseline))
        case .frame:
            addFrameTitle(
                style.label(language, theme.codeText(.secondary)), font: style.font(theme.codeText(.secondary)),
                start: box.left + code.padX, top: box.top, lineHeight: code.lineHeight, isMirrored: false)
        }
    }

    private func addFrameTitle(
        _ title: NSAttributedString, font: NSFont, start: CGFloat, top: CGFloat, lineHeight: CGFloat, isMirrored: Bool
    ) {
        let gap = theme.callout.iconGap
        let titleTop = top - (lineHeight / 2).rounded()
        let width = title.size().width.rounded(.up) + 2 * gap
        panels.append(
            Panel(
                start: start - gap, isMirrored: isMirrored, width: width, height: lineHeight, top: titleTop, fill: style.colors[.page]))
        ornaments.append(
            Label(
                text: title, anchor: .start(start), baseline: titleTop + font.baseline(inLineOf: lineHeight), isMirrored: isMirrored))
    }
}

extension BlockLayout {
    private func addCallout(_ kind: Callout, starts: Bool, ends: Bool, bodyIndent: CGFloat) {
        let callout = theme.callout
        let colors = style.colors[kind]
        let placement = callout.layout == .margin && bodyIndent == 0 ? .above : callout.layout
        let boxStart = placement == .margin ? 0 : start(isBoxMirrored)
        let boxEnd = end(isBoxMirrored)
        let boxTop = top
        let edges = (top: starts ? top : nil, bottom: ends ? bottom : nil)
        let lineColor: NSColor = if case .named(let name) = callout.lineColor { style.colors[name] } else { colors.line }
        let startLine = callout.lineOffset > 0 ? 0 : callout.lineLeft
        panels.append(
            Panel(
                start: boxStart, end: boxEnd, isMirrored: isBoxMirrored, top: edges.top, bottom: edges.bottom, radius: callout.radius,
                fill: callout.fill ? colors.fill : nil,
                lines: Panel.Lines(top: callout.lineTop, end: callout.lineRight, bottom: callout.lineBottom, start: startLine),
                lineColor: lineColor))
        if callout.lineOffset > 0 {
            panels.append(
                Panel(
                    start: boxStart - callout.lineOffset, isMirrored: isBoxMirrored, width: callout.lineLeft, top: edges.top,
                    bottom: edges.bottom, fill: lineColor))
        }
        if placement == .side, callout.sideFill {
            let side = Panel(
                start: boxStart + startLine, isMirrored: isBoxMirrored, width: callout.sideWidth,
                top: edges.top.map { $0 + callout.lineTop }, bottom: edges.bottom.map { $0 + callout.lineBottom },
                radius: max(0, callout.radius - startLine), roundsEnd: false, fill: colors.fill)
            panels.append(side)
        }
        text = theme.calloutText(kind)
        inset(
            start: startLine + callout.padX + (placement == .side ? callout.sideWidth : 0), end: callout.lineRight + callout.padX,
            isMirrored: isBoxMirrored)
        top += starts ? callout.lineTop + callout.padY : 0
        bottom += ends ? callout.lineBottom + callout.padY : 0
        guard starts else { return }
        if !context.hasMarkerLine {
            let edge =
                switch placement {
                case .side: boxStart + startLine + callout.sidePadX
                case .margin: CGFloat(0)
                default: start(isBoxMirrored)
                }
            addTitle(of: kind, placement, start: edge, boxTop: boxTop)
        } else if placement == .above, context.titleLine == nil {
            firstParagraphGap = callout.titleGap
        }
        if let titleLine = context.titleLine { useTitleLine(titleLine, placement) }
    }

    private func useTitleLine(_ line: TitleLine, _ placement: Theme.CalloutBox.Placement) {
        let blankLines = CGFloat(line.blankLines) * Neighborhood.thinnestLine
        let isBesideContent: Bool =
            switch placement {
            case .above, .runIn: false
            case .side, .margin: line.hasContent
            case .frame: true
            }
        if isBesideContent, !context.isActive {
            text.lineHeight = Neighborhood.thinnestLine
            top = max(0, top - Neighborhood.thinnestLine - blankLines)
        } else {
            text.lineHeight = max(Neighborhood.thinnestLine, text.lineHeight - max(0, blankLines - line.space))
        }
    }

    private func addTitle(of kind: Callout, _ placement: Theme.CalloutBox.Placement, start edge: CGFloat, boxTop: CGFloat) {
        let callout = theme.callout
        let titleStyle = theme.calloutTitle(kind)
        let title = style.label(kind.title, titleStyle)
        let font = style.font(titleStyle)
        let iconWidth = callout.icon ? callout.iconSize + callout.iconGap : 0
        if callout.icon, placement != .runIn, placement != .frame {
            let iconTop = top + (callout.lineHeight - callout.iconSize) / 2
            ornaments.append(
                Icon(
                    symbol: kind.symbol, size: callout.iconSize, pointSize: callout.iconSize * callout.iconScale,
                    weight: NSFont.Weight(css: callout.titleWeight), color: style.colors[kind].title, start: edge, top: iconTop,
                    isMirrored: isBoxMirrored))
        }
        let hasOwnLine = context.titleLine == nil
        switch placement {
        case .frame:
            addFrameTitle(title, font: font, start: edge, top: boxTop, lineHeight: callout.lineHeight, isMirrored: isBoxMirrored)
        case .above, .side, .margin:
            ornaments.append(
                Label(
                    text: title, anchor: .start(edge + iconWidth), baseline: top + font.baseline(inLineOf: callout.lineHeight),
                    isMirrored: isBoxMirrored))
            if placement == .above, hasOwnLine { top += callout.lineHeight + callout.titleGap }
        case .runIn:
            ornaments.append(Label(text: title, anchor: .start(edge), baseline: top + baseline, isMirrored: isBoxMirrored))
            guard hasOwnLine else { break }
            if context.kind == .paragraph, !context.containers.contains(where: \.isFirst), isMirrored == isBoxMirrored {
                firstLineIndent += (title.size().width + callout.titleGap).rounded(.up)
            } else {
                top += callout.lineHeight
            }
        }
    }

    private func add(_ marker: PendingMarker) {
        let center = top + text.lineHeight / 2
        switch marker.container {
        case .bullet:
            let shape = theme.list.bullet(atLevel: marker.level)
            ornaments.append(
                BulletMarker(
                    shape: shape, size: theme.list.bulletSize, lineWidth: theme.list.lineWidth(of: shape), color: style.colors[.marker],
                    end: marker.end, center: center + theme.list.bulletDrop / 2, isMirrored: isMirrored))
        case .ordered(let number, _):
            var numberStyle = text
            numberStyle.weight = theme.list.numberWeight
            numberStyle.color = .named(.marker)
            numberStyle.hasTabularFigures = true
            let mark = style.label(isMirrored ? ".\(number)" : "\(number).", numberStyle)
            ornaments.append(Label(text: mark, anchor: .end(marker.end), baseline: top + baseline, isMirrored: isMirrored))
        case .task(let isDone, _): addCheckbox(isDone: isDone, end: marker.end, center: center)
        case .quote, .callout: break
        }
    }

    private func addCheckbox(isDone: Bool, end: CGFloat, center: CGFloat) {
        let checkbox = theme.checkbox
        guard checkbox.shape != .brackets else {
            var brackets = theme.codeText(isDone ? .link : .secondary)
            brackets.size = checkbox.size
            brackets.weight = isDone ? theme.strong.weight : theme.code.weight
            let label = Label(
                text: style.label(isDone ? "[x]" : "[ ]", brackets), anchor: .end(end), baseline: top + baseline, isMirrored: isMirrored)
            ornaments.append(BracketCheckbox(label: label, end: end, center: center))
            return
        }
        let hasVisibleFill = theme.colors.light[.checkboxFill] != theme.colors.light[.page]
        ornaments.append(
            CheckboxMarker(
                style: checkbox, isDone: isDone, line: style.colors[isDone && hasVisibleFill ? .checkboxFill : .checkboxLine],
                fill: style.colors[.checkboxFill], mark: style.colors[.checkboxMark], end: end, center: center, isMirrored: isMirrored))
    }
}

extension BlockContext {
    fileprivate func startsAtColumnEdge(in theme: Theme) -> Bool {
        guard containers.isEmpty else { return false }
        switch kind {
        case .heading(let level): return theme.headings[level - 1].outdent
        case .code, .table, .image, .html: return theme.layout.wideBlocks
        case .frontMatter, .rule: return true
        case .paragraph, .linkDefinitions: return false
        }
    }
}

extension Block.Kind {
    var isCode: Bool {
        switch self {
        case .code, .html, .linkDefinitions: true
        case .heading, .paragraph, .table, .image, .rule, .frontMatter: false
        }
    }
}

extension Callout {
    var title: String {
        switch self {
        case .note: "Note"
        case .tip: "Tip"
        case .important: "Important"
        case .warning: "Warning"
        case .caution: "Caution"
        }
    }

    var symbol: String {
        switch self {
        case .note: "info.circle.fill"
        case .tip: "lightbulb.fill"
        case .important: "exclamationmark.bubble.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .caution: "exclamationmark.octagon.fill"
        }
    }
}
