public struct Run: Equatable, Sendable {
    public enum Style: Hashable, Sendable {
        case strong, emphasis, strike, code, symbol
        case link(String), image(source: String, alt: String)
        case htmlImage(HTMLImage)

        var isImage: Bool {
            switch self {
            case .image, .htmlImage: true
            default: false
            }
        }

        var isHTMLImage: Bool {
            if case .htmlImage = self { true } else { false }
        }
    }

    public let range: Range<Int>
    public let styles: Set<Style>

    public init(range: Range<Int>, styles: Set<Style>) {
        self.range = range
        self.styles = styles
    }
}

public struct RenderedBlock: Equatable, Sendable {
    public private(set) var block: Block
    public let source: String
    public let text: String
    public let runs: [Run]
    public let map: PositionMap
    public let isActive: Bool
    let breaks: [Int]
    let isProvisional: Bool

    init(
        block: Block, source: String, text: String, runs: [Run], map: PositionMap, isActive: Bool, breaks: [Int] = [],
        isProvisional: Bool = false
    ) {
        self.block = block
        self.source = source
        self.text = text
        self.runs = runs
        self.map = map
        self.isActive = isActive
        self.breaks = breaks
        self.isProvisional = isProvisional
    }

    mutating func move(to start: Int) {
        guard start != block.range.lowerBound else { return }
        block = Block(kind: block.kind, containers: block.containers, range: start..<(start + block.range.count))
    }
}

struct Projection: Sendable {
    let isActive: Bool
    private(set) var length = 0
    private var output: [UInt8] = []
    private var runs: [Run] = []
    private var pieces: [PositionMap.Piece] = []
    private var elements: [PositionMap.Element] = []
    private var shown: [Range<Int>] = []
    private var hardBreaks: Set<Int> = []
    private var startsNewRun = false
    private var openLinkCount = 0
    private var linePrefix: PositionMap.LinePrefix?

    init(isActive: Bool) {
        self.isActive = isActive
    }

    func isImage(covering source: Range<Int>) -> Bool {
        guard length == 1, runs.count == 1, pieces.map(\.source) == [source] else { return false }
        return runs[0].styles.contains { if case .image = $0 { true } else { false } }
    }

    mutating func copy(_ bytes: ArraySlice<UInt8>, from source: Range<Int>, _ styles: Set<Run.Style>) {
        show(bytes, from: source, isCopy: true, styles)
    }

    mutating func replace(_ source: Range<Int>, with bytes: some Collection<UInt8>, _ styles: Set<Run.Style>) {
        show(bytes, from: source, isCopy: false, styles)
    }

    mutating func addLineBreak(
        _ source: Range<Int>, newline: Range<Int>, continuingAt next: Int, isHard: Bool, _ styles: Set<Run.Style>
    ) {
        if isHard { hardBreaks.insert(newline.lowerBound) }
        addLineBreak(isActive ? newline : source, continuingAt: next, as: isHard ? "\u{2028}" : " ", styles)
    }

    mutating func addLineBreak(
        _ source: Range<Int>, continuingAt next: Int, as text: String, _ styles: Set<Run.Style>, nextPrefix: PositionMap.LinePrefix? = nil
    ) {
        replace(source, with: text.utf8, styles)
        guard !isActive else { return }
        pieces[pieces.count - 1].nextLineContent = next
        pieces[pieces.count - 1].nextLinePrefix = nextPrefix
    }

    mutating func addElement(source: Range<Int>, content: Range<Int>, displayedFrom start: Int) {
        guard !isActive, start < length else { return }
        elements.append(PositionMap.Element(source: source, content: content, display: start..<length))
    }

    mutating func startLine(after prefix: PositionMap.LinePrefix?) {
        linePrefix = prefix
    }

    mutating func openLink() -> Int {
        openLinkCount += 1
        startsNewRun = true
        return runs.count
    }

