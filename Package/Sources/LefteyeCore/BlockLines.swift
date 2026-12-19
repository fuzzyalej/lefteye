struct BlockLines: Sendable {
    struct ContentLine {
        let number: Int
        var bytes: Range<Int>
    }

    private struct Line {
        let number: Int
        let cursor: LineCursor
        let hasPrefix: Bool
    }

    let block: Block
    let text: String
    private let index: LineIndex
    private var lines: [Line] = []
    private var hasCalloutMarker = false

    init(_ block: Block, in source: String) {
        let count = source.utf16.count
        let start = source.utf16.index(source.startIndex, offsetBy: min(max(block.range.lowerBound, 0), count))
        let end = source.utf16.index(source.startIndex, offsetBy: min(max(block.range.upperBound, 0), count))
        self.block = block
        text = String(source[start..<end])
        index = LineIndex(text, countsLastEmptyLine: true)
        let preceding = PrecedingLines(of: source, before: start)
        var reader = PrefixReader(block.containers)
        if index.count > 0, block.kind.keepsIndentation {
            var cursor = LineCursor(index.bytes, index.byteRange(ofLine: 0))
            var firstLineReader = reader
            let base = firstLineReader.read(&cursor).base
            let indentation = cursor.column + cursor.indentation - base
            reader.findEnclosingItem(in: preceding, indentation: indentation, isCode: block.kind == .code(language: nil))
        }
        for number in 0..<index.count {
            var cursor = LineCursor(index.bytes, index.byteRange(ofLine: number))
            if number == 0, start == source.startIndex { cursor.skipByteOrderMark() }
            let hasPrefix = reader.read(&cursor).exists
            if lines.isEmpty, cursor.isBlank { continue }
            lines.append(Line(number: number, cursor: cursor, hasPrefix: hasPrefix))
        }
        hasCalloutMarker = startsWithCalloutMarker(after: preceding)
    }

    private func startsWithCalloutMarker(after preceding: PrecedingLines) -> Bool {
        guard case .callout(let callout)? = block.containers.last, let first = lines.first?.cursor.rest else { return false }
        let marker = String(decoding: first, as: UTF8.self).lowercased().split(whereSeparator: \.isWhitespace)
        guard marker == ["[!\(callout.rawValue)]"] else { return false }
        guard !block.containers.contains(where: \.isFirst), let previous = preceding.first(where: { _ in true }) else { return true }
        var cursor = LineCursor(previous, previous.indices)
        var reader = PrefixReader(block.containers)
        return !reader.read(&cursor).isComplete
    }
}

extension BlockLines {
    var newlines: [Range<Int>] {
        (1..<max(1, index.count)).map(newline(beforeLine:))
    }

    var contentRange: Range<Int> {
        guard var cursor = lines.first?.cursor, let number = lines.first?.number else { return 0..<text.utf16.count }
        cursor.skipWhitespace()
        return offset(cursor.position, line: number)..<text.utf16.count
    }

    var emptyContentOffset: Int {
        switch block.kind {
        case .code where lines.count > 1: offset(lines[1].cursor.position, line: lines[1].number)
        case .heading, .paragraph: textLines().first.map { source(of: $0).lowerBound } ?? text.utf16.count
        default: text.utf16.count
        }
    }

    func newline(beforeLine number: Int) -> Range<Int> {
        index.range(ofLine: number - 1).upperBound..<index.range(ofLine: number).lowerBound
    }

    func source(of line: ContentLine) -> Range<Int> {
        offset(line.bytes.lowerBound, line: line.number)..<offset(line.bytes.upperBound, line: line.number)
    }

    func bytes(of line: ContentLine) -> ArraySlice<UInt8> {
        let bytes = index.bytes[line.bytes]
        guard bytes.contains(0) else { return bytes }
        return Array(String(decoding: bytes, as: UTF8.self).replacing("\0", with: "\u{FFFD}").utf8)[...]
    }

    func inlineContent() -> InlineContent {
        var content = InlineContent()
        for (position, line) in textLines().enumerated() {
            if position > 0 { content.appendNewline(newline(beforeLine: line.number)) }
            content.append(index.bytes[line.bytes], at: offset(line.bytes.lowerBound, line: line.number))
        }
        content.trimEnd()
        return content
    }

    func flowingNewlines() -> [Range<Int>] {
        let prefixed = Set(lines.filter(\.hasPrefix).map(\.number))
        return textLines().dropFirst().filter { !prefixed.contains($0.number) }.map { newline(beforeLine: $0.number) }
    }

