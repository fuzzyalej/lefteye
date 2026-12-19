struct InlineContent: Sendable {
    private(set) var bytes: [UInt8] = []
    private var starts: [Int] = []
    private var ends: [Int] = []
    private(set) var hasMarkup = false

    var end: Int? { ends.last }

    func source(_ range: Range<Int>) -> Range<Int> {
        range.isEmpty ? 0..<0 : starts[range.lowerBound]..<ends[range.upperBound - 1]
    }

    mutating func append(_ line: ArraySlice<UInt8>, at offset: Int) {
        var offset = offset
        var position = line.startIndex
        while position < line.endIndex {
            let byte = line[position]
            hasMarkup = hasMarkup || byte.canStartMarkup
            var next = position + 1
            while next < line.endIndex, (0x80..<0xC0).contains(line[next]) { next += 1 }
            let scalar = byte == 0 ? Array("\u{FFFD}".utf8)[...] : line[position..<next]
            append(scalar, from: offset..<(offset + LineIndex.utf16Width(ofByte: byte)))
            offset = ends[ends.count - 1]
            position = next
        }
    }

    mutating func appendNewline(_ source: Range<Int>) {
        hasMarkup = hasMarkup || bytes.last?.isWhitespace == true
        append([.lineFeed], from: source)
    }

    mutating func trimEnd() {
        let count = (bytes.lastIndex { !$0.isWhitespace } ?? -1) + 1
        bytes.removeSubrange(count...)
        starts.removeSubrange(count...)
        ends.removeSubrange(count...)
    }

    private mutating func append(_ scalar: ArraySlice<UInt8>, from source: Range<Int>) {
        bytes.append(contentsOf: scalar)
        for _ in scalar {
            starts.append(source.lowerBound)
            ends.append(source.upperBound)
        }
    }

    func writeParagraph(to markdown: inout [UInt8]) {
        markdown.append(contentsOf: "x\n    ".utf8)
        markdown.append(contentsOf: Self.indentingLines(bytes))
        markdown.append(contentsOf: "\n\n".utf8)
    }

    static func indentingLines(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.contains(.lineFeed) else { return bytes }
        return bytes.flatMap { $0 == .lineFeed ? Array("\n    ".utf8) : [$0] }
    }
}

extension UInt8 {
    fileprivate var canStartMarkup: Bool {
        switch self {
        case UInt8(ascii: "\\"), UInt8(ascii: "`"), UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"): true
        case UInt8(ascii: "["), UInt8(ascii: "<"), UInt8(ascii: "&"): true
        default: false
        }
    }
}
