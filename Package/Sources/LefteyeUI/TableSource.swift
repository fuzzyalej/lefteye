import LefteyeCore

struct TableSource {
    enum Alignment {
        case start, left, center, right
    }

    struct Cell {
        let text: String
        fileprivate let start: Int
        fileprivate let droppedBackslashes: [Int]

        fileprivate func rawOffset(_ offset: Int) -> Int {
            start + offset + droppedBackslashes.count { $0 < offset }
        }
    }

    struct Row {
        let cells: [Cell]
        fileprivate let end: Int
    }

    let alignments: [Alignment]
    let header: Row
    let rows: [Row]
    private let raw: RenderedBlock

    init(_ block: RenderedBlock) {
        let range = 0..<block.source.utf16.count
        let lines = Block(kind: .html, containers: block.block.containers, range: range)
        raw = BlockRenderer.render(lines, in: block.source, active: false)
        let units = Array(raw.text.utf16)
        var start = 0
        var ranges: [Range<Int>] = []
        while start <= units.count {
            let end = units[start...].firstIndex(of: .newline) ?? units.count
            ranges.append(start..<end)
            start = end + 1
        }
        header = Self.row(units, ranges[0], columnCount: .max)
        alignments = ranges.count > 1 ? Self.row(units, ranges[1], columnCount: .max).cells.map { Alignment($0.text) } : []
        let columnCount = header.cells.count
        rows = ranges.dropFirst(2).map { Self.row(units, $0, columnCount: columnCount) }
    }

    func alignment(ofColumn column: Int) -> Alignment {
        alignments.indices.contains(column) ? alignments[column] : .start
    }

    func sourceOffset(of offset: Int, in cell: Cell) -> Int {
        raw.map.source(forDisplay: cell.rawOffset(offset))
    }

    func sourceOffset(ofEndOf row: Row) -> Int {
        raw.map.source(forDisplay: row.end)
    }

    private static func row(_ units: [UInt16], _ line: Range<Int>, columnCount: Int) -> Row {
        var cells: [Cell] = []
        var lineEnd = line.upperBound
        while lineEnd > line.lowerBound, units[lineEnd - 1].isSpace { lineEnd -= 1 }
        var position = line.lowerBound
        while position < lineEnd, units[position].isSpace { position += 1 }
        if position < lineEnd, units[position] == .pipe { position += 1 }
        while position < lineEnd, cells.count < columnCount {
            var end = position
            while end < lineEnd, units[end] != .pipe || (end > position && units[end - 1] == .backslash) { end += 1 }
            cells.append(cell(units, position..<end))
            position = end + 1
        }
        return Row(cells: cells, end: lineEnd)
    }

    private static func cell(_ units: [UInt16], _ range: Range<Int>) -> Cell {
        guard let first = range.first(where: { !units[$0].isSpace }), let last = range.last(where: { !units[$0].isSpace }) else {
            return Cell(text: "", start: range.isEmpty ? range.lowerBound : range.lowerBound + 1, droppedBackslashes: [])
        }
        var text: [UInt16] = []
        var dropped: [Int] = []
        for position in first...last {
            if units[position] == .backslash, position < last, units[position + 1] == .pipe {
                dropped.append(text.count)
            } else {
                text.append(units[position])
            }
        }
        return Cell(text: String(decoding: text, as: UTF16.self), start: first, droppedBackslashes: dropped)
    }
}

extension TableSource.Alignment {
    fileprivate init(_ marker: String) {
        self =
            switch (marker.hasPrefix(":"), marker.hasSuffix(":")) {
            case (true, true): .center
            case (false, true): .right
            case (true, false): .left
            case (false, false): .start
            }
    }
}

extension UInt16 {
    fileprivate static let newline: UInt16 = 0x0A
    fileprivate static let pipe: UInt16 = 0x7C
    fileprivate static let backslash: UInt16 = 0x5C

    fileprivate var isSpace: Bool { self == 0x20 || (0x09...0x0D).contains(self) }
}

struct TableCells {
    private let source: String
    private let definitions: [Block]
    private let blocks: [Block]
    private let positions: [Int]
    let usesDefinitions: Bool

    init(_ cells: [TableSource.Cell], definitions: [RenderedBlock]) {
        var text = ""
        var length = 0
        func add(_ kind: Block.Kind, _ containers: [Block.Container], _ piece: String) -> Block {
            let count = piece.utf16.count
            defer { length += count + 1 }
            text += piece
            text += "\n"
            return Block(kind: kind, containers: containers, range: length..<(length + count))
        }
        usesDefinitions = cells.contains { $0.text.utf8.contains(UInt8(ascii: "[")) }
        self.definitions = usesDefinitions ? definitions.map { add(.linkDefinitions, $0.block.containers, $0.source) } : []
        positions = cells.indices.filter { !cells[$0].text.isEmpty }
        blocks = positions.map { add(.paragraph, [], cells[$0].text) }
        source = text
    }

    func rendered() -> [Int: RenderedBlock] {
        let rendered = BlockRenderer.render(definitions + blocks, in: source, active: nil).dropFirst(definitions.count)
        return Dictionary(uniqueKeysWithValues: zip(positions, rendered))
    }
}
