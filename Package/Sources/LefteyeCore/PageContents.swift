struct PageContents: Sendable {
    let blocks: [RenderedBlock]
    let definitions: LinkDefinitions

    init(_ source: String, cursor: Int?, reusing old: [RenderedBlock] = [], definitions known: LinkDefinitions = .none) {
        self.init(BlockParser.parse(source), source, cursor: cursor, reusing: old, definitions: known)
    }

    init?(unlessCancelled source: String, cursor: Int?, reusing old: [RenderedBlock], definitions known: LinkDefinitions) {
        guard !Task.isCancelled else { return nil }
        let parsed = BlockParser.parse(source)
        guard !Task.isCancelled else { return nil }
        self.init(parsed, source, cursor: cursor, reusing: old, definitions: known)
    }

    private init(_ parsed: [Block], _ source: String, cursor: Int?, reusing old: [RenderedBlock], definitions known: LinkDefinitions) {
        definitions = LinkDefinitions(blocks: parsed, in: source)
        let old = definitions.isIdentical(to: known) ? old[...] : []
        blocks = Self.render(parsed, in: source, cursor: cursor, reusing: old, definitions: definitions)
    }

    static func blocks(
        ofRegion source: String, at start: Int, cursor: Int?, reusing old: ArraySlice<RenderedBlock>, definitions: LinkDefinitions
    ) -> [RenderedBlock] {
        let region = IsolatedText(source, at: start)
        let parsed = BlockParser.parse(region.text, definitions: definitions)
        let cursor = cursor.map { $0 - region.start }
        var blocks = render(parsed, in: region.text, cursor: cursor, reusing: old, definitions: definitions)
        for position in blocks.indices { blocks[position].move(to: blocks[position].block.range.lowerBound + region.start) }
        return blocks
    }

    private static func render(
        _ parsed: [Block], in text: String, cursor: Int?, reusing old: ArraySlice<RenderedBlock>, definitions: LinkDefinitions
    ) -> [RenderedBlock] {
        var parsed = parsed
        let active = cursor.map { activate($0, in: &parsed) }
        var reusable = ReusableBlocks(old).matches(for: parsed, in: text, active: active)
        let missing = parsed.indices.filter { reusable[$0] == nil }
        let position = active.flatMap { active in missing.firstIndex(of: active) }
        let rendered = BlockRenderer.render(missing.map { parsed[$0] }, in: text, definitions: definitions, active: position)
        for (position, block) in zip(missing, rendered) { reusable[position] = block }
        return reusable.compactMap { $0 }
    }

    private static func activate(_ cursor: Int, in blocks: inout [Block]) -> Int {
        let next = blocks.partitionPoint { $0.range.lowerBound <= cursor }
        if next > 0, blocks[next - 1].range.upperBound >= cursor { return next - 1 }
        blocks.insert(.blank(at: cursor), at: next)
        return next
    }
}

struct IsolatedText {
    let text: String
    let start: Int

    init(_ source: String, at start: Int) {
        text = start > 0 ? "\n" + source : source
        self.start = start > 0 ? start - 1 : 0
    }
}

private struct ReusableBlocks {
    private let old: [RenderedBlock]

    init(_ old: ArraySlice<RenderedBlock>) {
        self.old = Array(old)
    }

    func matches(for blocks: [Block], in text: String, active: Int?) -> [RenderedBlock?] {
        var matches: [RenderedBlock?] = Array(repeating: nil, count: blocks.count)
        guard !old.isEmpty else { return matches }
        let ranges = SourceBuffer(text).byteRanges(of: blocks.map(\.range))
        var text = text
        text.withUTF8 { bytes in
            func take(_ candidate: Int, for position: Int) -> Bool {
                let source = UnsafeBufferPointer(rebasing: bytes[ranges[position]])
                guard old[candidate].canServe(as: blocks[position], source, isActive: position == active) else { return false }
                matches[position] = old[candidate]
                matches[position]?.move(to: blocks[position].range.lowerBound)
                return true
            }
            var start = 0
            while start < min(blocks.count, old.count), take(start, for: start) { start += 1 }
            var end = 0
            while end < min(blocks.count, old.count) - start, take(old.count - 1 - end, for: blocks.count - 1 - end) { end += 1 }
            let remaining = start..<(old.count - end)
            let missing = start..<(blocks.count - end)
            guard !remaining.isEmpty, !missing.isEmpty else { return }
            let candidates = Dictionary(grouping: remaining) { Self.hash(old[$0].source.utf8) }
            for position in missing {
                let hash = Self.hash(UnsafeBufferPointer(rebasing: bytes[ranges[position]]))
                _ = candidates[hash]?.first { take($0, for: position) }
            }
        }
        return matches
    }

    private static func hash(_ bytes: some Collection<UInt8>) -> Int {
        var hasher = Hasher()
        let isContiguous: Void? = bytes.withContiguousStorageIfAvailable { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        if isContiguous == nil { bytes.forEach { hasher.combine($0) } }
        return hasher.finalize()
    }
}

extension RenderedBlock {
    fileprivate func canServe(as other: Block, _ bytes: UnsafeBufferPointer<UInt8>, isActive: Bool) -> Bool {
        guard !isProvisional, self.isActive == isActive, source.utf8.count == bytes.count, block.kind == other.kind,
            block.containers == other.containers,
            !block.dependsOnPrecedingLines, (block.range.lowerBound == 0) == (other.range.lowerBound == 0) || !source.hasByteOrderMark
        else { return false }
        return source.utf8.withContiguousStorageIfAvailable { $0.isIdentical(to: bytes) } ?? source.utf8.elementsEqual(bytes)
    }

    func looksLike(_ other: RenderedBlock) -> Bool {
        isActive == other.isActive && block.kind == other.block.kind && block.containers == other.block.containers
            && source.isIdentical(to: other.source) && text.isIdentical(to: other.text) && runs == other.runs && map == other.map
    }

    var linkDestinations: [[UInt8]] {
        runs.flatMap { run in
            run.styles.compactMap { style in
                if case .link(let destination) = style { Array(destination.utf8) } else { nil }
            }.sorted { $0.lexicographicallyPrecedes($1) }
        }
    }
}

extension String {
    fileprivate var hasByteOrderMark: Bool {
        utf8.starts(with: [0xEF, 0xBB, 0xBF])
    }
}

extension Block {
    static func blank(at offset: Int) -> Block {
        Block(kind: .paragraph, containers: [], range: offset..<offset)
    }

    var dependsOnPrecedingLines: Bool {
        guard let container = containers.last else { return false }
        if case .callout = container { return true }
        switch kind {
        case .code, .html, .linkDefinitions, .table: return !container.holdsMarker
        default: return false
        }
    }
}

extension Block.Container {
    var isItem: Bool {
        switch self {
        case .bullet, .ordered, .task: true
        case .quote, .callout: false
        }
    }

    var holdsMarker: Bool {
        switch self {
        case .bullet(let first), .ordered(_, let first), .task(_, let first): first
        case .quote, .callout: false
        }
    }
}

extension LinkDefinitions {
    func isIdentical(to other: LinkDefinitions) -> Bool {
        guard self == other, standIns.isIdentical(to: other.standIns) else { return false }
        var position = 0
        while let destination = destination(for: String(position)) {
            guard other.destination(for: String(position))?.isIdentical(to: destination) == true else { return false }
            position += 1
        }
        return true
    }
}

extension RandomAccessCollection where Index == Int {
    func partitionPoint(where isBefore: (Element) -> Bool) -> Int {
        var low = startIndex
        var high = endIndex
        while low < high {
            let middle = (low + high) / 2
            if isBefore(self[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
