struct Page: Sendable {
    private(set) var buffer: SourceBuffer
    private(set) var blocks: [RenderedBlock]
    private(set) var activeIndex: Int?
    private(set) var cursor: Int?
    private(set) var definitions: LinkDefinitions
    private var inactiveOfActive: RenderedBlock?

    init(_ source: String) {
        buffer = SourceBuffer(source)
        let contents = PageContents(buffer.text, cursor: nil)
        blocks = contents.blocks
        definitions = contents.definitions
    }

    private init(_ page: Page, with contents: PageContents) {
        buffer = page.buffer
        cursor = page.cursor
        blocks = contents.blocks
        definitions = contents.definitions
        activeIndex = blocks.firstIndex(where: \.isActive)
    }

    func reparsed() -> Page {
        Page(self, with: PageContents(buffer.text, cursor: cursor, reusing: blocks, definitions: definitions))
    }

    func reparsedUnlessCancelled() -> Page? {
        PageContents(unlessCancelled: buffer.text, cursor: cursor, reusing: blocks, definitions: definitions).map { Page(self, with: $0) }
    }

    mutating func adopt(_ page: Page) -> [PageChange] {
        var page = page
        if page.cursor != cursor { _ = page.activate(at: cursor) }
        let hasNewDefinitions = !definitions.isIdentical(to: page.definitions)
        definitions = page.definitions
        activeIndex = page.activeIndex
        return replace(blocks.indices, with: page.blocks, comparingLinks: hasNewDefinitions)
    }

    mutating func apply(_ edits: [SourceEdit], cursor: Int?, keepingLineEndings: Bool = false) -> EditResult {
        guard !edits.isEmpty else { return EditResult(changes: activate(at: cursor), inverse: []) }
        let step = buffer.apply(edits, keepingLineEndings: keepingLineEndings)
        let cursor = cursor.map(clamp)
        if let region = PageRegion(around: step, in: blocks, count: buffer.count) {
            let isInside = cursor.map { region.source.contains($0) || $0 == buffer.count && $0 == region.source.upperBound } ?? false
            let updated = PageContents.blocks(
                ofRegion: buffer[region.source], at: region.source.lowerBound, cursor: isInside ? cursor : nil,
                reusing: blocks[region.blocks], definitions: definitions)
            return EditResult(changes: update(region.blocks, with: updated, growth: step.growth, cursor: cursor), inverse: step.inverse)
        }
        if edits.count == 1, let changes = splice(edits[0].replacement, step, cursor: cursor) {
            return EditResult(changes: changes, inverse: step.inverse)
        }
        guard step.edits.count == 1 || step.edits.count <= PageRegion.mostKeptEdits && step.oldRange.count <= PageRegion.maximumLength else {
            self.cursor = cursor
            return EditResult(changes: adopt(reparsed()), inverse: step.inverse)
        }
        let kept = KeptBlocks(touchedBy: step, in: blocks, of: buffer)
        let active = cursor.flatMap { cursor in kept.blocks.firstIndex { $0.range.lowerBound <= cursor && cursor <= $0.range.upperBound } }
        let updated = kept.blocks.enumerated().map { render($1, buffer[$1.range], isActive: $0 == active) }
        return EditResult(changes: update(kept.replaced, with: updated, growth: step.growth, cursor: cursor), inverse: step.inverse)
    }

    private mutating func splice(_ replacement: String, _ step: EditStep, cursor: Int?) -> [PageChange]? {
        guard step.edits.count == 1, let index = activeIndex, let cursor else { return nil }
        let edit = step.edits[0]
        let shown = blocks[index]
        let range = shown.block.range
        guard range.count >= RenderedBlock.shortestSpliced, range.lowerBound <= edit.old.lowerBound, edit.old.upperBound <= range.upperBound,
            replacement.utf16.count == edit.new.count, range.lowerBound <= cursor, cursor <= range.upperBound + step.growth,
            let (rendered, splice) = shown.spliced(edit.old.shifted(by: -range.lowerBound), with: replacement, removed: step.inverse[0].replacement)
        else { return nil }
        blocks[index] = rendered
        for position in (index + 1)..<blocks.count {
            blocks[position].move(to: blocks[position].block.range.lowerBound + step.growth)
        }
        self.cursor = cursor
        return [PageChange(replaced: index..<(index + 1), blocks: [rendered], splice: splice)]
    }

    mutating func append(_ part: LoadedPart) -> [PageChange] {
        let growth = buffer.count - part.start
        buffer.append(part.text)
        let added = part.blocks.map { block in
            var block = block
            block.move(to: block.block.range.lowerBound + growth)
            return block
        }
        let index = blocks.count
        blocks += added
        return added.isEmpty ? [] : [PageChange(replaced: index..<index, blocks: added)]
    }

    private func clamp(_ offset: Int) -> Int {
        min(max(offset, 0), buffer.count)
    }
}

extension Page {
    func block(at offset: Int) -> Int? {
        let next = blocks.partitionPoint { $0.block.range.lowerBound <= offset }
        return next > 0 && blocks[next - 1].block.range.upperBound >= offset ? next - 1 : nil
    }