    func prefixes(of content: [ContentLine]) -> [Int: PositionMap.LinePrefix] {
        var prefixes: [Int: PositionMap.LinePrefix] = [:]
        for line in content {
            let start = index.byteRange(ofLine: line.number).lowerBound
            let range = index.range(ofLine: line.number).lowerBound..<source(of: line).lowerBound
            let width = LineCursor.width(of: index.bytes[start..<line.bytes.lowerBound])
            prefixes[line.number] = PositionMap.LinePrefix(source: range, width: width)
        }
        return prefixes
    }

    func holdsMarker(_ line: ContentLine) -> Bool {
        line.number == lines.first?.number
    }

    func rawLines() -> [ContentLine] {
        lines.map { ContentLine(number: $0.number, bytes: $0.cursor.position..<$0.cursor.end) }
    }

    func frontMatterLines() -> [ContentLine] {
        rawLines().dropFirst().dropLast()
    }

    func codeLines() -> [ContentLine] {
        guard let first = lines.first else { return [] }
        let fence = fence(at: first.cursor)
        var content = lines[...]
        if let fence {
            content = content.dropFirst()
            if let last = content.last, closes(fence, last.cursor) { content = content.dropLast() }
        }
        let indentation = fence == nil ? 4 : first.cursor.indentation
        return content.map { line in
            var cursor = line.cursor
            cursor.skipWhitespace(toColumn: cursor.column + indentation)
            return ContentLine(number: line.number, bytes: cursor.position..<cursor.end)
        }
    }

    private func offset(_ byte: Int, line: Int) -> Int {
        index.offset(line: line + 1, column: byte - index.byteRange(ofLine: line).lowerBound + 1)
    }

    private func textLines() -> [ContentLine] {
        var content = lines.compactMap { line -> ContentLine? in
            var cursor = line.cursor
            cursor.skipWhitespace()
            return cursor.rest.isEmpty ? nil : ContentLine(number: line.number, bytes: cursor.position..<cursor.end)
        }
        if case .heading = block.kind {
            let isSetext = content.count > 1 || content.first.map { index.bytes[$0.bytes].first != UInt8(ascii: "#") } ?? false
            if isSetext { content.removeLast() } else { content = content.map(withoutNumberSigns) }
        }
        return hasCalloutMarker ? Array(content.dropFirst()) : content
    }

    private func withoutNumberSigns(_ line: ContentLine) -> ContentLine {
        let text = index.bytes[line.bytes]
        let afterSigns = text.drop { $0 == UInt8(ascii: "#") }
        guard afterSigns.startIndex > text.startIndex else { return line }
        let start = afterSigns.firstIndex { !$0.isSpaceOrTab } ?? text.endIndex
        var content = index.bytes[start..<text.endIndex]
        let trimmed = content[..<((content.lastIndex { !$0.isWhitespace } ?? start - 1) + 1)]
        let beforeSigns = trimmed[..<((trimmed.lastIndex { $0 != UInt8(ascii: "#") } ?? start - 1) + 1)]
        if beforeSigns.isEmpty || beforeSigns.last?.isSpaceOrTab == true { content = beforeSigns }
        return ContentLine(number: line.number, bytes: content.startIndex..<content.endIndex)
    }

    private func fence(at cursor: LineCursor) -> ArraySlice<UInt8>? {
        guard cursor.indentation < 4 else { return nil }
        var cursor = cursor
        cursor.skipWhitespace()
        guard let character = cursor.current, [UInt8(ascii: "`"), UInt8(ascii: "~")].contains(character) else { return nil }
        let fence = cursor.rest.prefix { $0 == character }
        return fence.count >= 3 ? fence : nil
    }

    private func closes(_ opening: ArraySlice<UInt8>, _ cursor: LineCursor) -> Bool {
        guard let closing = fence(at: cursor), closing.first == opening.first, closing.count >= opening.count else { return false }
        return index.bytes[closing.endIndex..<cursor.end].allSatisfy(\.isSpaceOrTab)
    }
}

private struct PrecedingLines: Sequence, IteratorProtocol {
    private let bytes: String.UTF8View
    private var end: String.Index

    init(of source: String, before end: String.Index) {
        bytes = source.utf8
        self.end = end
    }

    mutating func next() -> [UInt8]? {
        guard end > bytes.startIndex else { return nil }
        var stop = bytes.index(before: end)
        if bytes[stop] == .lineFeed, stop > bytes.startIndex, bytes[bytes.index(before: stop)] == .carriageReturn {
            stop = bytes.index(before: stop)
        }
        end = stop
        while end > bytes.startIndex {
            let previous = bytes.index(before: end)
            if bytes[previous] == .lineFeed || bytes[previous] == .carriageReturn { break }
            end = previous
        }
        return Array(bytes[end..<stop])
    }
}

private struct PrefixReader {
    struct Prefix {
        var base = 0
        var exists = false
        var isComplete = true
    }

