struct MarkdownLine {
    enum Marker: Equatable {
        case bullet(UInt16)
        case ordered(Int, delimiter: UInt16)
    }

    struct Item {
        let marker: Marker
        let start: Int
        let end: Int
        let spacing: Int
        let checkbox: Int?
        let isDone: Bool

        var textStart: Int { checkbox.map { $0 + 3 } ?? end + spacing }
    }

    private static let space = UInt16(UInt8(ascii: " "))
    private static let tab = UInt16(UInt8(ascii: "\t"))
    private static let quote = UInt16(UInt8(ascii: ">"))
    private static let hash = UInt16(UInt8(ascii: "#"))
    private static let pipe = UInt16(UInt8(ascii: "|"))
    static let bullets = [UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*")].map(UInt16.init)

    let units: [UInt16]
    private(set) var quoteEnd = 0
    private(set) var quoteDepth = 0
    private(set) var indentEnd = 0
    private(set) var indentColumns = 0
    private(set) var item: Item?
    private(set) var headingEnd: Int?
    private(set) var contentStart = 0

    init(_ units: [UInt16]) {
        self.units = units
        readQuotes()
        indentEnd = skipSpaces(from: quoteEnd)
        indentColumns = Self.columns(of: units[quoteEnd..<indentEnd])
        contentStart = indentEnd
        if let item = readItem() {
            self.item = item
            contentStart = skipSpaces(from: item.textStart)
        } else if let end = readHeading() {
            headingEnd = end
            contentStart = skipSpaces(from: end)
        }
    }

    var isBlank: Bool { units[quoteEnd...].allSatisfy(Self.isSpace) }
    var isContentBlank: Bool { units[contentStart...].allSatisfy(Self.isSpace) }
    var quotePrefix: [UInt16] { Array(units[..<quoteEnd]) }
    var blankQuotePrefix: [UInt16] { Array(quotePrefix.reversed().drop(while: Self.isSpace).reversed()) }

    var outerQuotePrefix: [UInt16] {
        guard let last = units[..<quoteEnd].lastIndex(of: Self.quote) else { return [] }
        return Array(units[..<last])
    }

    var isSetextUnderline: Bool {
        guard indentColumns <= 3, item == nil || isThematicBreak, let first = units[indentEnd...].first,
            first == UInt16(UInt8(ascii: "=")) || first == UInt16(UInt8(ascii: "-"))
        else { return false }
        let run = units[indentEnd...].prefix { $0 == first }.count
        return units[(indentEnd + run)...].allSatisfy(Self.isSpace)
    }

    var contentColumn: Int {
        guard let item else { return indentColumns }
        return indentColumns + item.end - indentEnd + item.spacing
    }

    var leadingSpace: [UInt16] {
        Array(units.prefix { Self.isSpace($0) || $0 == Self.quote })
    }

    var nextMarker: [UInt16] {
        guard let item else { return [] }
        let marker: [UInt16]
        switch item.marker {
        case .bullet(let character): marker = [character]
        case .ordered(let number, let delimiter): marker = Array(String(number + 1).utf16) + [delimiter]
        }
        let spaces = [UInt16](repeating: Self.space, count: max(1, item.spacing))
        return marker + spaces + (item.checkbox == nil ? [] : Array("[ ] ".utf16))
    }

    var headingTextEnd: Int {
        var end = units.count
        while end > contentStart, Self.isSpace(units[end - 1]) { end -= 1 }
        var start = end
        while start > contentStart, units[start - 1] == Self.hash { start -= 1 }
        if start == contentStart { return contentStart }
        return start < end && Self.isSpace(units[start - 1]) ? start : units.count
    }

    var isTableDelimiterRow: Bool {
        let rest = units[contentStart...]
        let allowed = [UInt8(ascii: "|"), UInt8(ascii: ":"), UInt8(ascii: "-")].map(UInt16.init)
        return rest.contains(UInt16(UInt8(ascii: "-"))) && rest.allSatisfy { allowed.contains($0) || Self.isSpace($0) }
    }

    var tableCells: [Range<Int>] {
        var start = contentStart
        while start < units.count, Self.isSpace(units[start]) { start += 1 }
        if start < units.count, units[start] == Self.pipe { start += 1 }
        var cells: [Range<Int>] = []
        var position = start
        while position < units.count {
            if units[position] == .backslash {
                position += 2
                continue
            }
            if units[position] == Self.pipe {
                cells.append(start..<position)
                start = position + 1
            }
            position += 1
        }
        if start < units.count, !units[start...].allSatisfy(Self.isSpace) || cells.isEmpty { cells.append(start..<units.count) }
        return cells
    }

    static func isSpace(_ unit: UInt16) -> Bool {
        unit == space || unit == tab
    }

    static func spaces(_ count: Int) -> [UInt16] {
        [UInt16](repeating: space, count: max(0, count))
    }

    static func columns(of units: ArraySlice<UInt16>) -> Int {
        units.reduce(0) { column, unit in unit == tab ? column + 4 - column % 4 : column + 1 }
    }

    private mutating func readQuotes() {
        var position = 0
        while true {
            let start = skipSpaces(from: position, limit: 3)
            guard start < units.count, units[start] == Self.quote else { break }
            position = start + 1
            if position < units.count, Self.isSpace(units[position]) { position += 1 }
            quoteEnd = position
            quoteDepth += 1
        }
    }

    private func skipSpaces(from start: Int, limit: Int = .max) -> Int {
        var position = start
        while position < units.count, position - start < limit, Self.isSpace(units[position]) { position += 1 }
        return position
    }

    private func readItem() -> Item? {
        guard indentEnd < units.count else { return nil }
        let first = units[indentEnd]
        var end = indentEnd
        let marker: Marker
        if Self.bullets.contains(first) {
            guard !isThematicBreak else { return nil }
            marker = .bullet(first)
            end += 1
        } else {
            let digits = units[indentEnd...].prefix { $0 >= 0x30 && $0 <= 0x39 }
            guard (1...9).contains(digits.count), indentEnd + digits.count < units.count else { return nil }
            let delimiter = units[indentEnd + digits.count]
            guard delimiter == UInt16(UInt8(ascii: ".")) || delimiter == UInt16(UInt8(ascii: ")")) else { return nil }
            marker = .ordered(Int(String(decoding: digits, as: UTF16.self)) ?? 0, delimiter: delimiter)
            end += digits.count + 1
        }
        guard end == units.count || Self.isSpace(units[end]) else { return nil }
        let after = skipSpaces(from: end)
        let spacing = after == units.count ? (after > end ? 1 : 0) : (after - end > 4 ? 1 : after - end)
        let box = end + spacing
        let hasCheckbox = box + 2 < units.count && units[box] == UInt16(UInt8(ascii: "["))
            && [" ", "x", "X"].map { UInt16(UInt8(ascii: $0)) }.contains(units[box + 1]) && units[box + 2] == UInt16(UInt8(ascii: "]"))
            && (box + 3 == units.count || Self.isSpace(units[box + 3]))
        return Item(
            marker: marker, start: indentEnd, end: end, spacing: spacing, checkbox: hasCheckbox ? box : nil,
            isDone: hasCheckbox && units[box + 1] != Self.space)
    }

    private var isThematicBreak: Bool {
        let rest = units[indentEnd...].filter { !Self.isSpace($0) }
        guard let first = rest.first, rest.count >= 3 else { return false }
        return rest.allSatisfy { $0 == first }
    }

    private func readHeading() -> Int? {
        guard indentColumns <= 3 else { return nil }
        let hashes = units[indentEnd...].prefix { $0 == Self.hash }.count
        let end = indentEnd + hashes
        guard (1...6).contains(hashes), end == units.count || Self.isSpace(units[end]) else { return nil }
        return end
    }
}
