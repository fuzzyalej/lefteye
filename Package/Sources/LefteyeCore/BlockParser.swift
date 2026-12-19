import Markdown

public enum BlockParser {
    public static func parse(_ source: String, definitions: LinkDefinitions? = nil) -> [Block] {
        let builder = BlockBuilder(source)
        let result = withFlattenedDocument(parsing: builder.body) { document, isFlattened in
            var builder = builder
            return builder.build(from: document, isFlattened: isFlattened)
        }
        guard !result.possibleImages.isEmpty else { return result.blocks }
        let definitions = definitions ?? LinkDefinitions(blocks: result.blocks, in: source)
        return addingUnresolvedImages(result.possibleImages, to: result.blocks, in: source, definitions: definitions)
    }

    private static func addingUnresolvedImages(
        _ positions: [Int], to blocks: [Block], in source: String, definitions: LinkDefinitions
    ) -> [Block] {
        let jobs = positions.map { position in
            InlineBatch.Job(content: BlockLines(blocks[position], in: source).inlineContent(), isActive: false)
        }
        var blocks = blocks
        let projections = InlineBatch(jobs, definitions: definitions).project()
        for (position, (job, projection)) in zip(positions, zip(jobs, projections)) {
            let content = job.content
            guard let projection, projection.isImage(covering: content.source(0..<content.bytes.count)) else { continue }
            let block = blocks[position]
            blocks[position] = Block(kind: .image, containers: block.containers, range: block.range)
        }
        return blocks
    }
}

private struct OpenContainer {
    enum Kind {
        case quote(Callout?)
        case bullet, ordered(Int), task(done: Bool)
    }

    let kind: Kind
    let startLine: Int
    let contentStart: Int
    var isFirst = true

    var isQuote: Bool {
        if case .quote = kind { true } else { false }
    }

    var isTask: Bool {
        if case .task = kind { true } else { false }
    }

    var container: Block.Container {
        switch kind {
        case .quote(let callout?): .callout(callout)
        case .quote(nil): .quote
        case .bullet: .bullet(first: isFirst)
        case .ordered(let number): .ordered(number, first: isFirst)
        case .task(let done): .task(done: done, first: isFirst)
        }
    }
}

private struct Node {
    let markup: any Markup
    let itemNumber: Int?
    let start: SourceLocation?
    let end: SourceLocation?

    init(_ markup: any Markup, itemNumber: Int? = nil) {
        let range = markup.range
        self.markup = markup
        self.itemNumber = itemNumber
        self.start = range?.lowerBound
        self.end = range?.upperBound
    }

    static func children(of parent: any Markup) -> [Node] {
        var nodes: [Node] = []
        for child in parent.children {
            if let list = child as? OrderedList {
                for (index, item) in list.children.enumerated() {
                    nodes.append(Node(item, itemNumber: Int(list.startIndex) + index))
                }
            } else if child is UnorderedList {
                nodes.append(contentsOf: child.children.map { Node($0) })
            } else {
                nodes.append(Node(child))
            }
        }
        return nodes
    }
}

private struct BlockBuilder {
    let body: String

    private let index: LineIndex
    private let frontMatterEnd: Int?
    private var blocks: [Block] = []
    private var possibleImages: [Int] = []
    private var isFlattened = false
    private var path: [OpenContainer] = []
    private var markerLine: Int?

    private var firstLine: Int {
        frontMatterEnd.map { $0 + 1 } ?? 0
    }

    init(_ source: String) {
        index = LineIndex(source)
        frontMatterEnd = Self.frontMatterEnd(in: index)
        guard let frontMatterEnd else {
            body = source
            return
        }
        let isLast = frontMatterEnd + 1 == index.count
        let start = isLast ? index.bytes.count : index.byteRange(ofLine: frontMatterEnd + 1).lowerBound
        body = String(decoding: index.bytes[start...], as: UTF8.self)
    }

    mutating func build(from document: Document, isFlattened: Bool) -> (blocks: [Block], possibleImages: [Int]) {
        self.isFlattened = isFlattened
        if let frontMatterEnd { emit(.frontMatter, 0...frontMatterEnd) }
        let next = addChildren(of: document, from: firstLine, through: index.count - 1)
        fill(next, through: index.count - 1)
        return (blocks, possibleImages)
    }

