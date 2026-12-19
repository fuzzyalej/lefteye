struct SelectedMarkdown {
    private enum Piece {
        case source(Range<Int>)
        case text(String)
    }

    private let page: Page
    private let firstWhole: Int
    private var pieces: [Piece] = []

    init(_ page: Page, from start: DisplayPosition, to end: DisplayPosition) {
        self.page = page
        guard !page.blocks.isEmpty else {
            firstWhole = 0
            return
        }
        let first = page.clamp(min(start, end))
        let last = page.clamp(max(start, end))
        firstWhole = first.offset > 0 || first.block == last.block ? first.block + 1 : first.block
        if first.block < last.block {
            addBlocks(from: first, to: last)
            return
        }
        let block = EditableBlock(first.block, in: page)
        if block.isWhole(first.offset..<last.offset) {
            let tracker = ContainerTracker(at: first.block, in: page.blocks)
            add(block.markdown(to: last.offset, without: orphanedPrefixes(of: block, tracker)), of: block)
        } else {
            add(block.markdown(of: first.offset..<last.offset), of: block)
        }
    }

    var text: String {
        var sources = page.buffer.texts(in: pieces.compactMap { if case .source(let range) = $0 { range } else { nil } }).makeIterator()
        var text = ""
        for piece in pieces {
            switch piece {
            case .source: text += sources.next() ?? ""
            case .text(let added): text += added
            }
        }
        return text
    }

    private mutating func add(_ parts: [EditableBlock.MarkdownPart], of block: EditableBlock) {
        for part in parts {
            switch part {
            case .source(let range): add((block.start + range.lowerBound)..<(block.start + range.upperBound))
            case .text(let text): pieces.append(.text(text))
            }
        }
    }

    private mutating func add(_ range: Range<Int>) {
        if case .source(let last)? = pieces.last, last.upperBound == range.lowerBound {
            pieces[pieces.count - 1] = .source(last.lowerBound..<range.upperBound)
        } else {
            pieces.append(.source(range))
        }
    }
}

extension SelectedMarkdown {
    private struct Added {
        let end: Int
        let containersThatAbsorb: [Block.Container]?
    }

    private mutating func addBlocks(from first: DisplayPosition, to last: DisplayPosition) {
        var tracker = ContainerTracker(at: first.block, in: page.blocks)
        var previous: Added?
        for index in first.block...last.block {
            if index > first.block { tracker.advance(to: index, in: page.blocks) }
            let shown = page.blocks[index]
            let orphaned = index < firstWhole ? nil : orphanedDepths(shown.block.containers, tracker)
            let isWhole = index >= firstWhole && (index < last.block || last.offset == shown.text.utf16.count && last.offset > 0)
            if index == last.block, last.offset == 0 { continue }
            if index == first.block, index < firstWhole, first.offset == shown.text.utf16.count { continue }

            if let previous { addGap(after: previous, before: shown) }
            var absorbing: [Block.Container]?
            if isWhole, let orphaned {
                addWhole(shown, without: orphaned, of: tracker.prefix)
                absorbing = shown.closesItself ? nil : containers(of: shown, without: orphaned)
            } else if isWhole {
                add(shown.block.range)
            } else {
                let block = EditableBlock(index, in: page)
                if index < firstWhole {
                    add(block.markdown(from: first.offset), of: block)
                    absorbing = block.isVerbatim ? nil : []
                } else {
                    let prefixes = orphanedPrefixes(of: block, tracker)
                    add(block.markdown(to: last.offset, without: prefixes), of: block)
                }
            }
            previous = Added(end: shown.block.range.upperBound, containersThatAbsorb: absorbing)
        }
    }

    private mutating func addWhole(_ block: RenderedBlock, without depths: Range<Int>, of prefix: ContainerPrefix) {
        let start = block.block.range.lowerBound
        var position = start
        for (_, range) in prefix.first(depths.upperBound).ranges(in: Array(block.source.utf16), after: prefix.first(depths.lowerBound)) {
            if position < start + range.lowerBound { add(position..<(start + range.lowerBound)) }
            position = start + range.upperBound
        }
        if position < block.block.range.upperBound { add(position..<block.block.range.upperBound) }
    }

    private func containers(of block: RenderedBlock, without depths: Range<Int>) -> [Block.Container] {
        Array(block.block.containers[..<depths.lowerBound] + block.block.containers[depths.upperBound...])
    }

