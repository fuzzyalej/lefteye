public enum EditCommands {
    public typealias Result = (edit: SourceEdit, selection: Range<Int>)

    public static func newline(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        newline(SourceLines(source, blocks: blocks), selection: selection)
    }

    private static func newline(_ lines: SourceLines, selection: Range<Int>) -> Result? {
        let line = lines.line(at: selection.lowerBound)
        guard line.contains(selection.upperBound) else { return nil }
        let parts = line.parts
        let start = selection.lowerBound - line.start
        if let block = lines.verbatimBlock(of: line) {
            return replacing(selection, with: [.newline] + verbatimPrefix(of: line, parts, in: block, upTo: start))
        }
        if parts.item != nil {
            guard parts.isContentBlank else {
                let lower = max(selection.lowerBound, line.start + parts.contentStart)
                let upper = max(selection.upperBound, lower)
                return replacing(lower..<upper, with: [.newline] + Array(parts.units[..<parts.indentEnd]) + parts.nextMarker)
            }
            if ListIndent.parent(of: line, in: lines) != nil, let outdented = ListIndent(lines, selection: line.end..<line.end).outdented() {
                return outdented
            }
            return replacing(line.start..<line.end, with: parts.blankQuotePrefix + [.newline] + parts.quotePrefix)
        }
        if parts.quoteDepth > 0 {
            guard parts.isBlank else { return replacing(selection, with: [.newline] + Array(parts.units[..<min(parts.indentEnd, start)])) }
            let outer = parts.outerQuotePrefix
            let blank = Array(outer.reversed().drop(while: MarkdownLine.isSpace).reversed())
            return replacing(line.start..<line.end, with: blank + [.newline] + outer)
        }
        if parts.isBlank { return replacing(selection, with: [.newline] + Array(parts.units[..<min(parts.indentEnd, start)])) }
        let leading = Array(parts.units[..<min(parts.indentEnd, start)])
        let blank = Array(leading.reversed().drop(while: MarkdownLine.isSpace).reversed())
        return replacing(selection, with: [.newline] + blank + [.newline] + leading)
    }

    public static func lineBreak(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        let lines = SourceLines(source, blocks: blocks)
        let line = lines.line(at: selection.lowerBound)
        guard line.contains(selection.upperBound) else { return nil }
        let parts = line.parts
        if lines.isVerbatim(line) || parts.headingEnd != nil { return newline(lines, selection: selection) }
        let continuation = parts.item == nil
            ? Array(parts.units[..<parts.indentEnd]) : parts.quotePrefix + MarkdownLine.spaces(parts.contentColumn)
        return replacing(selection, with: [.backslash, .newline] + continuation)
    }

    public static func deleteBackward(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        guard selection.isEmpty else { return nil }
        let lines = SourceLines(source, blocks: blocks)
        let line = lines.line(at: selection.lowerBound)
        let parts = line.parts
        let caret = selection.lowerBound - line.start
        guard !lines.isVerbatim(line) else { return nil }
        if parts.headingEnd != nil {
            guard caret == parts.contentStart else { return nil }
            return replacing((line.start + parts.indentEnd)..<(line.start + caret), with: [])
        }
        if let item = parts.item {
            guard caret == parts.contentStart else { return nil }
            return parts.isContentBlank ? removingLine(line, in: lines) : removingMarker(item, of: line, in: lines)
        }
        guard caret == parts.indentEnd, !parts.isBlank, let underline = lines.next(line), underline.parts.isSetextUnderline,
            underline.parts.quoteDepth == parts.quoteDepth, lines.previous(line).map(\.parts.isBlank) ?? true
        else { return nil }
        return (SourceEdit(range: line.end..<underline.end, replacement: ""), selection)
    }

    public static func toggleTask(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        let lines = SourceLines(source, blocks: blocks)
        let selected = lines.lines(from: selection.lowerBound, through: selection.upperBound)
        let items = selected.compactMap { line in
            lines.isVerbatim(line) ? nil : line.parts.item.map { (line, $0) }
        }
        guard !items.isEmpty else { return nil }
        let boxed = items.filter { $0.1.checkbox != nil }
        var edits = SourceEdits()
        if boxed.isEmpty {
            for (line, item) in items {
                let position = line.start + item.textStart
                edits.add(position..<position, Array((item.spacing == 0 ? " [ ] " : "[ ] ").utf16))
            }
        } else {
            let marksDone = boxed.contains { !$0.1.isDone }
            for (line, item) in boxed {
                guard let box = item.checkbox, item.isDone != marksDone else { continue }
                edits.add(line.start + box + 1..<line.start + box + 2, [UInt16(UInt8(ascii: marksDone ? "x" : " "))])
            }
        }
        return edits.result(in: lines, selection: selection)
    }

    public static func isInListItem(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Bool {
        let lines = SourceLines(source, blocks: blocks)
        let line = lines.line(at: selection.lowerBound)
        return line.parts.item != nil && !lines.isVerbatim(line)
    }

    public static func indent(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        ListIndent(SourceLines(source, blocks: blocks), selection: selection).indented()
    }

    public static func outdent(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        ListIndent(SourceLines(source, blocks: blocks), selection: selection).outdented()
    }

    static func replacing(_ range: Range<Int>, with units: [UInt16]) -> Result {
        let end = range.lowerBound + units.count
        return (SourceEdit(range: range, replacement: String(decoding: units, as: UTF16.self)), end..<end)
    }

    private static func verbatimPrefix(of line: SourceLines.Line, _ parts: MarkdownLine, in block: Block, upTo offset: Int) -> [UInt16] {
        if parts.item != nil, line.start == block.range.lowerBound {
            return parts.quotePrefix + MarkdownLine.spaces(parts.contentColumn)
        }
        let quotes = block.containers.filter { container in
            switch container {
            case .quote, .callout: true
            default: false
            }
        }.count
        var seen = 0
        let prefix = parts.leadingSpace.prefix { unit in
            if unit == UInt16(UInt8(ascii: ">")) { seen += 1 }
            return seen <= quotes
        }
        return Array(prefix.prefix(offset))
    }

    private static func removingLine(_ line: SourceLines.Line, in lines: SourceLines) -> Result {
        if let previous = lines.previous(line) { return replacing(previous.end..<line.end, with: []) }
        if let next = lines.next(line) { return replacing(line.start..<next.start, with: []) }
        return replacing(line.start..<line.end, with: [])
    }

    private static func removingMarker(_ item: MarkdownLine.Item, of line: SourceLines.Line, in lines: SourceLines) -> Result {
        let parts = line.parts
        let blankLine = parts.blankQuotePrefix
        let above = lines.previous(line).map { !$0.parts.isBlank } ?? false
        let below = lines.next(line).map { next in
            next.parts.item != nil && next.parts.quoteDepth == parts.quoteDepth && next.parts.indentColumns <= parts.indentColumns
        } ?? false
        let head = (above ? blankLine + [.newline] : []) + Array(parts.units[..<item.start])
        let units = head + Array(parts.units[parts.contentStart...]) + (below ? [.newline] + blankLine : [])
        let caret = line.start + head.count
        return (SourceEdit(range: line.start..<line.end, replacement: String(decoding: units, as: UTF16.self)), caret..<caret)
    }
}
