extension SelectionEditor {
    func removeFirstBlock(keepingLineBreak: Bool, _ edits: inout EditList) {
        let shared = sharedDepth
        let orphan = Orphan(
            last, depths: orphanedDepths(from: shared), movedBelow: shared > 0 ? nil : previousIndex, followsMarker: shared > 0 && !keepingLineBreak,
            in: page.blocks)
        if shared > 0, last.length == 0, !last.shown.isActive {
            edits.replace(last.end..<last.end, withTyped: text)
        } else {
            editLast(typing: text, orphan, keepsCaret: true, &edits)
        }
        guard shared > 0 else { return edits.remove(first.start..<last.start) }
        let staysParagraph = last.isText && !last.isHeading && last.containers.count == shared
        let markerEnd = page.blocks.markerEnd(of: first.index, depth: shared, includesCheckbox: staysParagraph)
        guard !keepingLineBreak else { return edits.remove((first.start + markerEnd)..<(last.start - 1)) }
        let kept = last.isIndentedCode && last.containers.count == shared ? first.withoutPadding(markerEnd) : markerEnd
        let prefixEnd = last.prefixRanges(ofDepths: 0..<shared)[0].upperBound
        let removed = (first.start + kept)..<(last.start + prefixEnd)
        let hasSpace = kept > 0 && [0x20, 0x09].contains(first.units[kept - 1])
        edits.replace(removed, with: hasSpace ? "" : " ")
    }

    func joinTexts(_ edits: inout EditList) {
        cutFirst(typing: text, &edits)
        let suffix = max(first.content.upperBound, first.shown.isActive ? start : 0)..<first.units.count
        edits.remove((first.start + suffix.lowerBound)..<(last.start + last.content.lowerBound))

        let cut = last.shown.isActive ? [0..<max(end, last.content.lowerBound)] : last.shown.map.sourceRanges(forDisplay: 0..<end)
        let cutEnd = cut.last?.upperBound ?? last.content.lowerBound
        let quotePrefixes = last.quoteDepth > first.quoteDepth ? last.prefixRanges(ofDepths: 0..<last.containers.count, after: cutEnd) : []
        var removed = EditList()
        for range in cut + quotePrefixes { removed.remove(range) }
        edits.append(last.keepingDelimiters(removed, removing: cut), movedBy: last.start, keepsCaret: false)

        let lastContentEnd = last.start + max(cutEnd, last.content.upperBound)
        if first.isSetextHeading { edits.insert(String(decoding: first.units[suffix], as: UTF16.self), at: lastContentEnd) }
        if last.isHeading { edits.remove(lastContentEnd..<last.end) }
    }

    func cutBoth(isSeparated: Bool, _ edits: inout EditList) {
        let typesInLast = first.isObject && !last.isObject
        cutFirst(typing: typesInLast ? "" : text, &edits)
        var previous = last.index - 1
        while previous > first.index, page.blocks[previous].isBlankLine { previous -= 1 }
        let gapStart = page.blocks[previous].block.range.upperBound
        edits.remove(first.end..<gapStart)
        if isSeparated { edits.insert("\n" + blankLine(between: first.index, last.index), at: gapStart) }
        let orphan = Orphan(last, depths: orphanedDepths(from: 0), movedBelow: first.index, followsMarker: false, in: page.blocks)
        editLast(typing: typesInLast ? text : "", orphan, keepsCaret: typesInLast, &edits)
    }

    func cutFirst(typing text: String, _ edits: inout EditList) {
        edits.append(first.edits(replacing: first.selection(from: start), with: text), movedBy: first.start)
    }

    private func editLast(typing text: String, _ orphan: Orphan?, keepsCaret: Bool, _ edits: inout EditList) {
        let isTypedAbove = end == 0 && !text.isEmpty && [.html, .linkDefinitions].contains(last.kind)
        let edited = isTypedAbove
            ? last.editsTypingAbove(text) : last.edits(replacing: last.selection(to: end), with: text, under: orphan?.linePrefix)
        edits.append(edited, movedBy: last.start, keepsCaret: keepsCaret)
        for (range, text) in orphan?.movedLines ?? [] where !edited.touches(range) {
            edits.replace((last.start + range.lowerBound)..<(last.start + range.upperBound), with: text)
        }
    }
}

extension SelectionEditor {
    private var markersOfLast: [Int?] {
        last.containers.enumerated().map { depth, container in
            container.isItem && !container.holdsMarker ? page.blocks.markerIndex(ofContainer: depth, for: last.index) : nil
        }
    }

    var sharedDepth: Int {
        guard situation == .firstBlockAndStartOfLast else { return 0 }
        return markersOfLast.lastIndex(of: first.index).map { $0 + 1 } ?? 0
    }

    private func orphanedDepths(from depth: Int) -> Range<Int>? {
        let markers = markersOfLast
        let isRemoved = { (marker: Int?) in marker.map { $0 > first.index } ?? false }
        guard let start = markers.indices.dropFirst(depth).first(where: { isRemoved(markers[$0]) }) else { return nil }
        return start..<(markers.indices[start...].first { !isRemoved(markers[$0]) } ?? markers.count)
    }
}

private struct Orphan {
    let linePrefix: ContainerPrefix
    let movedLines: [(range: Range<Int>, text: String)]

