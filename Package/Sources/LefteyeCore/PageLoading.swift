struct LoadedPart: Sendable {
    let start: Int
    let text: String
    let blocks: [RenderedBlock]
}

struct LoadedChunk: Sendable {
    let parts: [LoadedPart]
    let end: String.Index
    let hasDefinitions: Bool
}

struct Unloaded {
    let text: String
    let start: Int
    let chunkLength: Int
    var parsed: String.Index
    var appended: String.Index
    var parts: [LoadedPart] = []
    var next: Task<LoadedChunk?, Never>?

    init(text: String, start: Int, chunkLength: Int) {
        self.text = text
        self.start = start
        self.chunkLength = chunkLength
        parsed = text.startIndex
        appended = text.startIndex
    }

    var isParsed: Bool { parsed == text.endIndex }
    var isAppended: Bool { appended == text.endIndex }
}

enum StagedOpening {
    static let smallestStagedFile = 256 * 1024
    static let firstHead = 24 * 1024
    static let chunkLength = 256 * 1024
    static let mostBlocksInPart = 400
    static let mostBytesInPart = 24 * 1024

    static func split(_ source: String, smallest: Int, head: Int, chunkLength: Int) -> (shown: String, unloaded: Unloaded?) {
        guard let length = headLength(of: source, smallest: smallest, head: head) else { return (source, nil) }
        let split = source.utf16.index(source.startIndex, offsetBy: length)
        return (String(source[..<split]), Unloaded(text: String(source[split...]), start: length, chunkLength: chunkLength))
    }

    static func headLength(of source: String, smallest: Int, head: Int) -> Int? {
        let bytes = source.utf8.count
        guard bytes > smallest else { return nil }
        var size = head
        while size * 2 <= bytes {
            if let length = headLength(of: source, near: size) { return length }
            size *= 2
        }
        return nil
    }

    private static func headLength(of source: String, near size: Int) -> Int? {
        let utf8 = source.utf8
        let limit = utf8.index(utf8.startIndex, offsetBy: size)
        guard let newline = utf8[limit...].firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        let candidate = String(source[..<utf8.index(after: newline)])
        let blocks = PageContents(candidate, cursor: nil).blocks
        return lastBoundary(in: blocks, after: candidate.utf16.count / 2).map { blocks[$0].block.range.lowerBound }
    }

    private static func lastBoundary(in blocks: [RenderedBlock], after smallest: Int) -> Int? {
        blocks.indices.dropFirst().last { index in
            blocks[index].block.range.lowerBound >= smallest && blocks.isBoundary(at: index)
        }
    }

    static func chunk(of text: String, from start: String.Index, at offset: Int, length chunkLength: Int, definitions: LinkDefinitions)
        -> LoadedChunk?
    {
        let utf8 = text.utf8
        var size = chunkLength
        while !Task.isCancelled {
            var end = text.endIndex
            if utf8.distance(from: start, to: end) > 2 * size,
                let newline = utf8[utf8.index(start, offsetBy: size)...].firstIndex(of: UInt8(ascii: "\n"))
            {
                end = utf8.index(after: newline)
            }
            let region = String(text[start..<end])
            let blocks = PageContents.blocks(ofRegion: region, at: offset, cursor: nil, reusing: [], definitions: definitions)
            guard !Task.isCancelled else { return nil }
            var kept = blocks[...]
            var length = region.utf16.count
            if end != text.endIndex {
                guard let boundary = lastBoundary(in: blocks, after: offset + length / 2) else {
                    size *= 2
                    continue
                }
                kept = blocks[..<boundary]
                length = blocks[boundary].block.range.lowerBound - offset
            }
            return LoadedChunk(
                parts: parts(of: region, length: length, at: offset, blocks: kept),
                end: text.utf16.index(start, offsetBy: length),
                hasDefinitions: kept.contains { $0.block.kind == .linkDefinitions })
        }
        return nil
    }

