public enum BlockRenderer {
    public static func render(
        _ block: Block, in source: String, definitions: LinkDefinitions = .none, active: Bool
    ) -> RenderedBlock {
        render([block], in: source, definitions: definitions, active: active ? 0 : nil)[0]
    }

    public static func render(_ blocks: [Block], in source: String, active: Int?) -> [RenderedBlock] {
        render(blocks, in: source, definitions: LinkDefinitions(blocks: blocks, in: source), active: active)
    }

    static func render(
        _ blocks: [Block], in source: String, definitions: LinkDefinitions, active: Int?
    ) -> [RenderedBlock] {
        render(blocks, in: source, definitions: definitions) { $0 == active }
    }

    static func render(
        _ blocks: [Block], in source: String, definitions: LinkDefinitions, isActive: (Int) -> Bool
    ) -> [RenderedBlock] {
        let drafts = blocks.enumerated().map { BlockDraft(BlockLines($1, in: source), isActive: isActive($0)) }
        let projections = InlineBatch(drafts.map(\.inlineJob), definitions: definitions).project()
        return zip(drafts, projections).map { $0.rendered(with: $1) }
    }
}

private struct BlockDraft {
    private static let objectReplacement = "\u{FFFC}"

    let isActive: Bool
    private let inlineContent: InlineContent?
    private let lines: BlockLines

    init(_ lines: BlockLines, isActive: Bool) {
        self.lines = lines
        self.isActive = isActive
        switch lines.block.kind {
        case .paragraph, .heading, .image: inlineContent = lines.inlineContent()
        default: inlineContent = nil
        }
    }

    var inlineJob: InlineBatch.Job? {
        inlineContent.map { InlineBatch.Job(content: $0, isActive: isActive) }
    }

    func rendered(with projection: Projection?) -> RenderedBlock {
        switch lines.block.kind {
        case .paragraph, .heading: renderedText(projection)
        case .image: isActive ? renderedText(projection) : renderedImage(projection)
        case .code: renderedLines(lines.codeLines(), [.code])
        case .html: renderedLines(lines.rawLines(), [.code])
        case .linkDefinitions: renderedLines(lines.rawLines(), [.symbol])
        case .frontMatter: isActive ? renderedLines(lines.frontMatterLines(), []) : renderedPlaceholder()
        case .table: isActive ? renderedLines(lines.rawLines(), []) : renderedPlaceholder()
        case .rule: isActive ? finish(Projection(isActive: true)) : renderedPlaceholder()
        }
    }

    private func renderedText(_ projection: Projection?) -> RenderedBlock {
        let content = inlineContent ?? InlineContent()
        let projection = projection ?? InlineRenderer.renderPlain(content, isActive: isActive)
        return finish(projection, end: content.end, flowing: isActive ? lines.flowingNewlines() : [])
    }

    private func renderedImage(_ projection: Projection?) -> RenderedBlock {
        guard let projection, projection.length == 1 else { return renderedPlaceholder() }
        return finish(projection, end: inlineContent?.end)
    }

    private func renderedPlaceholder() -> RenderedBlock {
        var projection = Projection(isActive: false)
        let range = lines.contentRange
        projection.replace(range, with: Self.objectReplacement.utf8, [])
        return finish(projection, end: range.upperBound)
    }

    private func renderedLines(_ ranges: [BlockLines.ContentLine], _ styles: Set<Run.Style>) -> RenderedBlock {
        var projection = Projection(isActive: isActive)
        let prefixes = isActive ? [:] : lines.prefixes(of: ranges)
        for (position, line) in ranges.enumerated() {
            let source = lines.source(of: line)
            if position > 0 {
                let newline = lines.newline(beforeLine: line.number)
                projection.addLineBreak(newline, continuingAt: source.lowerBound, as: "\n", styles, nextPrefix: prefixes[line.number])
            }
            projection.startLine(after: lines.holdsMarker(line) ? nil : prefixes[line.number])
            projection.copy(lines.bytes(of: line), from: source, styles)
        }
        return finish(projection, end: ranges.last.map { lines.source(of: $0).upperBound })
    }

    private func finish(_ projection: Projection, end: Int? = nil, flowing: [Range<Int>] = []) -> RenderedBlock {
        guard !isActive else {
            return projection.renderedActive(lines.block, source: lines.text, newlines: lines.newlines, flowing: flowing)
        }
        return projection.rendered(lines.block, source: lines.text, end: end ?? lines.emptyContentOffset)
    }
}