    private static let maximumLookback = 1000

    private let containers: [Block.Container]
    private var widths: [Int?]

    init(_ containers: [Block.Container]) {
        self.containers = containers
        widths = containers.map { _ in nil }
    }

    mutating func read(_ cursor: inout LineCursor, skippingMarkers: Bool = false) -> Prefix {
        var prefix = Prefix()
        var isIndentationKnown = !skippingMarkers
        for (position, container) in containers.enumerated() {
            var next = cursor
            next.skipWhitespace()
            if container.isQuote {
                let isTooDeep = isIndentationKnown && cursor.indentation > 3
                guard next.current == UInt8(ascii: ">"), !isTooDeep else {
                    prefix.isComplete = false
                    return prefix
                }
                if position > 0, !containers[position - 1].isQuote, widths[position - 1] == nil {
                    widths[position - 1] = next.column - prefix.base
                }
                next.advance()
                next.skipWhitespace(toColumn: next.column + 1)
                cursor = next
                prefix.base = cursor.column
                prefix.exists = true
                isIndentationKnown = !skippingMarkers
            } else if skippingMarkers {
                if next.takeMarker() != nil { cursor = next }
            } else if container.isFirst, widths[position] == nil {
                guard next.takeMarker() != nil else {
                    prefix.isComplete = false
                    return prefix
                }
                widths[position] = next.skipMarkerPadding() - prefix.base
                if container.isTask { next.skipCheckbox() }
                cursor = next
                prefix.exists = true
            } else {
                prefix.exists = prefix.exists || cursor.current?.isSpaceOrTab == true
                isIndentationKnown = widths[position] != nil
                if let width = widths[position] {
                    cursor.skipWhitespace(toColumn: prefix.base + width)
                }
            }
        }
        return prefix
    }

    mutating func findEnclosingItem(in preceding: PrecedingLines, indentation: Int, isCode: Bool) {
        guard let item = containers.last, !item.isQuote, !item.isFirst else { return }
        let outerCount = (containers.lastIndex(where: \.isQuote) ?? -1) + 1
        var outer = PrefixReader(Array(containers[..<outerCount]))
        widths[containers.count - 1] = isCode && indentation >= 4 ? indentation - 4 : indentation
        for line in preceding.prefix(Self.maximumLookback) {
            var cursor = LineCursor(line, line.indices)
            guard outer.read(&cursor, skippingMarkers: true).isComplete else { return }
            let base = cursor.column
            var width: Int?
            while true {
                cursor.skipWhitespace()
                guard let isOrdered = cursor.takeMarker() else { break }
                let contentColumn = cursor.skipMarkerPadding() - base
                guard contentColumn <= indentation else { break }
                if item.canHaveMarker(isOrdered: isOrdered) { width = contentColumn }
            }
            if let width {
                widths[containers.count - 1] = width
                return
            }
        }
    }
}

extension LineCursor {
    fileprivate mutating func takeMarker() -> Bool? {
        let digits = rest.prefix(while: \.isASCIIDigit)
        let delimiter = rest.dropFirst(digits.count).first
        let delimiters = digits.isEmpty ? "-+*" : ".)"
        guard digits.count < 10, let delimiter, delimiters.utf8.contains(delimiter),
            rest.dropFirst(digits.count + 1).first?.isSpaceOrTab != false
        else { return nil }
        advance(digits.count + 1)
        return !digits.isEmpty
    }

    fileprivate mutating func skipMarkerPadding() -> Int {
        let padding = isBlank || indentation > 4 ? 1 : indentation
        let target = column + padding
        skipWhitespace(toColumn: target)
        return target
    }

    fileprivate mutating func skipCheckbox() {
        var next = self
        next.skipWhitespace()
        guard next.rest.count >= 3, next.rest.first == UInt8(ascii: "["), next.rest.dropFirst(2).first == UInt8(ascii: "]") else { return }
        next.advance(3)
        self = next
    }
}

extension Block.Kind {
    fileprivate var keepsIndentation: Bool {
        switch self {
        case .code, .html, .linkDefinitions, .table: true
        default: false
        }
    }
}

extension Block.Container {
    fileprivate var isQuote: Bool {
        switch self {
        case .quote, .callout: true
        default: false
        }
    }

    fileprivate var isTask: Bool {
        if case .task = self { true } else { false }
    }

    fileprivate var isFirst: Bool {
        switch self {
        case .bullet(let first), .ordered(_, let first), .task(_, let first): first
        case .quote, .callout: false
        }
    }

    fileprivate func canHaveMarker(isOrdered: Bool) -> Bool {
        switch self {
        case .bullet: !isOrdered
        case .ordered: isOrdered
        default: true
        }
    }
}