    private static func frontMatterEnd(in index: LineIndex) -> Int? {
        func text(ofLine line: Int) -> ArraySlice<UInt8> { index.bytes[index.byteRange(ofLine: line)] }
        guard index.count > 1, text(ofLine: 0).elementsEqual("---".utf8) else { return nil }
        return (1..<index.count).first { line in
            let text = text(ofLine: line)
            return text.elementsEqual("---".utf8) || text.elementsEqual("...".utf8)
        }
    }

    private mutating func emit(_ kind: Block.Kind, _ lines: ClosedRange<Int>) {
        let first = markerLine ?? lines.lowerBound
        markerLine = nil
        let range = index.range(ofLine: first).lowerBound..<index.range(ofLine: lines.upperBound).upperBound
        if !range.isEmpty { blocks.append(Block(kind: kind, containers: path.map(\.container), range: range)) }
        for position in path.indices {
            path[position].isFirst = false
        }
    }
}

extension BlockBuilder {
    private mutating func addChildren(of parent: any Markup, from first: Int, through last: Int) -> Int {
        addNodes(Node.children(of: parent)[...], from: first, through: last)
    }

    private mutating func addNodes(_ nodes: ArraySlice<Node>, from first: Int, through last: Int) -> Int {
        let nodes = Array(nodes)
        let starts = nodes.indices.map { position in
            let following = position + 1 < nodes.count ? nodes[position + 1] : nil
            return startLine(of: nodes[position], before: following)
        }
        var next = first
        for (position, node) in nodes.enumerated() {
            guard next <= last, let reported = starts[position] ?? emptyHeading(from: next, through: last) else { break }
            let start = max(next, reported)
            let followingStart = position + 1 < nodes.count ? starts[position + 1] : nil
            let limit = max(start, min(last, (followingStart ?? last + 1) - 1))
            guard start <= last else { break }
            fill(next, through: start - 1)
            next = add(node, from: start, through: limit) + 1
        }
        return next
    }

    private func line(_ location: SourceLocation) -> Int {
        firstLine + location.line - 1
    }

    private func startLine(of node: Node, before following: Node?) -> Int? {
        if let table = node.markup as? Table, let end = node.end {
            return line(end) - table.body.childCount - 1
        }
        if node.start == nil, following?.markup is Table {
            return following?.start.map(line)
        }
        return node.start.map(line)
    }

    private func emptyHeading(from first: Int, through last: Int) -> Int? {
        (first...last).first { line in
            let content = content(ofLine: line)
            return hasNumberSigns(at: skipSpaces(from: content.lowerBound, to: content.upperBound), line: line)
        }
    }

    private mutating func add(_ node: Node, from start: Int, through limit: Int) -> Int {
        let end = max(start, min(limit, node.end.map(line) ?? limit))
        let bytes = index.byteRange(ofLine: start)
        let contentStart = min(bytes.upperBound, bytes.lowerBound + (node.start?.column ?? 1) - 1)
        switch node.markup {
        case is Paragraph where node.start == nil:
            emit(.paragraph, start...end)
            return end
        case let paragraph as Paragraph:
            let startsAtCheckbox = (node.start.map(line) ?? start) < start
            let first = startsAtCheckbox ? start : addDefinitions(from: start, at: contentStart, through: end)
            let holdsOnlyAnImage = paragraph.childCount == 1 && paragraph.child(at: 0) is Image
            let textStart = first == start ? contentStart : content(ofLine: first).lowerBound
            if !holdsOnlyAnImage, !startsAtCheckbox, mayBeImageReference(from: textStart, through: end) {
                possibleImages.append(blocks.count)
            }
            emit(holdsOnlyAnImage ? .image : .paragraph, first...end)
            return end
        case let heading as Heading:
            let followsCheckbox = path.last.map { $0.isTask && $0.startLine == start } ?? false
            let isSingleLine = node.start == nil || (!followsCheckbox && hasNumberSigns(at: contentStart, line: start))
            let end = isSingleLine ? start : underline(after: start, through: end)
            let first = addDefinitions(from: start, at: contentStart, through: max(start, end - 1))
            emit(.heading(heading.level), first...end)
            return end
        case is ThematicBreak:
            emit(.rule, start...start)
            return start
        case let html as HTMLBlock:
            let end = max(start, min(limit, start + lineCount(html.rawHTML) - 1))
            emit(.html, start...end)
            return end
        case let code as CodeBlock:
            let isIndented = isIndented(code, at: contentStart, line: start)
            let end = isIndented ? max(start, min(limit, start + lineCount(code.code) - 1)) : end
            let language = code.language?.split(whereSeparator: \.isWhitespace).first.map(String.init)
            emit(.code(language: language), start...end)
            return end
        case is Table:
            emit(.table, start...end)
            return end
        case is BlockQuote:
            return addQuote(node, from: start, at: contentStart, through: end)
        case is ListItem:
            return addItem(node, from: start, at: contentStart, through: end)
        default:
            return start - 1
        }
    }