    private mutating func addGap(after previous: Added, before block: RenderedBlock) {
        let start = block.block.range.lowerBound
        add(previous.end..<start)
        if start - previous.end == 1, let containers = previous.containersThatAbsorb, block.needsBlankLine(after: containers) {
            pieces.append(.text("\n"))
        }
    }

    private func orphanedDepths(_ containers: [Block.Container], _ tracker: ContainerTracker) -> Range<Int>? {
        let isOrphaned = zip(containers, tracker.items).map { container, item in
            container.isItem && !container.holdsMarker && item.map { $0.block < firstWhole } ?? true
        }
        guard let start = isOrphaned.firstIndex(of: true) else { return nil }
        return start..<(isOrphaned[start...].firstIndex(of: false) ?? isOrphaned.count)
    }

    private func orphanedPrefixes(of block: EditableBlock, _ tracker: ContainerTracker) -> EditableBlock.OrphanedPrefixes? {
        orphanedDepths(block.containers, tracker).map { depths in
            let prefix = tracker.prefix.first(depths.upperBound)
            let ranges = prefix.ranges(in: block.units, after: prefix.first(depths.lowerBound)).map(\.prefix)
            return EditableBlock.OrphanedPrefixes(depths: depths, ranges: ranges)
        }
    }
}

extension EditableBlock {
    fileprivate enum MarkdownPart {
        case source(Range<Int>)
        case text(String)
    }

    fileprivate struct OrphanedPrefixes {
        let depths: Range<Int>
        let ranges: [Range<Int>]
    }

    fileprivate func markdown(of selection: Range<Int>) -> [MarkdownPart] {
        if isVerbatim, !shown.isActive { return [.text(String(decoding: Array(shown.text.utf16)[selection], as: UTF16.self))] }
        let prefixes = shown.isActive ? [] : prefixRanges(ofDepths: 0..<containers.count, after: content.lowerBound)
        return source(of: shown.map.sourceRanges(forDisplay: selection), without: prefixes)
    }

    fileprivate func markdown(from offset: Int) -> [MarkdownPart] {
        let isInContent = !shown.isActive || content.contains(offset)
        guard case .code = kind, isInContent else { return markdown(of: offset..<length) }
        let start = shown.isActive ? inactive.map.display(forSource: offset) : offset
        let code = String(decoding: Array(inactive.text.utf16)[start...], as: UTF16.self)
        guard let fence else {
            return [.text(code.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 }.joined(separator: "\n"))]
        }
        return [.text([fence.opening, code, fence.closing].joined(separator: "\n"))]
    }

    fileprivate func markdown(to offset: Int, without orphaned: OrphanedPrefixes?) -> [MarkdownPart] {
        let prefixes = orphaned?.ranges ?? []
        guard offset < length else { return source(of: [0..<units.count], without: prefixes) }
        guard !isVerbatim else {
            let end = shown.isActive ? offset : shown.map.sourceRange(forDisplay: 0..<offset).upperBound
            let code = source(of: [0..<end], without: prefixes)
            guard let fence, content.contains(end) else { return code }
            let prefix = blocks.linePrefix(of: index)
            return code + [.text("\n" + (orphaned.map { prefix.replacing($0.depths, with: []) } ?? prefix).text + fence.closing)]
        }
        guard !shown.isActive else { return source(of: [0..<offset], without: prefixes) }
        let selected = shown.map.sourceRanges(forDisplay: 0..<offset)
        let suffix = isSetextHeading ? [content.upperBound..<units.count] : []
        return source(of: [0..<content.lowerBound] + selected + suffix, without: prefixes)
    }

    private var fence: (opening: String, closing: String)? {
        let opening = String(decoding: units[..<content.lowerBound], as: UTF16.self)
        guard case .code = kind, let start = ["```", "~~~"].compactMap({ opening.firstRange(of: $0)?.lowerBound }).min() else { return nil }
        let line = opening[start...].prefix { $0 != "\n" }
        return (String(line), String(line.prefix { $0 == line.first }))
    }

    private func source(of ranges: [Range<Int>], without removed: [Range<Int>]) -> [MarkdownPart] {
        var parts: [MarkdownPart] = []
        for range in ranges {
            var start = range.lowerBound
            for cut in removed where cut.overlaps(range) {
                if start < cut.lowerBound { parts.append(.source(start..<cut.lowerBound)) }
                start = max(start, min(cut.upperBound, range.upperBound))
            }
            if start < range.upperBound { parts.append(.source(start..<range.upperBound)) }
        }
        return parts
    }
}