    private static func parts(of text: String, length: Int, at start: Int, blocks: ArraySlice<RenderedBlock>) -> [LoadedPart] {
        var ranges: [Range<Int>] = []
        var groups: [Range<Int>] = []
        var first = blocks.startIndex
        var position = 0
        while first < blocks.endIndex {
            var end = first + 1
            while end < blocks.endIndex, end - first < mostBlocksInPart,
                blocks[end].block.range.lowerBound - start - position < mostBytesInPart
            {
                end += 1
            }
            let next = end < blocks.endIndex ? blocks[end].block.range.lowerBound - start : length
            ranges.append(position..<next)
            groups.append(first..<end)
            position = next
            first = end
        }
        if ranges.isEmpty { ranges = [0..<length] }
        let texts = SourceBuffer(text).texts(in: ranges)
        return ranges.indices.map { index in
            LoadedPart(
                start: start + ranges[index].lowerBound, text: String(texts[index]),
                blocks: index < groups.count ? Array(blocks[groups[index]]) : [])
        }
    }
}

extension PageModel {
    public convenience init(opening source: String) {
        self.init(
            opening: source, smallest: StagedOpening.smallestStagedFile, head: StagedOpening.firstHead, chunkLength: StagedOpening.chunkLength)
    }

    convenience init(opening source: String, smallest: Int, head: Int, chunkLength: Int) {
        let (shown, unloaded) = StagedOpening.split(source, smallest: smallest, head: head, chunkLength: chunkLength)
        self.init(source: shown)
        self.unloaded = unloaded
    }

    public func reopen(_ source: String) {
        reopen(source, smallest: StagedOpening.smallestStagedFile, head: StagedOpening.firstHead, chunkLength: StagedOpening.chunkLength)
    }

    func reopen(_ source: String, smallest: Int, head: Int, chunkLength: Int) {
        stopLoading()
        let (shown, unloaded) = StagedOpening.split(source, smallest: smallest, head: head, chunkLength: chunkLength)
        restart(with: Page(shown))
        self.unloaded = unloaded
        loadedLinkDefinitions = false
    }

    public var isLoading: Bool { unloaded != nil }

    public var wholeSource: String {
        guard let unloaded else { return source }
        return source + unloaded.text[unloaded.appended...]
    }

    public func pauseLoading() {
        unloaded?.next?.cancel()
        unloaded?.next = nil
    }

    public func stopLoading() {
        pauseLoading()
        unloaded = nil
    }

    public func prepareNextPart() async -> Bool {
        guard let current = unloaded else { return false }
        guard current.parts.isEmpty else { return true }
        guard !current.isParsed else { return false }
        let parse = current.next ?? parseChunk(after: current)
        let chunk = await parse.value
        guard let chunk, unloaded?.next == parse else { return false }
        unloaded?.next = nil
        unloaded?.parts = chunk.parts
        unloaded?.parsed = chunk.end
        if chunk.hasDefinitions { loadedLinkDefinitions = true }
        if let next = unloaded, !next.isParsed { _ = parseChunk(after: next) }
        return true
    }

    public func loadRest() -> [PageChange] {
        guard let current = unloaded else { return [] }
        pauseLoading()
        if !current.isParsed {
            let offset = current.start + current.text.utf16.distance(from: current.text.startIndex, to: current.parsed)
            let length = current.text.utf8.distance(from: current.parsed, to: current.text.endIndex)
            guard
                let chunk = StagedOpening.chunk(
                    of: current.text, from: current.parsed, at: offset, length: length, definitions: page.definitions)
            else { return [] }
            unloaded?.parts += chunk.parts
            unloaded?.parsed = chunk.end
            if chunk.hasDefinitions { loadedLinkDefinitions = true }
        }
        var changes: [PageChange] = []
        while let next = appendNextPart() { changes += next }
        return changes
    }

    public func appendNextPart() -> [PageChange]? {
        guard var current = unloaded, !current.parts.isEmpty else { return nil }
        let part = current.parts.removeFirst()
        current.appended = current.text.utf8.index(current.appended, offsetBy: part.text.utf8.count)
        unloaded = current.isAppended ? nil : current
        return appendPart(part)
    }

    private func parseChunk(after current: Unloaded) -> Task<LoadedChunk?, Never> {
        let definitions = page.definitions
        let offset = current.start + current.text.utf16.distance(from: current.text.startIndex, to: current.parsed)
        let parse = Task.detached(priority: .userInitiated) { [text = current.text, parsed = current.parsed, length = current.chunkLength] in
            StagedOpening.chunk(of: text, from: parsed, at: offset, length: length, definitions: definitions)
        }
        unloaded?.next = parse
        return parse
    }
}
