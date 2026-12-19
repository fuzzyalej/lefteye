public struct PositionMap: Equatable, Sendable {
    struct LinePrefix: Equatable, Sendable {
        let source: Range<Int>
        let width: Int
    }

    struct Piece: Equatable, Sendable {
        var source: Range<Int>
        var display: Range<Int>
        let isCopy: Bool
        var linePrefix: LinePrefix?
        var nextLinePrefix: LinePrefix?
        var nextLineContent: Int?
    }

    struct Element: Equatable, Sendable {
        let source: Range<Int>
        let content: Range<Int>
        let display: Range<Int>

        var symbols: [Range<Int>] {
            [source.lowerBound..<content.lowerBound, content.upperBound..<source.upperBound]
        }
    }

    let pieces: [Piece]
    let elements: [Element]
    private let sourceClusters: GraphemeClusters
    private let displayClusters: GraphemeClusters
    private let sourceCount: Int
    private let displayCount: Int
    private let end: Int

    init(pieces: [Piece], elements: [Element], source: String, text: String, end: Int) {
        self.pieces = pieces
        self.elements = elements
        self.end = end
        sourceClusters = GraphemeClusters(source)
        displayClusters = GraphemeClusters(text)
        sourceCount = source.utf16.count
        displayCount = text.utf16.count
    }

    init(identityFrom source: String, to text: String) {
        let range = 0..<source.utf16.count
        let pieces = range.isEmpty ? [] : [Piece(source: range, display: range, isCopy: true)]
        self.init(pieces: pieces, elements: [], source: source, text: text, end: range.upperBound)
    }

    private init(identityOf count: Int) {
        let range = 0..<count
        pieces = range.isEmpty ? [] : [Piece(source: range, display: range, isCopy: true)]
        elements = []
        end = count
        sourceClusters = GraphemeClusters()
        displayClusters = GraphemeClusters()
        sourceCount = count
        displayCount = count
    }

    func identity(splicing inserted: String, source: String, text: String, count: Int) -> PositionMap {
        guard sourceClusters.isNarrow, displayClusters.isNarrow, !GraphemeClusters.canHoldWideClusters(inserted) else {
            return PositionMap(identityFrom: source, to: text)
        }
        return PositionMap(identityOf: count)
    }

    public func display(forSource offset: Int) -> Int {
        let offset = sourceClusters.start(of: clamp(offset, to: sourceCount))
        guard let piece = lastPiece(where: { $0.source.lowerBound <= offset }) else { return 0 }
        guard offset < piece.source.upperBound else { return displayClusters.start(of: piece.display.upperBound) }
        let distance = piece.isCopy ? offset - piece.source.lowerBound : 0
        return displayClusters.start(of: piece.display.lowerBound + distance)
    }

    public func source(forDisplay offset: Int) -> Int {
        let offset = displayClusters.start(of: clamp(offset, to: displayCount))
        guard offset < displayCount, let piece = lastPiece(where: { $0.display.lowerBound <= offset }) else {
            return sourceClusters.start(of: end)
        }
        let distance = piece.isCopy ? offset - piece.display.lowerBound : 0
        return sourceClusters.start(of: piece.source.lowerBound + distance)
    }

    public func sourceRange(forDisplay range: Range<Int>) -> Range<Int> {
        guard let display = selection(range) else {
            let offset = source(forDisplay: range.lowerBound)
            return offset..<offset
        }
        guard display != 0..<displayCount else { return 0..<sourceCount }
        var start = source(forDisplay: display.lowerBound)
        var end = sourceEnd(ofCharacterAt: display.upperBound - 1)
        if let kept = keptPrefix(display) {
            start = kept.lineStart
            end = end == kept.lastPrefix.upperBound ? kept.lastPrefix.lowerBound : end
        }
        for element in elements where display.contains(element.display) {
            start = min(start, element.source.lowerBound)
            end = max(end, element.source.upperBound)
        }
        return sourceClusters.start(of: start)..<sourceClusters.end(of: end)
    }

    var content: Range<Int> {
        guard let first = pieces.first, let last = pieces.last else { return end..<end }
        let start = elements.reduce(first.source.lowerBound) { min($0, $1.source.lowerBound) }
        return start..<elements.reduce(last.source.upperBound) { max($0, $1.source.upperBound) }
    }

    public func sourceRanges(forDisplay range: Range<Int>) -> [Range<Int>] {
        guard let display = selection(range) else { return [] }
        let enclosing = sourceRange(forDisplay: range)
        let symbols = elements.filter { $0.display.overlaps(display) && !display.contains($0.display) }.flatMap(\.symbols)
        let prefixes = display == 0..<displayCount ? [] : [keptPrefix(display)?.lastPrefix].compactMap { $0 }
        let kept = (symbols + prefixes).filter { $0.overlaps(enclosing) }.sorted { $0.lowerBound < $1.lowerBound }
        var ranges: [Range<Int>] = []
        var start = enclosing.lowerBound
        for range in kept {
            if start < range.lowerBound { ranges.append(start..<range.lowerBound) }
            start = max(start, range.upperBound)
        }
        if start < enclosing.upperBound { ranges.append(start..<enclosing.upperBound) }
        return ranges
    }

    func keepsLastPrefix(forDisplay range: Range<Int>) -> Bool {
        selection(range).flatMap(keptPrefix) != nil
    }

    private func keptPrefix(_ display: Range<Int>) -> (lineStart: Int, lastPrefix: Range<Int>)? {
        let first = pieces.partitionIndex { $0.display.lowerBound < display.lowerBound }
        let end = pieces.partitionIndex { $0.display.lowerBound < display.upperBound }
        guard first < end, pieces[first].display.lowerBound == display.lowerBound, let prefix = pieces[first].linePrefix,
            let last = pieces[first..<end].last(where: { $0.nextLinePrefix != nil })?.nextLinePrefix, last.width > prefix.width
        else { return nil }
        return (prefix.source.lowerBound, last.source)
    }

    private func selection(_ range: Range<Int>) -> Range<Int>? {
        let start = clamp(range.lowerBound, to: displayCount)
        let end = clamp(range.upperBound, to: displayCount)
        return start < end ? displayClusters.start(of: start)..<displayClusters.end(of: end) : nil
    }

    public func insertionOffset(replacing range: Range<Int>) -> Int {
        guard let display = selection(range), let first = sourceRanges(forDisplay: range).first else {
            return source(forDisplay: range.lowerBound)
        }
        guard display != 0..<displayCount else { return first.lowerBound }
        return keptPrefix(display)?.lastPrefix.upperBound ?? first.lowerBound
    }

    private func sourceEnd(ofCharacterAt offset: Int) -> Int {
        guard let piece = lastPiece(where: { $0.display.lowerBound <= offset }) else { return end }
        return piece.isCopy ? piece.source.lowerBound + offset - piece.display.lowerBound + 1 : piece.nextLineContent ?? piece.source.upperBound
    }

    private func lastPiece(where isBefore: (Piece) -> Bool) -> Piece? {
        let position = pieces.partitionIndex { isBefore($0) }
        return position > 0 ? pieces[position - 1] : nil
    }

    private func clamp(_ offset: Int, to count: Int) -> Int {
        min(max(offset, 0), count)
    }
}

