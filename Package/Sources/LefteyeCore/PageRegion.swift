struct PageRegion {
    static let maximumLength = 64 * 1024
    static let mostKeptEdits = 256

    let blocks: Range<Int>
    let source: Range<Int>

    init?(around step: EditStep, in page: [RenderedBlock], count: Int) {
        let edited = step.oldRange
        var end = page.partitionPoint { $0.block.range.lowerBound <= edited.upperBound }
        while end < page.count, !page.isBoundary(at: end, after: edited.upperBound) {
            guard page[end].block.range.lowerBound - edited.lowerBound <= Self.maximumLength else { return nil }
            end += 1
        }
        let sourceEnd = end < page.count ? page[end].block.range.lowerBound + step.growth : count

        var start = page.partitionPoint { $0.block.range.lowerBound < edited.lowerBound }
        var sourceStart = 0
        while start > 0 {
            start -= 1
            let block = page[start]
            guard sourceEnd - block.block.range.lowerBound <= Self.maximumLength else { return nil }
            if page.isBoundary(at: start), block.block.range.lowerBound + block.firstLineLength < edited.lowerBound {
                sourceStart = block.block.range.lowerBound
                break
            }
        }
        guard sourceEnd - sourceStart <= Self.maximumLength else { return nil }
        blocks = start..<end
        source = sourceStart..<sourceEnd
    }
}

extension [RenderedBlock] {
    func isBoundary(at index: Int, after edited: Int = -1) -> Bool {
        let block = self[index].block
        guard block.containers.isEmpty, !block.range.isEmpty else { return false }
        if block.range.lowerBound == 0 || self[index].startsOnAnyLine { return true }
        let previous = self[..<index].last { !$0.block.range.isEmpty }?.block.range.upperBound ?? -1
        return previous >= edited && block.range.lowerBound - previous > 1
    }
}

extension RenderedBlock {
    fileprivate var firstLineLength: Int {
        source.utf16.firstIndex(of: 0x0A).map { source.utf16.distance(from: source.startIndex, to: $0) } ?? block.range.count
    }

    var startsOnAnyLine: Bool {
        let text = source.utf8.drop { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: ">") }
        switch block.kind {
        case .heading:
            let rest = text.drop { $0 == UInt8(ascii: "#") }
            return (1...6).contains(text.count - rest.count) && rest.first?.isWhitespace != false
        case .code: return text.starts(with: "```".utf8) || text.starts(with: "~~~".utf8)
        default: return false
        }
    }
}

struct KeptBlocks {
    private struct Piece {
        var range: Range<Int>
        var block: Block
        var hasOldText: Bool
    }

    let replaced: Range<Int>
    let blocks: [Block]

    init(touchedBy step: EditStep, in page: [RenderedBlock], of buffer: SourceBuffer) {
        let edited = step.oldRange
        let start = page.partitionPoint { $0.block.range.upperBound < edited.lowerBound }
        let end = page.partitionPoint { $0.block.range.lowerBound <= edited.upperBound }
        replaced = start..<max(start, end)
        let touched = page[replaced].map(\.block).filter { !$0.range.isEmpty }
        var pieces = touched.map { Self.piece(for: $0, after: step) }
        for edit in step.edits where !touched.contains(where: { $0.range.touches(edit.old) }) {
            pieces.append(Piece(range: edit.new, block: .blank(at: 0), hasOldText: false))
        }
        pieces.sort { $0.range.lowerBound < $1.range.lowerBound }
        blocks = Self.joined(pieces, in: buffer).compactMap { piece in
            Self.withoutBlankLines(piece.range, in: buffer).map { Block(kind: piece.block.kind, containers: piece.block.containers, range: $0) }
        }
    }

    private static func piece(for block: Block, after step: EditStep) -> Piece {
        var growth = 0
        var start: Int?
        var end = block.range.upperBound
        var removed = 0
        for edit in step.edits {
            if edit.old.lowerBound > block.range.upperBound { break }
            if edit.old.upperBound >= block.range.lowerBound, start == nil {
                start = min(block.range.lowerBound + growth, edit.new.lowerBound)
            }
            removed += edit.old.clamped(to: block.range).count
            growth = edit.new.upperBound - edit.old.upperBound
            end = max(block.range.upperBound, edit.old.upperBound) + growth
        }
        return Piece(range: (start ?? block.range.lowerBound + growth)..<end, block: block, hasOldText: removed < block.range.count)
    }

    private static func joined(_ pieces: [Piece], in buffer: SourceBuffer) -> [Piece] {
        pieces.reduce(into: []) { joined, piece in
            guard let last = joined.last,
                piece.range.lowerBound <= last.range.upperBound || !buffer[last.range.upperBound..<piece.range.lowerBound].utf8.contains(.lineFeed)
            else { return joined.append(piece) }
            joined[joined.count - 1] = Piece(
                range: last.range.lowerBound..<max(last.range.upperBound, piece.range.upperBound),
                block: last.hasOldText ? last.block : piece.block, hasOldText: last.hasOldText || piece.hasOldText)
        }
    }

    private static func withoutBlankLines(_ range: Range<Int>, in buffer: SourceBuffer) -> Range<Int>? {
        let units = Array(buffer[range].utf16)
        let isText = { (unit: UInt16) in unit != 0x20 && unit != 0x09 && unit != 0x0A }
        guard let first = units.firstIndex(where: isText), let last = units.lastIndex(where: isText) else { return nil }
        let start = units[..<first].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
        let end = units[last...].firstIndex(of: 0x0A) ?? units.count
        return (range.lowerBound + start)..<(range.lowerBound + end)
    }
}

extension Range<Int> {
    fileprivate func touches(_ other: Range<Int>) -> Bool {
        lowerBound <= other.upperBound && other.lowerBound <= upperBound
    }
}