    mutating func activate(at offset: Int?) -> [PageChange] {
        cursor = offset.map(clamp)
        guard let cursor else { return deactivate() }
        if let activeIndex, block(at: cursor) == activeIndex { return [] }
        if let activeIndex, blocks[activeIndex].block.range.isEmpty, block(at: cursor) == nil {
            let isNext = [activeIndex, activeIndex + 1].contains(blocks.partitionPoint { $0.block.range.lowerBound <= cursor })
            if isNext {
                blocks[activeIndex].move(to: cursor)
                return []
            }
        }
        let changes = deactivate()
        guard let index = block(at: cursor) else {
            let index = blocks.partitionPoint { $0.block.range.lowerBound <= cursor }
            let blank = render(.blank(at: cursor), "", isActive: true)
            blocks.insert(blank, at: index)
            activeIndex = index
            return changes + [PageChange(replaced: index..<index, blocks: [blank])]
        }
        activeIndex = index
        return changes + rerender(index, isActive: true)
    }

    mutating func show(_ rendered: RenderedBlock, at index: Int) {
        let replaced = blocks[index]
        blocks[index] = rendered
        inactiveOfActive = rendered.isActive && !replaced.isActive ? replaced : nil
        if rendered.isActive {
            activeIndex = index
        } else if activeIndex == index {
            activeIndex = nil
        }
    }

    func inactiveRender(of index: Int) -> RenderedBlock {
        let shown = blocks[index]
        guard shown.isActive else { return shown }
        if let inactiveOfActive, inactiveOfActive.block == shown.block, inactiveOfActive.source == shown.source { return inactiveOfActive }
        return render(shown.block, shown.source, isActive: false)
    }

    func activeRenders(of indices: [Int]) -> [RenderedBlock] {
        BlockRenderer.render(indices.map { blocks[$0].block }, in: buffer.text, definitions: definitions) { _ in true }
    }

    private mutating func deactivate() -> [PageChange] {
        guard let index = activeIndex else { return [] }
        activeIndex = nil
        guard blocks[index].block.range.isEmpty else { return rerender(index, isActive: false) }
        blocks.remove(at: index)
        return [PageChange(replaced: index..<(index + 1), blocks: [])]
    }

    private mutating func rerender(_ index: Int, isActive: Bool) -> [PageChange] {
        blocks[index] = render(blocks[index].block, blocks[index].source, isActive: isActive)
        return [PageChange(replaced: index..<(index + 1), blocks: [blocks[index]])]
    }

    func render(_ block: Block, _ source: String, isActive: Bool) -> RenderedBlock {
        guard !block.dependsOnPrecedingLines else {
            return BlockRenderer.render(block, in: buffer.text, definitions: definitions, active: isActive)
        }
        let start = block.range.lowerBound
        let isolated = IsolatedText(source, at: start)
        let range = (start - isolated.start)..<(block.range.upperBound - isolated.start)
        let local = Block(kind: block.kind, containers: block.containers, range: range)
        var rendered = BlockRenderer.render(local, in: isolated.text, definitions: definitions, active: isActive)
        rendered.move(to: start)
        return rendered
    }
}

extension Page {
    private mutating func update(_ replaced: Range<Int>, with updated: [RenderedBlock], growth: Int, cursor: Int?) -> [PageChange] {
        var changes = replace(replaced, with: updated)
        let added = updated.count - replaced.count
        for position in (replaced.upperBound + added)..<blocks.count {
            blocks[position].move(to: blocks[position].block.range.lowerBound + growth)
        }
        activeIndex = activeIndex.flatMap { index in
            replaced.contains(index) ? nil : index < replaced.lowerBound ? index : index + added
        }
        guard let active = updated.firstIndex(where: \.isActive) else { return changes + activate(at: cursor) }
        let count = blocks.count
        let index = replaced.lowerBound + active
        let isBelow = activeIndex.map { $0 < index } ?? false
        changes += deactivate()
        activeIndex = isBelow ? index - (count - blocks.count) : index
        self.cursor = cursor
        return changes
    }

    private mutating func replace(_ range: Range<Int>, with updated: [RenderedBlock], comparingLinks: Bool = false) -> [PageChange] {
        func isUnchanged(_ index: Int, _ position: Int) -> Bool {
            blocks[index].looksLike(updated[position])
                && (!comparingLinks || blocks[index].linkDestinations == updated[position].linkDestinations)
        }
        let shared = min(range.count, updated.count)
        var start = 0
        while start < shared, isUnchanged(range.lowerBound + start, start) { start += 1 }
        var end = 0
        while end < shared - start, isUnchanged(range.upperBound - 1 - end, updated.count - 1 - end) { end += 1 }

        let replaced = (range.lowerBound + start)..<(range.upperBound - end)
        let added = start..<(updated.count - end)
        var changes: [PageChange] = []
        if replaced.count == added.count {
            var runs: [Range<Int>] = []
            for position in added where !isUnchanged(range.lowerBound + position, position) {
                if let last = runs.last, last.upperBound == position {
                    runs[runs.count - 1] = last.lowerBound..<(position + 1)
                } else {
                    runs.append(position..<(position + 1))
                }
            }
            changes = runs.map { run in
                let replaced = (range.lowerBound + run.lowerBound)..<(range.lowerBound + run.upperBound)
                let splice = run.count == 1 ? updated[run.lowerBound].splice(from: blocks[replaced.lowerBound]) : nil
                return PageChange(replaced: replaced, blocks: Array(updated[run]), splice: splice)
            }
        } else {
            changes = [PageChange(replaced: replaced, blocks: Array(updated[added]))]
        }
        for position in 0..<start { blocks[range.lowerBound + position].move(to: updated[position].block.range.lowerBound) }
        for position in 1..<(end + 1) {
            blocks[range.upperBound - position].move(to: updated[updated.count - position].block.range.lowerBound)
        }
        blocks.replaceSubrange(replaced, with: updated[added])
        for (position, block) in updated.enumerated() where blocks[range.lowerBound + position].isProvisional {
            blocks[range.lowerBound + position] = block
        }
        return changes
    }
}
