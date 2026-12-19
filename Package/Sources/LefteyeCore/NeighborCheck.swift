struct NeighborCheck {
    struct Result {
        let keepsBlocksAbove: Bool
        let keepsBlocksBelow: Bool
        let keepsLevelsBelow: Bool
        let selectedCount: Int
        let selectedHoldsRule: Bool

        var keepsNeighbors: Bool { keepsBlocksAbove && keepsBlocksBelow }

        func combined(withRetyped other: Result) -> Result {
            Result(
                keepsBlocksAbove: keepsBlocksAbove && other.keepsBlocksAbove, keepsBlocksBelow: keepsBlocksBelow && other.keepsBlocksBelow,
                keepsLevelsBelow: keepsLevelsBelow, selectedCount: other.selectedCount, selectedHoldsRule: selectedHoldsRule)
        }
    }

    private static let maximumLength = 1 << 20

    let isLarge: Bool
    private let page: Page
    private let start: Int
    private let source: SourceBuffer
    private let old: ArraySlice<RenderedBlock>
    private let above: [Neighbor]
    private let below: [Neighbor]
    private let itemsThatCanTakeOver: [Int]
    private let itemThatCanBeReplaced: Int?

    init?(_ page: Page, around selected: ClosedRange<Int>, joinsItems: Bool) {
        let blocks = page.blocks
        var first = selected.lowerBound
        repeat { first -= 1 } while first > 0 && !blocks.startsOutermostContainer(at: first)
        first = max(first, 0)
        var last = selected.upperBound + 1
        for _ in 0..<2 {
            while last < blocks.count, !blocks.startsOutermostContainer(at: last) { last += 1 }
            last = min(last + 1, blocks.count)
        }
        start = first == 0 ? 0 : blocks[first].block.range.lowerBound
        let end = last == blocks.count ? page.buffer.count : blocks[last - 1].block.range.upperBound
        guard end - start <= Self.maximumLength else { return nil }
        isLarge = end - start > PageRegion.maximumLength

        self.page = page
        source = SourceBuffer(page.buffer[start..<end])
        old = blocks[first..<last]
        let neighbors = Neighbor.all(in: blocks, first..<last)
        above = neighbors[..<(selected.lowerBound - first)].filter(\.isText)
        below = neighbors[(selected.upperBound + 1 - first)...].filter(\.isText)
        itemsThatCanTakeOver = joinsItems ? neighbors[selected.lowerBound - first].levels.compactMap(\.marker) : []
        itemThatCanBeReplaced = neighbors[selected.upperBound - first].levels.last { $0.container.isItem }?.marker
    }

    func result(of edits: [SourceEdit], typed: Range<Int>) -> Result {
        var source = source
        let local = edits.map { edit in
            SourceEdit(range: (edit.range.lowerBound - start)..<(edit.range.upperBound - start), replacement: edit.replacement)
        }
        let positions = NewPositions(source.apply(local), start: start)
        let blocks = PageContents.blocks(ofRegion: source.text, at: start, cursor: nil, reusing: old, definitions: page.definitions)
        let new = Neighbor.all(in: blocks, blocks.indices).filter(\.isText)
        let isLongEnough = new.count >= above.count + below.count
        let typedItems = new.flatMap(\.levels).compactMap(\.marker).filter(typed.contains)
        let takeovers = itemsThatCanTakeOver.compactMap(positions.newPosition) + typedItems
        return Result(
            keepsBlocksAbove: new.count >= above.count && zip(above, new).allSatisfy { $0.isSame(as: $1, positions, in: page) },
            keepsBlocksBelow: isLongEnough && zip(below, new.suffix(below.count)).allSatisfy { old, new in
                let canMove = itemThatCanBeReplaced.map { item in old.levels.contains { $0.marker == item } } ?? false
                return old.isIntact(as: new, positions, replacements: canMove ? takeovers : [], in: page)
            },
            keepsLevelsBelow: isLongEnough && zip(below, new.suffix(below.count)).allSatisfy { $0.levels.count == $1.levels.count },
            selectedCount: new.count - above.count - below.count,
            selectedHoldsRule: new.dropFirst(above.count).dropLast(below.count).contains { $0.block.block.kind == .rule })
    }
}

