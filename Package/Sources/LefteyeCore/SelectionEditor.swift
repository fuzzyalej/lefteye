struct SelectionEditor {
    enum Situation {
        case wholeFile
        case textInOneBlock
        case allTextOfTheBlocks
        case firstBlockAndStartOfLast
        case endOfFirstAndLastBlock
        case endAndStartOfTexts
        case endAndStartOfSeparateBlocks
    }

    struct Repairs {
        enum FirstItem {
            case keepsBlocksBelow, losesBlocksBelow, isRemoved
        }

        var blankLineAbove = false
        var blankLineBetween = false
        var blankLineBelow = false
        var removesBlankLinesBelow = false
        var removesPadding = false
        var removesSpacesAtStart = false
        var keepsLineBreak = false
        var firstItem = FirstItem.keepsBlocksBelow
        var blocksBelow = BlocksBelow.Treatment.stay
    }

    private static let placeholder = "x"

    let page: Page
    let first: EditableBlock
    let last: EditableBlock
    let start: Int
    let end: Int
    let text: String
    let situation: Situation
    let isEmptying: Bool
    let typesPlaceholder: Bool

    static func edits(
        in page: Page, replacing start: DisplayPosition, _ end: DisplayPosition, with text: String
    ) -> (edits: [SourceEdit], cursor: Int) {
        let text = text.withUnixLineEndings
        guard !page.blocks.isEmpty else {
            let offset = page.cursor ?? 0
            return (text.isEmpty ? [] : [SourceEdit(range: offset..<offset, replacement: text)], offset + text.utf16.count)
        }
        let (first, last) = page.withoutUntouchedBlocks(page.clamp(min(start, end)), page.clamp(max(start, end)))
        let editor = SelectionEditor(page, from: first, to: last, typing: text)
        return editor.finished(editor.repairedEdits())
    }

    private init(_ page: Page, from start: DisplayPosition, to end: DisplayPosition, typing text: String) {
        self.page = page
        var first = EditableBlock(start.block, in: page)
        var last = start.block == end.block ? first : EditableBlock(end.block, in: page)
        let crosses = first.index < last.index
        self.start = crosses ? first.outsideItsPrefix(start.offset) : start.offset
        self.end = crosses ? last.outsideItsPrefix(end.offset) : end.offset
        situation = Self.situation(first, self.start, last, self.end, in: page)
        isEmptying = text.isEmpty && situation == .allTextOfTheBlocks
        let canLeaveSpaces = last.isText && [.textInOneBlock, .firstBlockAndStartOfLast].contains(situation) && self.end > self.start
        typesPlaceholder = isEmptying || text.isEmpty && canLeaveSpaces && last.holdsMarker
        self.text = typesPlaceholder ? Self.placeholder : text
        first.typesPlaceholder = typesPlaceholder
        last.typesPlaceholder = typesPlaceholder
        self.first = first
        self.last = last
    }

    private static func situation(_ first: EditableBlock, _ start: Int, _ last: EditableBlock, _ end: Int, in page: Page) -> Situation {
        guard first.index < last.index else { return first.holdsAllText(start..<end) ? .allTextOfTheBlocks : .textInOneBlock }
        let coversFirst = start == 0 || first.shown.isActive && !first.keepsItsFence && start <= first.content.lowerBound
        if end == last.length, coversFirst {
            if start == 0, first.index == 0, last.index == page.blocks.count - 1 { return .wholeFile }
            if last.length > 0 || !first.shown.isActive || !first.shown.isBlankLine { return .allTextOfTheBlocks }
        }
        if start == 0 || first.shown.isActive && first.shown.isBlankLine { return .firstBlockAndStartOfLast }
        if last.isWhole(0..<end) { return .endOfFirstAndLastBlock }
        return first.isText && last.isText ? .endAndStartOfTexts : .endAndStartOfSeparateBlocks
    }

    func finished(_ edits: EditList) -> (edits: [SourceEdit], cursor: Int) {
        (typesPlaceholder ? edits.removingTypedText(text) : edits).finished(defaultCursor: defaultCursor)
    }

    var defaultCursor: Int { first.start + first.shown.map.source(forDisplay: start) }
}

