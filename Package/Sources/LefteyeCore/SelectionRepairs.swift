extension SelectionEditor {
    private enum CheckedState {
        case deleted, retyped, both
    }

    func repairedEdits() -> EditList {
        let plain = edits(with: Repairs()) ?? EditList()
        let joinsItems = [.endAndStartOfTexts, .endOfFirstAndLastBlock].contains(situation) || isSpanningAllText
        guard canChangeNeighbors, let check = NeighborCheck(page, around: first.index...last.index, joinsItems: joinsItems) else { return plain }
        if followsAnEmptyCallout, result(of: plain, check, in: .deleted).keepsBlocksBelow { return plain }
        let states: [CheckedState] = typesPlaceholder && !check.isLarge ? [.both, .deleted, .retyped] : [.deleted]
        return states.lazy.compactMap { repairedEdits(check, in: $0) }.first ?? plain
    }

    private func repairedEdits(_ check: NeighborCheck, in state: CheckedState) -> EditList? {
        var repairs = Repairs()
        var edits = edits(with: repairs) ?? EditList()
        var result = result(of: edits, check, in: state)

        func attempt(_ changes: [(inout Repairs) -> Void], until isSolved: (NeighborCheck.Result) -> Bool) {
            for change in changes where !isSolved(result) {
                var candidate = repairs
                change(&candidate)
                guard let candidateEdits = self.edits(with: candidate) else { continue }
                let joinsWhenRetyped = candidate.removesBlankLinesBelow
                let candidateResult = self.result(of: candidateEdits, check, in: state == .both && joinsWhenRetyped ? .deleted : state)
                if isSolved(candidateResult) { (repairs, edits, result) = (candidate, candidateEdits, candidateResult) }
            }
        }

        attempt([{ $0.blankLineAbove = true }], until: \.keepsBlocksAbove)
        let kept = isEmptying && state == .deleted ? 0 : keptCount
        attempt(repairsBesideTheText) { $0.selectedCount >= kept }
        attempt([{ $0.removesPadding = true }], until: \.keepsNeighbors)
        let canLoseLevels = isEmptying && state == .both && nextBelongsToTheLastItem
        attempt(repairsThatKeepLevels) { $0.keepsNeighbors && ($0.keepsLevelsBelow || canLoseLevels) }
        attempt(repairsBelow) { $0.keepsNeighbors && !emptiesIntoRule($0) }
        return result.keepsNeighbors ? edits : nil
    }

    private func result(of edits: EditList, _ check: NeighborCheck, in state: CheckedState) -> NeighborCheck.Result {
        func result(_ finished: (edits: [SourceEdit], cursor: Int), _ length: Int) -> NeighborCheck.Result {
            check.result(of: finished.edits, typed: (finished.cursor - length)..<finished.cursor)
        }
        func deleted() -> NeighborCheck.Result { result(finished(edits), typesPlaceholder ? 0 : text.utf16.count) }
        func retyped() -> NeighborCheck.Result { result(edits.finished(defaultCursor: defaultCursor), text.utf16.count) }
        return switch state {
        case .deleted: deleted()
        case .retyped: retyped()
        case .both: deleted().combined(withRetyped: retyped())
        }
    }

    private var isSpanningAllText: Bool { situation == .allTextOfTheBlocks && first.index < last.index }

    private var repairsBesideTheText: [(inout Repairs) -> Void] {
        [false, true].flatMap { isBelow -> [(inout Repairs) -> Void] in
            [
                { ($0.blankLineBetween, $0.blankLineBelow) = (true, isBelow) },
                { ($0.blankLineAbove, $0.blankLineBelow) = (true, isBelow) },
                { $0.blankLineBelow = isBelow },
            ]
        }
    }

    private func emptiesIntoRule(_ result: NeighborCheck.Result) -> Bool {
        isEmptying && result.selectedHoldsRule
    }

    private var repairsThatKeepLevels: [(inout Repairs) -> Void] {
        if isEmptying { return [{ $0.removesBlankLinesBelow = true }] }
        guard sharedDepth > 0 else { return [] }
        return [false, true].map { blankLine in { ($0.keepsLineBreak, $0.blankLineAbove) = (true, blankLine || $0.blankLineAbove) } }
    }

    private var isNextLineToPrevious: Bool {
        previousIndex.map { first.start - page.blocks[$0].block.range.upperBound == 1 } ?? false
    }

    var paddingOfLast: Int? {
        let start = last.content.lowerBound
        guard spacesAtStart != nil, sharedDepth == 0, last.holdsMarker, start > 1 else { return nil }
        return last.units[(start - 2)..<start].allSatisfy { $0 == 0x20 } ? start - 1 : nil
    }

    var spacesAtStart: Range<Int>? {
        guard [.textInOneBlock, .firstBlockAndStartOfLast, .endAndStartOfSeparateBlocks].contains(situation) else { return nil }
        let keepsMarkerOfLast = situation == .firstBlockAndStartOfLast || last.holdsMarker
        let isTypedElsewhere = situation == .endAndStartOfSeparateBlocks && !first.isObject
        guard text.isEmpty || typesPlaceholder || isTypedElsewhere, last.isText, keepsMarkerOfLast else { return nil }
        let start = last.shown.isActive ? end : last.shown.map.sourceRanges(forDisplay: 0..<end).last?.upperBound ?? last.content.lowerBound
        let isAtStart = first.index < last.index || self.start == (first.shown.isActive ? first.content.lowerBound : 0)
        let count = last.units[start...].prefix { $0 == 0x20 || $0 == 0x09 }.count
        return isAtStart && count > 0 ? start..<(start + count) : nil
    }

    private var canChangeNeighbors: Bool {
        guard situation == .textInOneBlock, spacesAtStart == nil else { return situation != .wholeFile }
        if first.shown.isBlankLine, !first.units.isEmpty { return !text.isEmpty }
        if first.shown.isActive { return start < end && start < first.content.lowerBound }
        return !text.isEmpty && (first.length == 0 || first.isObject)
    }

    private var followsAnEmptyCallout: Bool {
        guard situation == .textInOneBlock, first.shown.isBlankLine, let previous = previousIndex else { return false }
        guard case .callout? = page.blocks[previous].block.containers.last else { return false }
        return page.blocks[previous].text.isEmpty
    }

    private var keptCount: Int {
        switch situation {
        case .wholeFile, .textInOneBlock: 0
        case .allTextOfTheBlocks, .firstBlockAndStartOfLast, .endOfFirstAndLastBlock, .endAndStartOfTexts: 1
        case .endAndStartOfSeparateBlocks:
            [!first.shown.isBlankLine, !last.shown.isBlankLine, !text.isEmpty && isTypedAlone].count { $0 }
        }
    }

    private var isTypedAlone: Bool {
        first.isObject ? last.isObject || last.shown.isBlankLine : first.shown.isBlankLine
    }

    private var repairsBelow: [(inout Repairs) -> Void] {
        var repairs: [(inout Repairs) -> Void] = []
        func add(_ blocksBelow: BlocksBelow.Treatment, keepsLineBreak: Bool = false, firstItem: Repairs.FirstItem = .keepsBlocksBelow) {
            for (blankLine, removesBlankLines) in [(false, isEmptying && firstItem == .keepsBlocksBelow), (false, false), (true, false)] {
                repairs.append {
                    $0.blocksBelow = blocksBelow
                    $0.blankLineBelow = blankLine
                    $0.firstItem = firstItem
                    $0.removesBlankLinesBelow = removesBlankLines
                    $0.removesSpacesAtStart = spacesAtStart != nil
                    $0.keepsLineBreak = keepsLineBreak
                    $0.blankLineAbove = $0.blankLineAbove || keepsLineBreak && isNextLineToPrevious
                }
            }
        }
        add(.stay)
        if [.endAndStartOfTexts, .endOfFirstAndLastBlock].contains(situation) || isSpanningAllText { add(.moveToTheItem(of: first.index)) }
        add(.leaveTheirItem)
        if sharedDepth > 0 {
            add(.stay, keepsLineBreak: true)
            add(.leaveTheirItem, keepsLineBreak: true)
        }
        if isEmptying { add(.leaveTheirItem, firstItem: .losesBlocksBelow) }
        if isEmptying, first.holdsOnlyMarkersOfARule {
            add(.stay, firstItem: .isRemoved)
            add(.leaveTheirItem, firstItem: .isRemoved)
        }
        return repairs
    }
}