private struct NewPositions {
    private let step: EditStep
    private let start: Int

    init(_ step: EditStep, start: Int) {
        self.step = step
        self.start = start
    }

    func newPosition(of offset: Int) -> Int? {
        let next = step.edits.partitionPoint { $0.old.lowerBound <= offset - start }
        guard next > 0 else { return offset }
        let edit = step.edits[next - 1]
        return edit.old.contains(offset - start) ? nil : offset + edit.new.upperBound - edit.old.upperBound
    }
}

private struct Neighbor {
    struct Level {
        let container: Block.Container
        let marker: Int?
    }

    let block: RenderedBlock
    let levels: [Level]

    var isText: Bool { !block.isBlankLine }

    static func all(in blocks: [RenderedBlock], _ range: Range<Int>) -> [Neighbor] {
        var tracker = ContainerTracker()
        return range.map { index in
            tracker.advance(to: index, in: blocks)
            let levels = blocks[index].block.containers.enumerated().map { Level(container: $1, marker: tracker.items[$0]?.marker) }
            return Neighbor(block: blocks[index], levels: levels)
        }
    }

    func isSame(as new: Neighbor, _ positions: NewPositions, in page: Page) -> Bool {
        hasSameContent(as: new, in: page) && levels.count == new.levels.count
            && zip(levels, new.levels).allSatisfy { old, new in
                old.container.isSameType(as: new.container) && old.container.holdsMarker == new.container.holdsMarker
                    && old.marker.flatMap(positions.newPosition) == new.marker
            }
    }

    func isIntact(as new: Neighbor, _ positions: NewPositions, replacements: [Int], in page: Page) -> Bool {
        guard hasSameContent(as: new, in: page) else { return false }
        var remaining = levels[...]
        for level in new.levels {
            let match = remaining.firstIndex { old in
                if let marker = level.marker, replacements.contains(marker), old.container.isItem { return true }
                return old.container.isSameType(as: level.container) && old.marker.flatMap(positions.newPosition) == level.marker
            }
            guard let match else { return false }
            remaining = remaining[(match + 1)...]
        }
        return levels.allSatisfy { level in
            guard level.container.holdsMarker, let marker = level.marker.flatMap(positions.newPosition) else { return !level.container.holdsMarker }
            return new.levels.contains { $0.container.holdsMarker && $0.marker == marker }
        }
    }

    private func hasSameContent(as new: Neighbor, in page: Page) -> Bool {
        guard block.block.kind == new.block.block.kind else { return false }
        let old = block.isActive ? page.render(block.block, block.source, isActive: false) : block
        if block.block.kind == .table, old.contentLineCount != new.block.contentLineCount { return false }
        guard block.block.kind == .linkDefinitions else { return old.text.isIdentical(to: new.block.text) }
        return old.text.withoutIndentation == new.block.text.withoutIndentation
    }
}

extension String {
    fileprivate var withoutIndentation: [UInt16] {
        split(separator: "\n", omittingEmptySubsequences: false).flatMap { $0.drop { $0 == " " || $0 == "\t" }.utf16 + [0x0A] }
    }
}

extension RenderedBlock {
    fileprivate var contentLineCount: Int {
        Array(source.utf16)[map.content].count { $0 == 0x0A }
    }
}

extension Block.Container {
    fileprivate func isSameType(as new: Block.Container) -> Bool {
        switch (self, new) {
        case (.quote, .quote), (.callout, .quote), (.quote, .callout), (.callout, .callout), (.bullet, .bullet), (.ordered, .ordered): true
        case (.task, .bullet), (.task, .ordered): true
        case (.task(let done, _), .task(let other, _)): done == other
        default: false
        }
    }
}

extension [RenderedBlock] {
    fileprivate func startsOutermostContainer(at index: Int) -> Bool {
        guard !self[index].block.range.isEmpty else { return false }
        return self[index].block.containers.first?.holdsMarker ?? isBoundary(at: index)
    }
}