    private mutating func addQuote(_ node: Node, from start: Int, at marker: Int, through end: Int) -> Int {
        let line = index.byteRange(ofLine: start)
        var contentStart = min(marker + 1, line.upperBound)
        if contentStart < line.upperBound, index.bytes[contentStart].isSpaceOrTab { contentStart += 1 }
        let startsWithCode = node.markup.child(at: 0) is CodeBlock
        let callout = startsWithCode ? nil : callout(in: index.bytes[contentStart..<line.upperBound])
        path.append(OpenContainer(kind: .quote(callout), startLine: start, contentStart: contentStart))
        let next = addChildren(of: node.markup, from: start, through: end)
        fill(next, through: end)
        path.removeLast()
        return end
    }

    private mutating func addItem(_ node: Node, from start: Int, at marker: Int, through end: Int) -> Int {
        let line = index.byteRange(ofLine: start)
        var contentStart = min(marker, line.upperBound)
        while contentStart < line.upperBound, isDigit(index.bytes[contentStart]) { contentStart += 1 }
        contentStart = min(contentStart + 1, line.upperBound)
        var kind = node.itemNumber.map(OpenContainer.Kind.ordered) ?? .bullet
        if let checkbox = checkbox(in: contentStart..<line.upperBound) {
            kind = .task(done: checkbox.done)
            contentStart = checkbox.end
        }
        path.append(OpenContainer(kind: kind, startLine: start, contentStart: contentStart))
        var next = start
        if isBlank(contentStart..<line.upperBound) {
            markerLine = markerLine ?? start
            next = start + 1
        }
        var nodes = Node.children(of: node.markup)[...]
        if next > start, holdsOnlyACheckbox(nodes, onLine: start) {
            emit(.paragraph, start...start)
            nodes.removeFirst()
        }
        next = addNodes(nodes, from: next, through: end)
        var last = end
        while last >= next, isBlank(content(ofLine: last)) { last -= 1 }
        fill(next, through: last)
        if markerLine != nil { emit(.paragraph, start...start) }
        path.removeLast()
        return max(start, next - 1, last)
    }

    private mutating func fill(_ first: Int, through last: Int) {
        var definitionsStart: Int?
        for line in first..<max(first, last + 1) {
            let content = content(ofLine: line)
            if !isBlank(content) {
                definitionsStart = definitionsStart ?? line
                continue
            }
            if let start = definitionsStart { emit(.linkDefinitions, start...(line - 1)) }
            definitionsStart = nil
            let prefix = index.bytes[index.byteRange(ofLine: line).lowerBound..<content.lowerBound]
            if prefix.contains(UInt8(ascii: ">")) { emit(.paragraph, line...line) }
        }
        if let start = definitionsStart { emit(.linkDefinitions, start...last) }
    }

    private mutating func addDefinitions(from start: Int, at contentStart: Int, through end: Int) -> Int {
        let opening = index.bytes[contentStart..<index.byteRange(ofLine: start).upperBound]
        guard start < end, opening.starts(with: "[".utf8) || opening.starts(with: "^[".utf8) else { return start }
        var text = Array(opening)
        text.append(.lineFeed)
        for line in (start + 1)...end {
            text.append(contentsOf: index.bytes[content(ofLine: line)])
            text.append(.lineFeed)
        }
        var scanner = LinkScanner(text)
        let first = min(end, start + scanner.countDefinitionLines())
        if first > start { emit(.linkDefinitions, start...(first - 1)) }
        return first
    }
}

