struct DefinitionScanner {
    private static let maximumLabelLength = 1000
    private static let maximumParentheses = 32

    private let bytes: [UInt8]
    private var position = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func countDefinitionLines() -> Int {
        var end = 0
        while position < bytes.count, scanDefinition() {
            end = position
        }
        return bytes[..<end].count { $0 == .lineFeed }
    }

    private var current: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    private mutating func scanDefinition() -> Bool {
        let holdsAttributes = take("^")
        guard scanLabel(), take(":") else { return false }
        skipSpacesAndLineEnd()
        if holdsAttributes {
            guard let current, current != .lineFeed else { return false }
            position = bytes[position...].firstIndex(of: .lineFeed) ?? bytes.count
            return takeLineEnd()
        }
        guard scanDestination() else { return false }
        let destinationEnd = position
        skipSpacesAndLineEnd()
        if position > destinationEnd, scanTitle(), takeLineEnd() { return true }
        position = destinationEnd
        return takeLineEnd()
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

    private mutating func scanLabel() -> Bool {
        guard take("[") else { return false }
        let start = position
        while let byte = current, byte != UInt8(ascii: "["), byte != UInt8(ascii: "]") {
            if !skipEscape() { position += 1 }
            if position - start > Self.maximumLabelLength { return false }
        }
        let isBlank = bytes[start..<position].allSatisfy(isWhitespace)
        return !isBlank && take("]")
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
        var depth = 0
        while let byte = current, !isWhitespace(byte) {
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
        return position > start
    }

    private mutating func scanTitle() -> Bool {
        let closer: UInt8
        switch current {
        case UInt8(ascii: "\""), UInt8(ascii: "'"): closer = bytes[position]
        case UInt8(ascii: "("): closer = UInt8(ascii: ")")
        default: return false
        }
        position += 1
        while let byte = current {
            if skipEscape() { continue }
            position += 1
            if byte == closer { return true }
            if byte == UInt8(ascii: "("), closer == UInt8(ascii: ")") { return false }
        }
        return false
    }

    private func isWhitespace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || (9...13).contains(byte)
    }
}
