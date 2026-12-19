struct LineIndex {
    private struct Line {
        let bytes: Range<Int>
        let utf16: Range<Int>
    }

    let bytes: [UInt8]
    private let lines: [Line]

    var count: Int { lines.count }

    init(_ source: String, countsLastEmptyLine: Bool = false) {
        let bytes = Array(source.utf8)
        var lines: [Line] = []
        var start = (byte: 0, utf16: 0)
        var position = start
        while position.byte < bytes.count {
            let byte = bytes[position.byte]
            guard byte == .lineFeed || byte == .carriageReturn else {
                position.utf16 += Self.utf16Width(ofByte: byte)
                position.byte += 1
                continue
            }
            lines.append(Line(bytes: start.byte..<position.byte, utf16: start.utf16..<position.utf16))
            let next = position.byte + 1
            let isPair = byte == .carriageReturn && next < bytes.count && bytes[next] == .lineFeed
            position.byte += isPair ? 2 : 1
            position.utf16 += isPair ? 2 : 1
            start = position
        }
        if start.byte < bytes.count || (countsLastEmptyLine && !lines.isEmpty) {
            lines.append(Line(bytes: start.byte..<position.byte, utf16: start.utf16..<position.utf16))
        }
        self.bytes = bytes
        self.lines = lines
    }

    func range(ofLine line: Int) -> Range<Int> {
        lines[line].utf16
    }

    func byteRange(ofLine line: Int) -> Range<Int> {
        lines[line].bytes
    }

    func offset(line: Int, column: Int) -> Int {
        let line = lines[line - 1]
        let end = min(line.bytes.upperBound, line.bytes.lowerBound + column - 1)
        return bytes[line.bytes.lowerBound..<end].reduce(line.utf16.lowerBound) { $0 + Self.utf16Width(ofByte: $1) }
    }

    static func utf16Width(ofByte byte: UInt8) -> Int {
        switch byte {
        case 0x80..<0xC0: 0
        case 0xF0...: 2
        default: 1
        }
    }
}

struct LineCursor {
    private static let tabWidth = 4

    let bytes: [UInt8]
    let end: Int
    private(set) var position: Int
    private(set) var column = 0
    private var byteColumn = 0

    init(_ bytes: [UInt8], _ line: Range<Int>) {
        self.bytes = bytes
        position = line.lowerBound
        end = line.upperBound
    }

    static func width(of bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $1 == UInt8(ascii: "\t") ? $0 + tabWidth - $0 % tabWidth : $0 + 1 }
    }

    var current: UInt8? { position < end ? bytes[position] : nil }
    var rest: ArraySlice<UInt8> { bytes[position..<end] }
    var isBlank: Bool { rest.allSatisfy(\.isSpaceOrTab) }

    var indentation: Int {
        var cursor = self
        cursor.skipWhitespace()
        return cursor.column - column
    }

    mutating func skipByteOrderMark() {
        if rest.starts(with: [0xEF, 0xBB, 0xBF]) { position += 3 }
    }

    mutating func advance(_ count: Int = 1) {
        position += count
        byteColumn = column + count
        column = byteColumn
    }

    mutating func skipWhitespace(toColumn target: Int = .max) {
        while let current, current.isSpaceOrTab {
            let isTab = current == UInt8(ascii: "\t")
            let next = byteColumn + (isTab ? Self.tabWidth - byteColumn % Self.tabWidth : 1)
            guard next <= target else {
                column = max(column, target)
                return
            }
            position += 1
            byteColumn = next
            column = next
        }
    }
}

extension UInt8 {
    static let lineFeed = UInt8(ascii: "\n")
    static let carriageReturn = UInt8(ascii: "\r")

    var isSpaceOrTab: Bool {
        self == UInt8(ascii: " ") || self == UInt8(ascii: "\t")
    }

    var isWhitespace: Bool {
        self == UInt8(ascii: " ") || (9...13).contains(self)
    }

    var isASCIIDigit: Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self)
    }

    var isASCIILetterOrDigit: Bool {
        switch self {
        case 48...57, 65...90, 97...122: true
        default: false
        }
    }

    var isASCIIPunctuation: Bool {
        (33...126).contains(self) && !isASCIILetterOrDigit
    }
}