extension BlockBuilder {
    private func content(ofLine line: Int) -> Range<Int> {
        let end = index.byteRange(ofLine: line).upperBound
        if let innermost = path.last, innermost.startLine == line {
            return innermost.contentStart..<end
        }
        var start = skipSpaces(from: index.byteRange(ofLine: line).lowerBound, to: end)
        for container in path where container.isQuote {
            guard start < end, index.bytes[start] == UInt8(ascii: ">") else { break }
            start = skipSpaces(from: start + 1, to: end)
        }
        return start..<end
    }

    private func holdsOnlyACheckbox(_ nodes: ArraySlice<Node>, onLine line: Int) -> Bool {
        guard let path = path.last, path.isTask, let first = nodes.first, first.markup is Paragraph else { return false }
        if let end = first.end { return self.line(end) == line }
        return nodes.dropFirst().first.flatMap { startLine(of: $0, before: nil) } == line + 1
    }

    private func mayBeImageReference(from start: Int, through line: Int) -> Bool {
        let end = index.byteRange(ofLine: line).upperBound
        guard start < end, index.bytes[start..<end].starts(with: "![".utf8) else { return false }
        return index.bytes[start..<end].last { !$0.isWhitespace } == UInt8(ascii: "]")
    }

    private func skipSpaces(from start: Int, to end: Int) -> Int {
        index.bytes[start..<end].firstIndex { !$0.isSpaceOrTab } ?? end
    }

    private func isBlank(_ range: Range<Int>) -> Bool {
        index.bytes[range].allSatisfy(\.isSpaceOrTab)
    }

    private func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private func lineCount(_ literal: String) -> Int {
        literal.utf8.count { $0 == .lineFeed }
    }

    private func callout(in content: ArraySlice<UInt8>) -> Callout? {
        let start = content.firstIndex { !$0.isSpaceOrTab } ?? content.endIndex
        let end = content.lastIndex { !$0.isSpaceOrTab } ?? start
        let marker = content[start..<end]
        guard marker.starts(with: "[!".utf8), content[end] == UInt8(ascii: "]") else { return nil }
        return Callout(rawValue: String(decoding: marker.dropFirst(2), as: UTF8.self).lowercased())
    }

    private func checkbox(in content: Range<Int>) -> (done: Bool, end: Int)? {
        let start = skipSpaces(from: content.lowerBound, to: content.upperBound)
        let box = index.bytes[start..<content.upperBound].prefix(4)
        guard (1...4).contains(start - content.lowerBound), box.count >= 3,
            box[start] == UInt8(ascii: "["), box[start + 2] == UInt8(ascii: "]"),
            box.dropFirst(3).allSatisfy(\.isSpaceOrTab)
        else { return nil }
        switch box[start + 1] {
        case UInt8(ascii: " "): return (false, start + 3)
        case UInt8(ascii: "x"), UInt8(ascii: "X"): return (true, start + 3)
        default: return nil
        }
    }

    private func hasNumberSigns(at start: Int, line: Int) -> Bool {
        let text = index.bytes[start..<index.byteRange(ofLine: line).upperBound]
        let rest = text.drop { $0 == UInt8(ascii: "#") }
        return (1...6).contains(text.count - rest.count) && (rest.first?.isSpaceOrTab ?? true)
    }

    private func underline(after start: Int, through end: Int) -> Int {
        guard end > start else { return end }
        let text = index.bytes[content(ofLine: end)]
        let rest = text.drop { $0 == text.first }
        let isUnderline = [UInt8(ascii: "="), UInt8(ascii: "-")].contains(text.first) && rest.allSatisfy(\.isSpaceOrTab)
        return isUnderline ? end : end - 1
    }

    private func isIndented(_ code: CodeBlock, at start: Int, line: Int) -> Bool {
        let text = index.bytes[start..<index.byteRange(ofLine: line).upperBound]
        guard text.first == UInt8(ascii: "`") || text.first == UInt8(ascii: "~") else { return true }
        let firstLine = code.code.utf8.prefix { $0 != .lineFeed }
        guard code.language == nil else { return false }
        guard isFlattened else { return firstLine.elementsEqual(text) }
        let isBackslash = { $0 == UInt8(ascii: "\\") }
        return firstLine.filter { !isBackslash($0) }.elementsEqual(text.filter { !isBackslash($0) })
    }
}
