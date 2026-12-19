struct ContainerPrefix {
    enum Step {
        case quote, indentation(Int), optionalIndentation(Int)
    }

    private(set) var steps: [Step] = []

    var text: String {
        steps.map { step in
            switch step {
            case .quote: "> "
            case .indentation(let width), .optionalIndentation(let width): String(repeating: " ", count: width)
            }
        }.joined()
    }

    var blankLine: String {
        String(text.reversed().drop { $0 == " " }.reversed())
    }

    var quotes: ContainerPrefix {
        let end = steps.lastIndex { if case .quote = $0 { true } else { false } }.map { $0 + 1 } ?? 0
        return ContainerPrefix(steps: Array(steps[..<end]))
    }

    func replacing(_ depths: Range<Int>, with steps: some Sequence<Step>) -> ContainerPrefix {
        ContainerPrefix(steps: Array(self.steps[..<depths.lowerBound]) + steps + Array(self.steps[depths.upperBound...]))
    }

    func first(_ count: Int) -> ContainerPrefix {
        ContainerPrefix(steps: Array(steps.prefix(count)))
    }

    func adding(_ step: Step) -> ContainerPrefix {
        ContainerPrefix(steps: steps + [step])
    }

    func length(in line: ArraySlice<UInt16>) -> (count: Int, isComplete: Bool) {
        var cursor = LineCursor(line: line)
        let isComplete = steps.allSatisfy { cursor.take($0) }
        return (cursor.position, isComplete)
    }
}

extension ContainerPrefix {
    func ranges(in units: [UInt16], after outer: ContainerPrefix) -> [(line: Int, prefix: Range<Int>)] {
        units.lineRanges.map { line in
            let start = outer.length(in: units[line]).count
            let end = max(start, length(in: units[line]).count)
            return (line.lowerBound, (line.lowerBound + start)..<(line.lowerBound + end))
        }
    }
}

extension [UInt16] {
    var lineRanges: [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        while let end = self[start...].firstIndex(of: 0x0A) {
            ranges.append(start..<end)
            start = end + 1
        }
        return ranges + [start..<count]
    }
}

extension LineCursor {
    fileprivate func unit(at position: Int) -> Int {
        bytes[..<position].reduce(0) { $0 + LineIndex.utf16Width(ofByte: $1) }
    }

    mutating func take(_ step: ContainerPrefix.Step) -> Bool {
        switch step {
        case .quote:
            var next = self
            next.skipWhitespace()
            guard next.current == UInt8(ascii: ">") else { return false }
            next.advance()
            next.skipWhitespace(toColumn: next.column + 1)
            self = next
            return true
        case .indentation(let width):
            let target = column + width
            skipWhitespace(toColumn: target)
            return column >= target
        case .optionalIndentation(let width):
            skipWhitespace(toColumn: column + width)
            return true
        }
    }

    fileprivate mutating func takeItemMarker() -> (position: Int, indentation: Int, width: Int) {
        let start = column
        skipWhitespace()
        let marker = (position: position, column: column)
        advance(rest.prefix(while: \.isASCIIDigit).count)
        if current != nil { advance() }
        let target = column + (isBlank || indentation > 4 ? 1 : indentation)
        skipWhitespace(toColumn: target)
        return (marker.position, marker.column - start, target - start)
    }

    fileprivate mutating func takeCheckbox() {
        var next = self
        next.skipWhitespace()
        guard next.rest.count >= 3, next.rest.first == UInt8(ascii: "[") else { return }
        next.advance(3)
        next.skipWhitespace(toColumn: next.column + 1)
        self = next
    }
}

extension RenderedBlock {
    var closesItself: Bool {
        switch block.kind {
        case .heading, .rule, .code, .frontMatter: true
        default: false
        }
    }

    var keepsItsKindOnlyAfterABlankLine: Bool {
        switch block.kind {
        case .rule, .linkDefinitions: true
        case .heading, .code: !startsOnAnyLine
        default: false
        }
    }

    var isBlankLine: Bool {
        block.kind == .paragraph && source.utf8.allSatisfy { $0.isSpaceOrTab || $0 == UInt8(ascii: ">") }
    }

