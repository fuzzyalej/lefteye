import Foundation

struct MappedText: Equatable {
    private(set) var text = ""
    private(set) var offsets: [Int] = []
    private(set) var end: Int

    init(end: Int = 0) {
        self.end = end
    }

    init(_ line: Substring.UTF16View, at offset: Int) {
        text = String(Substring(line))
        offsets = Array(offset..<(offset + line.count))
        end = offset + line.count
    }

    var isEmpty: Bool { text.isEmpty }

    func sourceOffset(at index: Int) -> Int {
        offsets.indices.contains(index) ? offsets[index] : end
    }

    mutating func append(_ other: MappedText) {
        text += other.text
        offsets += other.offsets
        end = other.end
    }

    func slice(_ range: Range<Int>) -> MappedText {
        var slice = MappedText(end: sourceOffset(at: range.upperBound))
        slice.text = (text as NSString).substring(with: NSRange(range))
        slice.offsets = Array(offsets[range])
        return slice
    }

    func showing(_ other: String) -> MappedText {
        guard other != text else { return self }
        var shown = MappedText(end: end)
        shown.text = other
        shown.offsets = Array(repeating: sourceOffset(at: 0), count: other.utf16.count)
        return shown
    }

    func trimmed() -> MappedText {
        let units = Array(text.utf16)
        let isBlank = { (unit: UInt16) in unit == 0x20 || unit == 0x09 || unit == 0x0D }
        guard let first = units.firstIndex(where: { !isBlank($0) }), let last = units.lastIndex(where: { !isBlank($0) }) else {
            return MappedText(end: sourceOffset(at: 0))
        }
        return slice(first..<(last + 1))
    }
}

enum FrontMatterSource {
    struct Pair: Equatable {
        let label: MappedText
        let value: MappedText
    }

    case pairs([Pair])
    case code([MappedText])

    init(_ source: String, locale: Locale, timeZone: TimeZone = .autoupdatingCurrent) {
        let lines = Self.lines(of: source)
        if let pairs = Self.pairs(in: lines, Dates(locale: locale, timeZone: timeZone)), !pairs.isEmpty {
            self = .pairs(pairs)
        } else {
            self = .code(lines.isEmpty ? [MappedText(end: Self.firstLineEnd(of: source))] : lines)
        }
    }

    private static func pairs(in lines: [MappedText], _ dates: Dates) -> [Pair]? {
        var pairs: [Pair] = []
        var position = 0
        func isSkipped(_ line: MappedText) -> Bool {
            let text = line.trimmed().text
            return text.isEmpty || text.hasPrefix("#")
        }
        while position < lines.count {
            let line = lines[position]
            position += 1
            guard !isSkipped(line) else { continue }
            guard let (label, rest) = split(line) else { return nil }
            guard rest.isEmpty else {
                guard let value = value(rest) else { return nil }
                pairs.append(Pair(label: label, value: dates.formatted(value)))
                continue
            }
            var items: [MappedText] = []
            while position < lines.count {
                if isSkipped(lines[position]) {
                    position += 1
                    continue
                }
                guard let item = listItem(lines[position]) else { break }
                guard let value = item else { return nil }
                items.append(value)
                position += 1
            }
            var value = MappedText(end: rest.end)
            for (index, item) in items.enumerated() {
                if index > 0 { value.append(MappedText(end: value.end).separator(", ")) }
                value.append(item)
            }
            pairs.append(Pair(label: label, value: value))
        }
        return pairs
    }

    private static func listItem(_ line: MappedText) -> MappedText?? {
        let text = line.trimmed()
        guard text.text == "-" || text.text.hasPrefix("- ") else { return nil }
        let item = withoutComment(text.slice(1..<text.offsets.count)).trimmed()
        guard let first = item.text.unicodeScalars.first else { return .some(nil) }
        switch first {
        case "\"", "'": return .some(unquoted(item))
        case "[", "{", "-", "|", ">", "&", "*", "!", "%", "@", "`", "?": return .some(nil)
        default: return .some(item.text.contains(": ") || item.text.hasSuffix(":") ? nil : item)
        }
    }