    init?(_ block: EditableBlock, depths: Range<Int>?, movedBelow previous: Int?, followsMarker: Bool, in blocks: [RenderedBlock]) {
        guard let depths else { return nil }
        let prefix = blocks.containerPrefix(of: block.index)
        var adopted = ContainerPrefix()
        if block.isIndentedCode, let previous, blocks[previous].block.containers.count > depths.lowerBound,
            blocks[previous].block.containers[depths.lowerBound].isItem,
            let step = blocks.containerPrefix(of: previous, depth: depths.lowerBound + 1).steps.last
        {
            adopted = adopted.adding(step)
        }
        let width = prefix.first(depths.upperBound).width - prefix.first(depths.lowerBound).width
        let indentation = ContainerTracker(at: block.index, in: blocks).items[depths.lowerBound]?.indentation ?? 0
        let full = block.isVerbatim ? width : max(width, block.indentation(after: prefix.first(depths.lowerBound)))
        let outdent = full - (adopted.steps.isEmpty ? indentation : 0)
        movedLines = block.linesMoved(depths, of: prefix, outdent: outdent, indent: adopted.width, followsMarker: followsMarker)
        linePrefix = blocks.linePrefix(of: block.index).replacing(depths, with: adopted.steps)
    }
}

extension EditableBlock {
    func holdsAllText(_ selection: Range<Int>) -> Bool {
        guard shown.isActive, !keepsItsFence else { return isWhole(selection) }
        return !content.isEmpty && selection.lowerBound <= content.lowerBound && selection.upperBound >= content.upperBound
    }

    fileprivate func withoutPadding(_ markerEnd: Int) -> Int {
        let spaces = units[..<markerEnd].reversed().prefix { $0 == 0x20 || $0 == 0x09 }.count
        return markerEnd - max(0, spaces - 1)
    }

    func edits(replacingAllText selection: Range<Int>, with text: String, isEmptying: Bool) -> EditList {
        guard length > 0, !shown.isBlankLine else {
            let start = shown.isActive ? max(selection.lowerBound, content.lowerBound) : selection.lowerBound
            return edits(replacing: start..<max(start, selection.upperBound), with: text)
        }
        var edits = EditList()
        if shown.isActive, selection.lowerBound < content.lowerBound {
            edits.replace(selection, withTyped: text)
        } else if isEmptying {
            let emptied = markerWhenEmptied
            edits.replace(emptied.range, withTyped: emptied.marker + text)
        } else {
            let start = isText ? content.lowerBound : markerEnd
            let needsSpace = start > 0 && ![0x20, 0x09, 0x0A, 0x3E].contains(units[start - 1])
            edits.replace(start..<(isText ? content.upperBound : units.count), withTyped: (needsSpace ? " " : "") + text)
        }
        return edits
    }

    var holdsOnlyMarkersOfARule: Bool {
        let marker = String(decoding: units[..<markerWhenEmptied.range.lowerBound], as: UTF16.self)
        return BlockParser.parse(marker).first?.kind == .rule
    }

    private var markerEnd: Int { blocks.markerEnd(of: index, depth: containers.count) }

    private var markerWhenEmptied: (marker: String, range: Range<Int>) {
        if isSetextHeading, case .heading(let level) = kind {
            return (String(repeating: "#", count: level) + " ", content.lowerBound..<units.count)
        }
        guard isHeading || !containers.isEmpty else { return ("", 0..<units.count) }
        let start = isText ? content.lowerBound : markerEnd
        let spaces = units[..<start].reversed().prefix { [0x20, 0x09, 0x0A].contains($0) }
        if spaces.contains(0x0A), start - spaces.count > 0, units[start - spaces.count - 1] == 0x5D, !holdsMarker {
            return ("\n" + blocks.containerPrefix(of: index).text, (start - spaces.count)..<units.count)
        }
        let needsSpace = start > 0 && (spaces.isEmpty || spaces.contains(0x0A))
        return needsSpace ? (" ", (start - spaces.count)..<units.count) : ("", start..<units.count)
    }
}

extension Page {
    func withoutUntouchedBlocks(_ first: DisplayPosition, _ last: DisplayPosition) -> (DisplayPosition, DisplayPosition) {
        guard first.block < last.block else { return (first, last) }
        let start = EditableBlock(first.block, in: self)
        let end = EditableBlock(last.block, in: self)
        let startsBelowFirst = start.isObject && first.offset > 0 && (last.block > first.block + 1 || last.offset > 0)
        let endsAboveLast = last.offset == 0 && !end.isText && !end.shown.isActive
            && (start.length > 0 || last.block > first.block + 1)
        let previous = last.block - 1
        return (
            startsBelowFirst ? DisplayPosition(block: first.block + 1, offset: 0) : first,
            endsAboveLast ? DisplayPosition(block: previous, offset: blocks[previous].text.utf16.count) : last
        )
    }

    func clamp(_ position: DisplayPosition) -> DisplayPosition {
        let index = min(max(position.block, 0), blocks.count - 1)
        let length = blocks[index].text.utf16.count
        let offset = position.block < 0 ? 0 : position.block >= blocks.count ? length : min(max(position.offset, 0), length)
        return DisplayPosition(block: index, offset: offset)
    }
}
