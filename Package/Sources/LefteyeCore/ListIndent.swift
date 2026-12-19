struct ListIndent {
    typealias Line = SourceLines.Line

    let lines: SourceLines
    let selection: Range<Int>

    init(_ lines: SourceLines, selection: Range<Int>) {
        self.lines = lines
        self.selection = selection
    }

    func indented() -> EditCommands.Result? {
        guard let (anchor, region) = region(), let sibling = Self.sibling(of: anchor, in: lines) else { return nil }
        let delta = sibling.parts.contentColumn - anchor.parts.indentColumns
        guard delta > 0 else { return nil }
        return shifted(region, by: delta, depth: anchor.parts.quoteDepth)
    }

    func outdented() -> EditCommands.Result? {
        guard let (anchor, region) = region() else { return nil }
        let column = anchor.parts.indentColumns
        let target = Self.parent(of: anchor, in: lines)?.parts.indentColumns ?? 0
        guard column > target else { return nil }
        return shifted(region, by: target - column, depth: anchor.parts.quoteDepth)
    }

    static func sibling(of line: Line, in lines: SourceLines) -> Line? {
        let parts = line.parts
        return nearest(above: line, in: lines) { other in
            if other.indentColumns > parts.indentColumns { return nil }
            return other.indentColumns == parts.indentColumns && other.item != nil
        }
    }

    static func parent(of line: Line, in lines: SourceLines) -> Line? {
        let parts = line.parts
        return nearest(above: line, in: lines) { other in
            other.indentColumns >= parts.indentColumns ? nil : other.item != nil
        }
    }

    private static func nearest(above line: Line, in lines: SourceLines, _ decide: (MarkdownLine) -> Bool?) -> Line? {
        let depth = line.parts.quoteDepth
        var candidate = lines.previous(line)
        while let current = candidate {
            candidate = lines.previous(current)
            let parts = current.parts
            if parts.isBlank { continue }
            guard parts.quoteDepth == depth else { return nil }
            guard let isFound = decide(parts) else { continue }
            return isFound ? current : nil
        }
        return nil
    }

    private func region() -> (anchor: Line, lines: [Line])? {
        let selected = lines.lines(from: selection.lowerBound, through: selection.upperBound)
        guard let first = selected.indices.first(where: { !lines.isVerbatim(selected[$0]) && selected[$0].parts.item != nil }) else { return nil }
        let last = selected[selected.count - 1]
        var region = Array(selected[first...])
        var blank: [Line] = []
        var candidate = lines.next(last)
        while let line = candidate {
            candidate = lines.next(line)
            let parts = line.parts
            if parts.isBlank {
                blank.append(line)
                continue
            }
            guard parts.quoteDepth == last.parts.quoteDepth, parts.indentColumns > last.parts.indentColumns else { break }
            region += blank + [line]
            blank = []
        }
        return (selected[first], region)
    }

    private func shifted(_ region: [Line], by delta: Int, depth: Int) -> EditCommands.Result? {
        var edits = SourceEdits()
        for line in region {
            let parts = line.parts
            guard !parts.isBlank, parts.quoteDepth == depth else { continue }
            let indentation = MarkdownLine.spaces(parts.indentColumns + delta)
            guard Array(parts.units[parts.quoteEnd..<parts.indentEnd]) != indentation else { continue }
            edits.add((line.start + parts.quoteEnd)..<(line.start + parts.indentEnd), indentation)
        }
        return edits.result(in: lines, selection: selection)
    }
}
