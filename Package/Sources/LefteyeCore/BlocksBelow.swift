struct BlocksBelow {
    enum Treatment: Equatable {
        case stay
        case leaveTheirItem
        case moveToTheItem(of: Int)
    }

    private struct Move {
        let depths: Range<Int>
        let outdent: Int
        let indent: Int
        let containers: [Block.Container]
    }

    private let page: Page
    private let last: Int
    private let losesMarker: (_ block: Int, _ depth: Int) -> Bool

    init(_ page: Page, after last: Int, losesMarker: @escaping (_ block: Int, _ depth: Int) -> Bool) {
        self.page = page
        self.last = last
        self.losesMarker = losesMarker
    }

    func edits(_ treatment: Treatment) -> EditList? {
        guard treatment != .stay else { return EditList() }
        if case .moveToTheItem(let index) = treatment, !page.blocks[index].block.containers.contains(where: \.isItem) { return nil }
        var edits = EditList()
        var tracker = ContainerTracker(at: last, in: page.blocks)
        var outdents: [Int: Int] = [:]
        var previous: (end: Int, containers: [Block.Container]?)?
        for index in page.blocks.indices[(last + 1)...] where !page.blocks[index].block.range.isEmpty {
            tracker.advance(to: index, in: page.blocks)
            let block = EditableBlock(index, in: page)
            let move = move(of: block, tracker, treatment, &outdents)
            if let previous, let containers = previous.containers, block.start - previous.end == 1,
                block.shown.needsBlankLine(after: containers, as: move?.containers)
            {
                let prefix = move.map { tracker.prefix.replacing($0.depths, with: []) } ?? tracker.prefix
                edits.insert(prefix.quotes.blankLine + "\n", at: block.start)
            }
            guard let move else { break }
            for (range, text) in block.linesMoved(move.depths, of: tracker.prefix, outdent: move.outdent, indent: move.indent) {
                edits.replace((block.start + range.lowerBound)..<(block.start + range.upperBound), with: text)
            }
            previous = (block.end, block.shown.closesItself || block.shown.isBlankLine ? nil : move.containers)
        }
        return previous == nil ? nil : edits
    }

    private func move(of block: EditableBlock, _ tracker: ContainerTracker, _ treatment: Treatment, _ outdents: inout [Int: Int]) -> Move? {
        let lost = block.containers.indices.filter { depth in
            guard !block.containers[depth].holdsMarker, let item = tracker.items[depth] else { return false }
            return losesMarker(item.block, depth)
        }
        guard let start = lost.first else { return nil }
        let depths = start..<(block.containers.indices[start...].first { !lost.contains($0) } ?? block.containers.count)
        let outer = block.containers[..<depths.lowerBound]
        let inner = block.containers[depths.upperBound...]
        let width = tracker.prefix.width(of: depths)
        if case .moveToTheItem(let index) = treatment {
            let target = page.blocks[index].block.containers
            let count = target.indices.dropFirst(start).prefix(depths.count).prefix { target[$0].isItem }.count
            if count > 0 {
                let indent = page.blocks.containerPrefix(of: index).width(of: start..<(start + count))
                let containers = outer + target[start..<(start + count)] + inner
                return Move(depths: depths, outdent: width, indent: indent, containers: Array(containers))
            }
        }
        let root = inner.first?.isItem == true ? tracker.items[depths.upperBound] : nil
        if let root, let outdent = outdents[root.marker] {
            return Move(depths: depths, outdent: outdent, indent: 0, containers: Array(outer + inner))
        }
        let rootBlock = root.map { $0.block == block.index ? block : EditableBlock($0.block, in: page) } ?? block
        let keepsCode = root == nil && block.isIndentedCode
        let indentation = keepsCode ? width : max(width, rootBlock.indentation(after: tracker.prefix.first(start)))
        let outdent = indentation - (tracker.items[start]?.indentation ?? 0)
        if let root { outdents[root.marker] = outdent }
        return Move(depths: depths, outdent: outdent, indent: 0, containers: Array(outer + inner))
    }
}

extension ContainerPrefix {
    var width: Int {
        steps.reduce(0) { width, step in
            switch step {
            case .indentation(let columns), .optionalIndentation(let columns): width + columns
            case .quote: width
            }
        }
    }

    fileprivate func width(of depths: Range<Int>) -> Int {
        first(depths.upperBound).width - first(depths.lowerBound).width
    }

    fileprivate var hasQuote: Bool {
        steps.contains { if case .quote = $0 { true } else { false } }
    }

    fileprivate func dropping(_ count: Int) -> ContainerPrefix {
        ContainerPrefix(steps: Array(steps.dropFirst(count)))
    }
}

extension EditableBlock {
    func indentation(after outer: ContainerPrefix) -> Int {
        var cursor = LineCursor(line: units[lineRanges[0]])
        _ = outer.steps.allSatisfy { cursor.take($0) }
        return cursor.indentation
    }

    func linesMoved(
        _ depths: Range<Int>, of prefix: ContainerPrefix, outdent: Int, indent: Int, followsMarker: Bool = false
    ) -> [(range: Range<Int>, text: String)] {
        let inner = prefix.dropping(depths.lowerBound)
        return lineRanges.enumerated().compactMap { number, line in
            var cursor = LineCursor(line: units[line])
            _ = prefix.first(depths.lowerBound).steps.allSatisfy { cursor.take($0) }
            guard !cursor.isBlank else { return nil }
            let start = (position: cursor.position, column: cursor.column)
            if isVerbatim, !inner.hasQuote, number > 0 || !holdsMarker {
                _ = inner.steps.allSatisfy { cursor.take($0) }
            } else {
                cursor.skipWhitespace()
            }
            let splitTab = followsMarker && number == 0 ? 0 : start.column - LineCursor.width(of: cursor.bytes[..<start.position])
            let text = String(repeating: " ", count: splitTab + max(0, cursor.column - start.column - outdent) + indent)
            let range = (line.lowerBound + start.position)..<(line.lowerBound + cursor.position)
            return units[range].elementsEqual(text.utf16) ? nil : (range, text)
        }
    }
}

extension LineCursor {
    init(line units: ArraySlice<UInt16>) {
        let bytes = units.map { UInt8(exactly: $0) ?? .max }
        self.init(bytes, bytes.indices)
    }
}