extension SelectionEditor {
    func edits(with repairs: Repairs) -> EditList? {
        guard var edits = edits(inSelectionWith: repairs) else { return nil }
        let below = BlocksBelow(page, after: last.index, losesMarker: { losesMarker($0, $1, repairs) })
        guard let moved = below.edits(repairs.blocksBelow) else { return nil }
        edits.append(moved, movedBy: 0, keepsCaret: false)
        if repairs.removesBlankLinesBelow {
            guard let next = nextDependentIndex else { return nil }
            edits.remove(last.end..<(page.blocks[next].block.range.lowerBound - 1))
        }
        if repairs.removesPadding {
            guard let padding = paddingOfLast else { return nil }
            edits.remove((last.start + padding)..<(last.start + padding + 1))
        }
        if repairs.removesSpacesAtStart, let spaces = spacesAtStart {
            edits.remove((last.start + spaces.lowerBound)..<(last.start + spaces.upperBound))
        }
        if repairs.blankLineAbove {
            guard let previous = previousIndex else { return nil }
            edits.insert(blankLine(between: previous, situation == .firstBlockAndStartOfLast ? last.index : first.index) + "\n", at: first.start)
        }
        if repairs.blankLineBelow {
            guard last.index + 1 < page.blocks.count else { return nil }
            let kept = [.firstBlockAndStartOfLast, .endAndStartOfSeparateBlocks].contains(situation) ? last.index : first.index
            edits.insert("\n" + blankLine(between: kept, last.index + 1, repairs), at: last.end)
        }
        return edits
    }

    private func edits(inSelectionWith repairs: Repairs) -> EditList? {
        var edits = EditList()
        switch situation {
        case .textInOneBlock:
            let keepsFence = first.shown.isActive && first.keepsItsFence && first.content.lowerBound...first.content.upperBound ~= start
            edits.append(first.edits(replacing: start..<(keepsFence ? min(end, first.content.upperBound) : end), with: text), movedBy: first.start)
        case .wholeFile:
            edits.replace(0..<page.buffer.count, withTyped: text)
        case .allTextOfTheBlocks where repairs.firstItem == .isRemoved:
            edits.replace(first.start..<last.end, withTyped: text)
        case .allTextOfTheBlocks:
            let end = first.index == last.index ? end : first.length
            edits.append(first.edits(replacingAllText: start..<end, with: text, isEmptying: isEmptying), movedBy: first.start)
            edits.remove(first.end..<max(first.end, last.end))
        case .firstBlockAndStartOfLast:
            removeFirstBlock(keepingLineBreak: repairs.keepsLineBreak, &edits)
        case .endOfFirstAndLastBlock:
            cutFirst(typing: text, &edits)
            edits.remove(first.end..<last.end)
        case .endAndStartOfTexts:
            joinTexts(&edits)
        case .endAndStartOfSeparateBlocks:
            cutBoth(isSeparated: repairs.blankLineBetween, &edits)
        }
        return edits
    }

    private func losesMarker(_ block: Int, _ depth: Int, _ repairs: Repairs = Repairs()) -> Bool {
        let removesMarker = repairs.firstItem != .keepsBlocksBelow || first.shown.isActive && start < first.content.lowerBound
        return switch situation {
        case .wholeFile: false
        case .textInOneBlock, .allTextOfTheBlocks: (first.index...last.index).contains(block) && (block > first.index || removesMarker)
        case .firstBlockAndStartOfLast: (first.index..<last.index).contains(block) && (block > first.index || depth >= sharedDepth)
        case .endOfFirstAndLastBlock, .endAndStartOfTexts: first.index < block && block <= last.index
        case .endAndStartOfSeparateBlocks: first.index < block && block < last.index
        }
    }

    private var nextDependentIndex: Int? {
        let keepsMarker = first.holdsMarker && !(first.shown.isActive && start < first.content.lowerBound)
        return nextIndex(dependingOn: keepsMarker ? [first.index, last.index] : [first.index])
    }

    var nextBelongsToTheLastItem: Bool {
        last.index > first.index && nextIndex(dependingOn: [last.index]) != nil
    }

    private func nextIndex(dependingOn owners: [Int]) -> Int? {
        guard let next = page.blocks[(last.index + 1)...].firstIndex(where: { !$0.isBlankLine }) else { return nil }
        let items = ContainerTracker(at: next, in: page.blocks).items
        let isDependent = zip(items, page.blocks[next].block.containers).contains { item, container in
            item.map { owners.contains($0.block) } == true && !container.holdsMarker
        }
        let changesKind = page.blocks[next].keepsItsKindOnlyAfterABlankLine
        return isDependent && !changesKind ? next : nil
    }

    var previousIndex: Int? {
        page.blocks[..<first.index].lastIndex { !$0.block.range.isEmpty }
    }

    func blankLine(between index: Int, _ other: Int, _ repairs: Repairs = Repairs()) -> String {
        let prefixes = [index, other].map { index in
            let isMoved = index == last.index && last.index > first.index || index > last.index && repairs.blocksBelow != .stay
            let tracker = ContainerTracker(at: index, in: page.blocks)
            let kept = tracker.prefix.steps.indices.filter { depth in
                !isMoved || !(tracker.items[depth].map { $0.block != index && losesMarker($0.block, depth, repairs) } ?? false)
            }
            return ContainerPrefix(steps: kept.map { tracker.prefix.steps[$0] }).quotes
        }
        return (prefixes[0].steps.count <= prefixes[1].steps.count ? prefixes[0] : prefixes[1]).blankLine
    }
}