    mutating func closeLink(_ style: Run.Style, from first: Int) {
        let linked = runs[first...].map { Run(range: $0.range, styles: $0.styles.union([style])) }
        runs.removeSubrange(first...)
        startsNewRun = false
        for run in linked { addRun(run.range, run.styles) }
        openLinkCount -= 1
    }

    private mutating func show(_ bytes: some Collection<UInt8>, from source: Range<Int>, isCopy: Bool, _ styles: Set<Run.Style>) {
        guard !source.isEmpty, !bytes.isEmpty else { return }
        guard !isActive else {
            shown.append(source)
            addRun(source, styles)
            return
        }
        defer { linePrefix = nil }
        let end = length + (isCopy ? source.count : bytes.reduce(0) { $0 + LineIndex.utf16Width(ofByte: $1) })
        output.append(contentsOf: bytes)
        addRun(length..<end, styles)
        if isCopy, let last = pieces.last, last.isCopy, last.source.upperBound == source.lowerBound {
            pieces[pieces.count - 1].source = last.source.lowerBound..<source.upperBound
            pieces[pieces.count - 1].display = last.display.lowerBound..<end
        } else {
            pieces.append(PositionMap.Piece(source: source, display: length..<end, isCopy: isCopy, linePrefix: linePrefix))
        }
        length = end
    }

    private mutating func addRun(_ range: Range<Int>, _ styles: Set<Run.Style>) {
        guard !styles.isEmpty || openLinkCount > 0 else { return }
        defer { startsNewRun = false }
        if !startsNewRun, let last = runs.last, last.range.upperBound == range.lowerBound, last.styles == styles {
            runs[runs.count - 1] = Run(range: last.range.lowerBound..<range.upperBound, styles: styles)
        } else {
            runs.append(Run(range: range, styles: styles))
        }
    }
}

extension Projection {
    func rendered(_ block: Block, source: String, end: Int) -> RenderedBlock {
        let text = String(decoding: output, as: UTF8.self)
        let map = PositionMap(pieces: pieces, elements: elements, source: source, text: text, end: end)
        return RenderedBlock(block: block, source: source, text: text, runs: runs, map: map, isActive: false)
    }

    func renderedActive(_ block: Block, source: String, newlines: [Range<Int>], flowing: [Range<Int>]) -> RenderedBlock {
        let (text, breaks) = replacing(flowing, in: source)
        let map = PositionMap(identityFrom: source, to: text)
        let runs = addingSymbols(hiding: newlines, count: source.utf16.count)
        return RenderedBlock(block: block, source: source, text: text, runs: runs, map: map, isActive: true, breaks: breaks)
    }

    private func replacing(_ newlines: [Range<Int>], in source: String) -> (text: String, breaks: [Int]) {
        let isLong = source.utf8.count >= LongLines.shortestText
        guard !newlines.isEmpty || isLong else { return (source, []) }
        var units = Array(source.utf16)
        for newline in newlines {
            for offset in newline { units[offset] = 0x20 }
            if hardBreaks.contains(newline.lowerBound) { units[newline.upperBound - 1] = 0x2028 }
        }
        let breaks = LongLines.breaks(in: units)
        guard !newlines.isEmpty || !breaks.isEmpty else { return (source, []) }
        for position in breaks { units[position] = .newline }
        return (String(decoding: units, as: UTF16.self), breaks)
    }

    private func addingSymbols(hiding newlines: [Range<Int>], count: Int) -> [Run] {
        var isSymbol = Array(repeating: true, count: count)
        for range in shown + newlines {
            for offset in range { isSymbol[offset] = false }
        }
        var combined = Projection(isActive: true)
        var position = 0
        func addSymbols(upTo end: Int) {
            while position < end {
                let start = position
                while position < end, isSymbol[position] == isSymbol[start] { position += 1 }
                if isSymbol[start] { combined.addRun(start..<position, [.symbol]) }
            }
        }
        for run in runs {
            addSymbols(upTo: run.range.lowerBound)
            combined.addRun(run.range, run.styles)
            position = run.range.upperBound
        }
        addSymbols(upTo: count)
        return combined.runs
    }
}