    private static func split(_ line: MappedText) -> (label: MappedText, rest: MappedText)? {
        let text = line.text as NSString
        let colon = text.range(of: ":").location
        guard colon != NSNotFound, colon > 0, colon + 1 == text.length || [0x20, 0x09].contains(text.character(at: colon + 1)) else { return nil }
        let label = line.slice(0..<colon)
        guard let first = label.text.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) || first == "_",
            label.text.rangeOfCharacter(from: CharacterSet(charactersIn: "\"'#{}[]|>&*!%@`,")) == nil
        else { return nil }
        return (label.trimmed(), withoutComment(line.slice((colon + 1)..<text.length)).trimmed())
    }

    private static func withoutComment(_ text: MappedText) -> MappedText {
        let units = Array(text.text.utf16)
        var quote: UInt16?
        var previous: UInt16 = 0x20
        for (position, unit) in units.enumerated() {
            if let open = quote {
                if unit == open { quote = nil }
            } else if unit == 0x22 || unit == 0x27, [0x20, 0x09, 0x5B, 0x2C].contains(previous) {
                quote = unit
            } else if unit == 0x23, previous == 0x20 || previous == 0x09 {
                return text.slice(0..<position)
            }
            previous = unit
        }
        return text
    }

    private static func lines(of source: String) -> [MappedText] {
        var offset = 0
        let text = source[...].utf16
        let lines = text.split(separator: 0x0A, omittingEmptySubsequences: false).map { line in
            defer { offset += line.count + 1 }
            let content = line.last == 0x0D ? line.dropLast() : line
            return MappedText(content, at: offset)
        }
        let body = lines.dropFirst()
        let end = body.lastIndex { ["---", "..."].contains($0.trimmed().text) } ?? body.endIndex
        return Array(body[..<end])
    }

    private static func firstLineEnd(of source: String) -> Int {
        min(source.utf16.count, (source.utf16.firstIndex(of: 0x0A).map { source.utf16.distance(from: source.startIndex, to: $0) } ?? 0) + 1)
    }

    private static func value(_ text: MappedText) -> MappedText? {
        guard let first = text.text.unicodeScalars.first else { return text }
        switch first {
        case "\"", "'": return unquoted(text)
        case "[": return list(text)
        case "|", ">", "&", "*", "!", "{", "%", "@", "`", "]", "}", ",", "#": return nil
        case "-", "?", ":": return text.text.utf16.count == 1 || text.text.dropFirst().first == " " ? nil : text
        default: return text
        }
    }

    private static func unquoted(_ text: MappedText) -> MappedText? {
        let units = Array(text.text.utf16)
        let quote = units[0]
        let backslash: UInt16 = 0x5C
        var result = MappedText(end: text.sourceOffset(at: 1))
        var position = 1
        while position < units.count {
            let next = position + 1 < units.count ? units[position + 1] : nil
            if units[position] == quote, quote != 0x27 || next != quote {
                guard position == units.count - 1 else { return nil }
                return result.ending(at: text.sourceOffset(at: position))
            }
            let isEscape = quote == 0x27 ? units[position] == quote : units[position] == backslash
            if isEscape {
                guard next == quote || next == backslash else { return nil }
                position += 1
            }
            let isPair = UTF16.isLeadSurrogate(units[position]) && next.map(UTF16.isTrailSurrogate) == true
            let length = isPair ? 2 : 1
            result.append(text.slice(position..<(position + length)))
            position += length
        }
        return nil
    }

    private static func list(_ text: MappedText) -> MappedText? {
        let units = Array(text.text.utf16)
        guard units.count > 1, units.last == 0x5D else { return nil }
        let comma: UInt16 = 0x2C
        var items: [Range<Int>] = []
        var start = 1
        var quote: UInt16?
        for position in 1..<(units.count - 1) {
            let unit = units[position]
            if let open = quote {
                if unit == open { quote = nil }
            } else if unit == 0x22 || unit == 0x27, text.slice(start..<position).trimmed().isEmpty {
                quote = unit
            } else if unit == comma {
                items.append(start..<position)
                start = position + 1
            } else if [0x5B, 0x5D, 0x7B, 0x7D].contains(unit) {
                return nil
            }
        }
        items.append(start..<(units.count - 1))
        if text.slice(items[items.count - 1]).trimmed().isEmpty { items.removeLast() }
        var result = MappedText(end: text.sourceOffset(at: 1))
        for (index, item) in items.enumerated() {
            let item = text.slice(item).trimmed()
            let isQuoted = item.text.hasPrefix("\"") || item.text.hasPrefix("'")
            guard !item.isEmpty, let value = isQuoted ? unquoted(item) : item else { return nil }
            if index > 0 { result.append(MappedText(end: result.end).separator(", ")) }
            result.append(value)
        }
        return result
    }
}

private struct Dates {
    let locale: Locale
    let timeZone: TimeZone

    func formatted(_ value: MappedText) -> MappedText {
        let pattern = /(\d{4})-(\d{2})-(\d{2})(?:[Tt ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)? ?(Z|z|[+-]\d{2}:?\d{2})?)?/
        guard let match = value.text.wholeMatch(of: pattern) else { return value }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = match.7.flatMap { zone(String($0)) } ?? .gmt
        var components = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
        if let hour = match.4, let minute = match.5 {
            components.hour = Int(hour)
            components.minute = Int(minute)
            components.second = match.6.flatMap { Int($0) } ?? 0
        }
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return value }
        let time: Date.FormatStyle.TimeStyle = match.4 == nil ? .omitted : .shortened
        let shownZone = match.7 == nil ? TimeZone.gmt : timeZone
        return value.showing(date.formatted(Date.FormatStyle(date: .long, time: time, locale: locale, timeZone: shownZone)))
    }

    private func zone(_ text: String) -> TimeZone? {
        guard text.lowercased() != "z" else { return .gmt }
        let digits = text.dropFirst().filter(\.isNumber)
        guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)) else { return nil }
        let seconds = (hours * 60 + minutes) * 60
        return TimeZone(secondsFromGMT: text.hasPrefix("-") ? -seconds : seconds)
    }
}

extension MappedText {
    fileprivate func ending(at offset: Int) -> MappedText {
        var text = self
        text.end = offset
        return text
    }

    fileprivate func separator(_ text: String) -> MappedText {
        var separator = self
        separator.text = text
        separator.offsets = Array(repeating: end, count: text.utf16.count)
        return separator
    }
}