    func needsBlankLine(after containers: [Block.Container], as ownContainers: [Block.Container]? = nil) -> Bool {
        if startsOnAnyLine || isBlankLine { return false }
        let own = ownContainers ?? block.containers
        if let depth = own.firstIndex(where: \.holdsMarker) {
            if depth < containers.count, containers[depth].isItem { return false }
            guard !text.isEmpty else { return true }
            if case .ordered(let number, _) = own[depth] { return number != 1 }
            return source.utf8.first { !$0.isSpaceOrTab && $0 != UInt8(ascii: ">") }?.isASCIIDigit == true
        }
        if own.count(where: { !$0.isItem }) > containers.count(where: { !$0.isItem }) { return false }
        guard block.kind == .rule else { return true }
        let line = source.utf8.drop { $0.isSpaceOrTab || $0 == UInt8(ascii: ">") }
        return line.first == UInt8(ascii: "-") && !line.dropFirst().contains { $0.isSpaceOrTab }
    }
}

extension [RenderedBlock] {
    func markerIndex(ofContainer depth: Int, for index: Int) -> Int? {
        for candidate in self[...index].indices.reversed() where !self[candidate].block.range.isEmpty {
            guard self[candidate].block.containers.count > depth else { return nil }
            if self[candidate].block.containers[depth].holdsMarker { return candidate }
        }
        return nil
    }

    func containerPrefix(of index: Int, depth: Int? = nil) -> ContainerPrefix {
        ContainerTracker(at: index, in: self, depth: depth).prefix
    }

    func linePrefix(of index: Int) -> ContainerPrefix {
        let prefix = containerPrefix(of: index)
        guard case .code = self[index].block.kind else { return prefix }
        var cursor = self[index].readFirstLine(after: prefix, depth: self[index].block.containers.count)
        if cursor.isBlank, let next = self[index].source.utf8.firstIndex(of: .lineFeed) {
            let line = [UInt8](self[index].source.utf8[next...].dropFirst().prefix { $0 != .lineFeed })
            cursor = LineCursor(line, line.indices)
            _ = prefix.steps.allSatisfy { cursor.take($0) }
        }
        let indentation = cursor.indentation
        cursor.skipWhitespace()
        let isFenced = indentation < 4 && (cursor.rest.starts(with: "```".utf8) || cursor.rest.starts(with: "~~~".utf8))
        return prefix.adding(isFenced ? .optionalIndentation(indentation) : .indentation(4))
    }

    func markerEnd(of index: Int, depth: Int, includesCheckbox: Bool = true) -> Int {
        var cursor = self[index].readFirstLine(after: containerPrefix(of: index, depth: depth), depth: depth)
        if includesCheckbox, case .task(_, first: true)? = self[index].block.containers.prefix(depth).last { cursor.takeCheckbox() }
        return cursor.unit(at: cursor.position)
    }
}

extension RenderedBlock {
    func readMarker(after prefix: ContainerPrefix, depth: Int) -> (offset: Int, indentation: Int, width: Int) {
        var cursor = readFirstLine(after: prefix, depth: depth + 1, takingLastMarker: false)
        let marker = cursor.takeItemMarker()
        return (block.range.lowerBound + cursor.unit(at: marker.position), marker.indentation, marker.width)
    }

    fileprivate func readFirstLine(after prefix: ContainerPrefix, depth: Int, takingLastMarker: Bool = true) -> LineCursor {
        var lineCount = 0
        let bytes = [UInt8](source.utf8.prefix { byte in
            lineCount += byte == .lineFeed ? 1 : 0
            return lineCount <= depth
        })
        var cursor = LineCursor(bytes, 0..<(bytes.firstIndex(of: .lineFeed) ?? bytes.count))
        if block.range.lowerBound == 0 { cursor.skipByteOrderMark() }
        for (position, container) in block.containers.prefix(depth).enumerated() {
            if container.holdsMarker, cursor.isBlank, cursor.end < bytes.count {
                let start = cursor.end + 1
                cursor = LineCursor(bytes, start..<(bytes[start...].firstIndex(of: .lineFeed) ?? bytes.count))
                _ = prefix.steps.prefix(position).allSatisfy { cursor.take($0) }
            }
            if position == depth - 1, !takingLastMarker { return cursor }
            if container.holdsMarker { _ = cursor.takeItemMarker() } else { _ = cursor.take(prefix.steps[position]) }
            if case .task(_, first: true) = container, position < depth - 1 { cursor.takeCheckbox() }
        }
        return cursor
    }
}
