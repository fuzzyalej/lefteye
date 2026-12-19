public struct SourceBlocks {
    private let count: Int
    private let element: (Int) -> Block

    public init<Blocks: RandomAccessCollection>(_ blocks: Blocks) where Blocks.Element == Block {
        count = blocks.count
        element = { blocks[blocks.index(blocks.startIndex, offsetBy: $0)] }
    }

    init(parsing source: String) {
        self.init(BlockParser.parse(source))
    }

    func block(atLineStart offset: Int) -> Block? {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if element(middle).range.lowerBound <= offset { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        let block = element(low - 1)
        return offset <= block.range.upperBound ? block : nil
    }
}

extension SourceLines {
    func block(of line: Line) -> Block? {
        blocks.block(atLineStart: line.start)
    }

    func verbatimBlock(of line: Line) -> Block? {
        guard let block = block(of: line) else { return nil }
        switch block.kind {
        case .code, .frontMatter, .html: return block
        default: return nil
        }
    }

    func isVerbatim(_ line: Line) -> Bool {
        verbatimBlock(of: line) != nil
    }

    func inlineAreas(of line: Line) -> [Range<Int>] {
        let parts = line.parts
        guard let block = block(of: line) else {
            return parts.isBlank ? [parts.contentStart..<line.units.count] : []
        }
        switch block.kind {
        case .paragraph:
            return [parts.contentStart..<line.units.count]
        case .heading:
            if line.start > block.range.lowerBound, parts.isSetextUnderline { return [] }
            if parts.headingEnd != nil { return [parts.contentStart..<parts.headingTextEnd] }
            let inner = MarkdownLine(Array(line.units[parts.contentStart...]))
            guard inner.headingEnd != nil else { return [parts.contentStart..<line.units.count] }
            return [(parts.contentStart + inner.contentStart)..<(parts.contentStart + inner.headingTextEnd)]
        case .table:
            return parts.isTableDelimiterRow ? [] : parts.tableCells
        default:
            return []
        }
    }
}
