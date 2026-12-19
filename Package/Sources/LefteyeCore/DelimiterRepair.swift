struct DelimiterRepair {
    private struct Delimited {
        let opener: Range<Int>
        let closer: Range<Int>
    }

    private struct Move {
        let symbol: Range<Int>
        let target: Int
        let order: Int
    }

    private static let star: UInt16 = 0x2A
    private static let underscore: UInt16 = 0x5F
    private static let tilde: UInt16 = 0x7E

    private let units: [UInt16]
    private let typed: Range<Int>?
    private let typedText: [UInt16]
    private let prefix: ContainerPrefix
    private let elements: [Delimited]
    private var removed: [Range<Int>]

    init(_ block: EditableBlock, removing ranges: [Range<Int>], typing text: String, at typed: Range<Int>?) {
        units = block.units
        self.typed = text.isEmpty ? nil : typed
        typedText = Array(text.utf16)
        removed = ranges
        let map = block.shown.map
        prefix = block.blocks.linePrefix(of: block.index)
        let units = block.units
        elements = map.elements.compactMap { element in
            let symbols = element.symbols
            guard symbols.allSatisfy({ !$0.isEmpty && $0.upperBound <= units.count }),
                !ranges.contains(where: { $0.lowerBound <= element.source.lowerBound && element.source.upperBound <= $0.upperBound }),
                let character = units[symbols[0]].first, [Self.star, Self.underscore, Self.tilde].contains(character),
                units[symbols[0]].allSatisfy({ $0 == character }), units[symbols[1]].allSatisfy({ $0 == character })
            else { return nil }
            return Delimited(opener: symbols[0], closer: symbols[1])
        }.sorted { ($0.opener.lowerBound, -$0.closer.upperBound) < ($1.opener.lowerBound, -$1.closer.upperBound) }
    }

    func edits() -> (before: EditList, after: EditList) {
        var state = self
        var openers: [Move] = []
        for (order, element) in elements.enumerated().reversed() {
            guard let target = state.contentStart(after: element.opener.upperBound, before: element.closer.lowerBound) else { continue }
            openers.append(Move(symbol: element.opener, target: target, order: order))
            state.removed.append(element.opener)
        }
        var closers: [Move] = []
        for (order, element) in elements.enumerated().sorted(by: { $0.element.closer.lowerBound < $1.element.closer.lowerBound }) {
            let start = openers.first { $0.symbol == element.opener }?.target ?? element.opener.upperBound
            guard let target = state.contentEnd(before: element.closer.lowerBound, after: start) else { continue }
            closers.append(Move(symbol: element.closer, target: target, order: order))
            state.removed.append(element.closer)
        }
        var before = EditList()
        var after = EditList()
        let starred = elements.filter { element in
            guard units[element.opener.lowerBound] == Self.underscore else { return false }
            let opens = openers.contains { $0.symbol == element.opener } ? nil : state.character(before: element.opener.lowerBound)
            let closes = closers.contains { $0.symbol == element.closer } ? nil : state.character(after: element.closer.upperBound)
            return [opens, closes].contains { $0.map(Self.isWordCharacter) ?? false }
        }
        for move in openers.sorted(by: { ($0.target, $0.order) < ($1.target, $1.order) }) {
            before.remove(move.symbol)
            before.insert(text(of: move.symbol, starred: starred), at: move.target)
        }
        for move in closers.sorted(by: { ($0.target, -$0.order) < ($1.target, -$1.order) }) {
            after.remove(move.symbol)
            after.insert(text(of: move.symbol, starred: starred), at: move.target)
        }
        for element in starred {
            for symbol in [element.opener, element.closer] where !(openers + closers).contains(where: { $0.symbol == symbol }) {
                before.replace(symbol, with: String(repeating: "*", count: symbol.count))
            }
        }
        return (before, after)
    }

    private func text(of symbol: Range<Int>, starred: [Delimited]) -> String {
        let isStarred = starred.contains { $0.opener == symbol || $0.closer == symbol }
        return isStarred ? String(repeating: "*", count: symbol.count) : String(decoding: units[symbol], as: UTF16.self)
    }

    private func contentStart(after start: Int, before limit: Int) -> Int? {
        var offset = start
        var skipsSpace = false
        while offset <= limit {
            if let typed, offset == typed.lowerBound { return skipsSpace ? offset : nil }
            guard offset < limit else { return nil }
            if let range = removed.first(where: { $0.contains(offset) }) {
                offset = range.upperBound
            } else if let range = linePrefix(at: offset) {
                offset = range.upperBound
                skipsSpace = true
            } else if Self.isSpace(units[offset]) {
                offset += 1
                skipsSpace = true
            } else {
                return skipsSpace ? offset : nil
            }
        }
        return nil
    }

    private func contentEnd(before end: Int, after limit: Int) -> Int? {
        var offset = end
        var skipsSpace = false
        while offset >= limit {
            if let typed, offset == typed.upperBound { return skipsSpace ? offset : nil }
            guard offset > limit else { return nil }
            if let range = removed.first(where: { $0.lowerBound < offset && offset <= $0.upperBound }) {
                offset = range.lowerBound
            } else if let range = linePrefix(at: offset - 1) {
                offset = range.lowerBound
                skipsSpace = true
            } else if Self.isSpace(units[offset - 1]) {
                offset -= 1
                skipsSpace = true
            } else {
                return skipsSpace ? offset : nil
            }
        }
        return nil
    }

    private func linePrefix(at offset: Int) -> Range<Int>? {
        let line = units[..<offset].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
        guard line > 0 else { return nil }
        let end = units[line...].firstIndex(of: 0x0A) ?? units.count
        let length = prefix.length(in: units[line..<end]).count
        return offset < line + length ? line..<(line + length) : nil
    }

    private func character(before end: Int) -> UInt16? {
        var offset = end
        while offset > 0 {
            if let typed, offset == typed.upperBound { return typedText.last }
            guard let range = removed.first(where: { $0.lowerBound < offset && offset <= $0.upperBound }) else { return units[offset - 1] }
            offset = range.lowerBound
        }
        return nil
    }

    private func character(after start: Int) -> UInt16? {
        var offset = start
        while offset < units.count {
            if let typed, offset == typed.lowerBound { return typedText.first }
            guard let range = removed.first(where: { $0.contains(offset) }) else { return units[offset] }
            offset = range.upperBound
        }
        if let typed, offset == typed.lowerBound { return typedText.first }
        return nil
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        [0x20, 0x09, 0x0A, 0x0D].contains(unit)
    }

    private static func isWordCharacter(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return true }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }
}
