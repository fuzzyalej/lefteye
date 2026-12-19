struct SourceLines {
    struct Line {
        let start: Int
        let startIndex: String.Index
        let endIndex: String.Index
        let text: Substring
        let units: [UInt16]

        var end: Int { start + units.count }
        var parts: MarkdownLine { MarkdownLine(units) }

        func contains(_ offset: Int) -> Bool {
            start <= offset && offset <= end
        }
    }

    let source: String
    let count: Int
    let blocks: SourceBlocks

    init(_ source: String, blocks: SourceBlocks? = nil) {
        self.source = source
        count = source.utf16.count
        self.blocks = blocks ?? SourceBlocks(parsing: source)
    }

    func index(_ offset: Int) -> String.Index {
        let index = source.utf16.index(source.startIndex, offsetBy: min(max(offset, 0), count))
        guard index.samePosition(in: source.unicodeScalars) == nil, index > source.startIndex else { return index }
        return source.utf16.index(before: index)
    }

    func line(at offset: Int) -> Line {
        let utf8 = source.utf8
        var start = index(offset)
        while start > utf8.startIndex {
            let before = utf8.index(before: start)
            if utf8[before] == .lineFeed { break }
            start = before
        }
        return line(from: start, at: source.utf16.distance(from: source.startIndex, to: start))
    }

    func previous(_ line: Line) -> Line? {
        guard line.startIndex > source.startIndex else { return nil }
        return self.line(at: line.start - 1)
    }

    func next(_ line: Line) -> Line? {
        guard line.endIndex < source.endIndex else { return nil }
        return self.line(from: source.utf8.index(after: line.endIndex), at: line.end + 1)
    }

    func lines(from first: Int, through last: Int) -> [Line] {
        var lines = [line(at: first)]
        while lines[lines.count - 1].end < last, let next = next(lines[lines.count - 1]) { lines.append(next) }
        return lines
    }

    func text(_ range: Range<Int>) -> Substring {
        source[index(range.lowerBound)..<index(range.upperBound)]
    }

    private func line(from start: String.Index, at offset: Int) -> Line {
        let end = source.utf8[start...].firstIndex(of: .lineFeed) ?? source.endIndex
        let text = source[start..<end]
        return Line(start: offset, startIndex: start, endIndex: end, text: text, units: Array(text.utf16))
    }
}