private struct GraphemeClusters: Equatable, Sendable {
    private static let firstLeadByteThatCanJoin: UInt8 = 0xCC

    private let wide: [Range<Int>]

    init() {
        wide = []
    }

    var isNarrow: Bool { wide.isEmpty }

    init(_ text: String) {
        guard Self.canHoldWideClusters(text) else {
            wide = []
            return
        }
        var wide: [Range<Int>] = []
        var offset = 0
        for character in text {
            let end = offset + character.utf16.count
            if end - offset > 1 { wide.append(offset..<end) }
            offset = end
        }
        self.wide = wide
    }

    func start(of offset: Int) -> Int {
        cluster(around: offset)?.lowerBound ?? offset
    }

    func end(of offset: Int) -> Int {
        cluster(around: offset)?.upperBound ?? offset
    }

    private func cluster(around offset: Int) -> Range<Int>? {
        let position = wide.partitionIndex { $0.lowerBound < offset }
        guard position > 0, offset < wide[position - 1].upperBound else { return nil }
        return wide[position - 1]
    }

    static func canHoldWideClusters(_ text: String) -> Bool {
        text.utf8.contains { $0 >= firstLeadByteThatCanJoin || $0 == .carriageReturn }
    }
}

extension Array {
    fileprivate func partitionIndex(where isBefore: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if isBefore(self[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
