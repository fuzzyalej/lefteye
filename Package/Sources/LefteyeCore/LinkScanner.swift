struct LinkScanner {
    struct Definition {
        let label: Range<Int>
        let destination: Range<Int>?
    }

    private static let maximumLabelLength = 1000
    private static let maximumParentheses = 32

    private let bytes: [UInt8]
    private(set) var position: Int

    init(_ bytes: [UInt8], from position: Int = 0) {
        self.bytes = bytes
        self.position = position
    }

    mutating func countDefinitionLines() -> Int {
        var end = 0
        while nextDefinition() != nil {
            end = position
        }
        return bytes[..<end].count { $0 == .lineFeed }
    }

    mutating func nextDefinition() -> Definition? {
        guard position < bytes.count else { return nil }
        let start = position
        let holdsAttributes = take("^")
        guard scanLabel() else { return nil }
        let label = start..<position
        guard take(":") else { return nil }
        skipSpacesAndLineEnd()
        if holdsAttributes {
            guard let current, current != .lineFeed else { return nil }
            position = bytes[position...].firstIndex(of: .lineFeed) ?? bytes.count
            return takeLineEnd() ? Definition(label: label, destination: nil) : nil
        }
        let destinationStart = position
        guard scanDestination() else { return nil }
        let destination = destinationStart..<position
        let definition = Definition(label: label, destination: destination)
        skipSpacesAndLineEnd()
        if position > destination.upperBound, scanTitle(), takeLineEnd() { return definition }
        position = destination.upperBound
        return takeLineEnd() ? definition : nil
    }

    mutating func skipLinkTarget() -> Bool {
        let start = position
        if take("(") {
            skipWhitespace()
            let isEmpty = current == UInt8(ascii: ")")
            if isEmpty || scanDestination() {
                let destinationEnd = position
                skipWhitespace()
                if position > destinationEnd, scanTitle() { skipWhitespace() }
                if take(")") { return true }
            }
        }
        position = start
        skipLabel()
        return false
    }

    mutating func skipAttributes() {
        let start = position
        if take("("), !scanParentheses(endingAt: { _ in false }) || !take(")") { position = start }
        skipLabel()
    }

    mutating func skipLabel() {
        let start = position
        if !scanBrackets() { position = start }
    }

    private var current: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    private mutating func take(_ character: Unicode.Scalar) -> Bool {
        guard current == UInt8(ascii: character) else { return false }
        position += 1
        return true
    }

    private mutating func takeLineEnd() -> Bool {
        skipSpaces()
        return position == bytes.count || take("\n")
    }

    private mutating func skipSpaces() {
        while current?.isSpaceOrTab == true { position += 1 }
    }

    private mutating func skipSpacesAndLineEnd() {
        if takeLineEnd() { skipSpaces() }
    }

    private mutating func skipEscape() -> Bool {
        guard current == UInt8(ascii: "\\"), position + 1 < bytes.count, bytes[position + 1].isASCIIPunctuation else {
            return false
        }
        position += 2
        return true
    }

    private mutating func skipWhitespace() {
        while current?.isWhitespace == true { position += 1 }
    }

    private mutating func scanLabel() -> Bool {
        let start = position
        guard scanBrackets() else { return false }
        return !bytes[(start + 1)..<(position - 1)].allSatisfy(\.isWhitespace)
    }

    private mutating func scanBrackets() -> Bool {
        guard take("[") else { return false }
        let start = position
        while let byte = current, byte != UInt8(ascii: "["), byte != UInt8(ascii: "]") {
            if !skipEscape() { position += 1 }
            if position - start > Self.maximumLabelLength { return false }
        }
        return take("]")
    }

    private mutating func scanDestination() -> Bool {
        if take("<") {
            while let byte = current, byte != .lineFeed, byte != UInt8(ascii: "<") {
                if take(">") { return true }
                position += byte == UInt8(ascii: "\\") ? 2 : 1
            }
            return false
        }
        let start = position
        return scanParentheses(endingAt: \.isWhitespace) && position > start
    }

    private mutating func scanParentheses(endingAt isEnd: (UInt8) -> Bool) -> Bool {
        var depth = 0
        while let byte = current, !isEnd(byte) {
            if skipEscape() { continue }
            if byte == UInt8(ascii: "(") {
                depth += 1
                if depth > Self.maximumParentheses { return false }
            } else if byte == UInt8(ascii: ")") {
                if depth == 0 { break }
                depth -= 1
            }
            position += 1
        }
        return true
    }

    private mutating func scanTitle() -> Bool {
        let closer: UInt8
        switch current {
        case UInt8(ascii: "\""), UInt8(ascii: "'"): closer = bytes[position]
        case UInt8(ascii: "("): closer = UInt8(ascii: ")")
        default: return false
        }
        let start = position
        var escapedEnd: Int?
        position += 1
        while let byte = current {
            position += 1
            let isEscaped = bytes[position - 2] == UInt8(ascii: "\\") && position - 2 > start
            if byte == closer {
                if !isEscaped { return true }
                escapedEnd = position
            } else if byte == UInt8(ascii: "("), closer == UInt8(ascii: ")"), !isEscaped {
                break
            }
        }
        position = escapedEnd ?? start
        return escapedEnd != nil
    }
}
