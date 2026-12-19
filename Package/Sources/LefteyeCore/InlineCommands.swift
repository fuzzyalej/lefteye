extension EditCommands {
    public static func toggleStrong(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        InlineMarker(SourceLines(source, blocks: blocks), selection: selection, length: 2).toggled()
    }

    public static func toggleEmphasis(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        InlineMarker(SourceLines(source, blocks: blocks), selection: selection, length: 1).toggled()
    }

    public static func insertLink(source: String, selection: Range<Int>, blocks: SourceBlocks? = nil) -> Result? {
        LinkMarker(SourceLines(source, blocks: blocks), selection: selection).toggled()
    }
}

struct InlineSegment {
    let line: SourceLines.Line
    let range: Range<Int>

    var start: Int { line.start + range.lowerBound }
    var end: Int { line.start + range.upperBound }
    var units: ArraySlice<UInt16> { line.units[range] }
}

extension SourceLines {
    func inlineSegments(in selection: Range<Int>) -> [InlineSegment] {
        lines(from: selection.lowerBound, through: selection.upperBound).flatMap { line in
            inlineAreas(of: line).compactMap { area -> InlineSegment? in
                var lower = max(selection.lowerBound - line.start, area.lowerBound)
                var upper = min(selection.upperBound - line.start, area.upperBound)
                while lower < upper, MarkdownLine.isSpace(line.units[lower]) { lower += 1 }
                while upper > lower, MarkdownLine.isSpace(line.units[upper - 1]) { upper -= 1 }
                return lower < upper ? InlineSegment(line: line, range: lower..<upper) : nil
            }
        }
    }

    func inlineArea(at offset: Int) -> (line: Line, area: Range<Int>)? {
        let line = line(at: offset)
        let caret = offset - line.start
        guard let area = inlineAreas(of: line).first(where: { $0.lowerBound <= caret && caret <= $0.upperBound }) else { return nil }
        return (line, area)
    }

    func word(at offset: Int, in area: Range<Int>, of line: Line) -> Range<Int>? {
        guard let word = Words.range(in: line.text, at: offset - line.start)?.clamped(to: area), !word.isEmpty else { return nil }
        return word
    }
}

struct InlineMarker {
    private static let characters = [UInt16(UInt8(ascii: "*")), UInt16(UInt8(ascii: "_"))]

    private struct Markers {
        let left: Range<Int>
        let right: Range<Int>
    }

    private struct Segment {
        let base: InlineSegment
        var markers: Markers?

        var line: SourceLines.Line { base.line }
        var range: Range<Int> { base.range }
        var start: Int { base.start }
        var end: Int { base.end }
    }

    private struct Runs {
        let before: Int
        let opening: Int
        let closing: Int
        let after: Int
    }

    let lines: SourceLines
    let selection: Range<Int>
    let length: Int

    init(_ lines: SourceLines, selection: Range<Int>, length: Int) {
        self.lines = lines
        self.selection = selection
        self.length = length
    }

    func toggled() -> EditCommands.Result? {
        if selection.isEmpty {
            guard let (line, area) = lines.inlineArea(at: selection.lowerBound) else { return nil }
            let caret = selection.lowerBound - line.start
            guard let word = lines.word(at: selection.lowerBound, in: area, of: line) else { return toggledEmpty(line, at: caret) }
            let segment = state(of: Segment(base: InlineSegment(line: line, range: word)))
            let edits = edits(for: [segment], removing: segment.markers != nil)
            guard let edit = edits.edit(in: lines) else { return nil }
            let moved = edits.moved(selection.lowerBound, stickingAfter: caret != word.upperBound)
            return (edit, moved..<moved)
        }
        let segments = lines.inlineSegments(in: selection).map { state(of: Segment(base: $0)) }
        guard let first = segments.first, let last = segments.last else { return nil }
        let removing = segments.allSatisfy { $0.markers != nil }
        let edits = edits(for: segments, removing: removing)
        guard let edit = edits.edit(in: lines) else { return nil }
        let start = removing ? max(first.start, first.markers?.left.upperBound ?? first.start) : first.start
        let end = removing ? min(last.end, last.markers?.right.lowerBound ?? last.end) : last.end
        let lower = edits.moved(start, stickingAfter: true)
        let upper = edits.moved(end, stickingAfter: false)
        return (edit, lower..<max(lower, upper))
    }

    private func toggledEmpty(_ line: SourceLines.Line, at caret: Int) -> EditCommands.Result {
        let segment = state(of: Segment(base: InlineSegment(line: line, range: caret..<caret)))
        let position = line.start + caret
        if let markers = segment.markers {
            let range = markers.left.lowerBound..<markers.right.upperBound
            return (SourceEdit(range: range, replacement: ""), range.lowerBound..<range.lowerBound)
        }
        let markers = String(repeating: "*", count: 2 * length)
        return (SourceEdit(range: position..<position, replacement: markers), (position + length)..<(position + length))
    }

    private func state(of segment: Segment) -> Segment {
        let units = segment.line.units
        let range = segment.range
        let text = units[range]
        let runs = Self.characters.map { character in
            let opening = text.prefix { $0 == character }.count
            let isText = opening < text.count
            return Runs(
                before: units[..<range.lowerBound].reversed().prefix { $0 == character }.count,
                opening: isText ? opening : 0,
                closing: isText ? text.reversed().prefix { $0 == character }.count : 0,
                after: units[range.upperBound...].prefix { $0 == character }.count)
        }
        var result = segment
        for runs in runs {
            if isOn(min(runs.before, runs.after)) {
                result.markers = Markers(left: (segment.start - length)..<segment.start, right: segment.end..<(segment.end + length))
                return result
            }
            if isOn(min(runs.opening, runs.closing)) {
                result.markers = Markers(left: segment.start..<(segment.start + length), right: (segment.end - length)..<segment.end)
                return result
            }
        }
        for runs in runs where isOn(min(runs.before + runs.opening, runs.closing + runs.after)) {
            let left = segment.start + runs.opening
            let right = segment.end - runs.closing
            result.markers = Markers(left: (left - length)..<left, right: right..<(right + length))
            return result
        }
        return result
    }

    private func isOn(_ run: Int) -> Bool {
        length == 2 ? run >= 2 : run == 1 || run >= 3
    }

    private func edits(for segments: [Segment], removing: Bool) -> SourceEdits {
        var edits = SourceEdits()
        let marker = [UInt16](repeating: Self.characters[0], count: length)
        for segment in segments {
            switch (removing, segment.markers) {
            case (true, let markers?):
                edits.add(markers.left, [])
                edits.add(markers.right, [])
            case (false, nil):
                edits.add(segment.start..<segment.start, marker)
                edits.add(segment.end..<segment.end, marker)
            default:
                continue
            }
        }
        return edits
    }
}

struct LinkMarker {
    struct Span {
        let open: Int
        let text: Range<Int>
        let destination: Range<Int>
        let close: Int
        let isImage: Bool

        func overlaps(_ range: Range<Int>) -> Bool {
            range.lowerBound < close && open < range.upperBound
        }

        func holds(_ range: Range<Int>) -> Bool {
            open <= range.lowerBound && range.upperBound <= close
        }

        func isEmpty(in units: [UInt16]) -> Bool {
            !isImage && units[destination].allSatisfy(MarkdownLine.isSpace)
        }
    }

    private static let openBracket = UInt16(UInt8(ascii: "["))
    private static let closeBracket = UInt16(UInt8(ascii: "]"))
    private static let openParenthesis = UInt16(UInt8(ascii: "("))
    private static let closeParenthesis = UInt16(UInt8(ascii: ")"))
    private static let exclamation = UInt16(UInt8(ascii: "!"))

    let lines: SourceLines
    let selection: Range<Int>

    init(_ lines: SourceLines, selection: Range<Int>) {
        self.lines = lines
        self.selection = selection
    }

    func toggled() -> EditCommands.Result? {
        if selection.isEmpty { return toggledAtCaret() }
        let found = lines.inlineSegments(in: selection).map { segment in
            (segment, Self.spans(in: segment.line.units).filter { $0.overlaps(segment.range) })
        }
        guard !found.isEmpty else { return nil }
        let empty = found.compactMap { segment, spans -> (InlineSegment, Span)? in
            guard spans.count == 1, spans[0].holds(segment.range), spans[0].isEmpty(in: segment.line.units) else { return nil }
            return (segment, spans[0])
        }
        if empty.count == found.count { return unwrapped(empty.map { ($0.0.line, $0.1) }) }
        return wrapped(found.filter { $0.1.isEmpty }.map(\.0))
    }

    private func toggledAtCaret() -> EditCommands.Result? {
        guard let (line, area) = lines.inlineArea(at: selection.lowerBound) else { return nil }
        let caret = selection.lowerBound - line.start
        if let span = Self.spans(in: line.units).first(where: { $0.open < caret && caret < $0.close }) {
            return span.isEmpty(in: line.units) ? unwrapped([(line, span)]) : nil
        }
        guard let word = lines.word(at: selection.lowerBound, in: area, of: line) else {
            let position = line.start + caret
            return (SourceEdit(range: position..<position, replacement: "[]()"), (position + 1)..<(position + 1))
        }
        return wrapped([InlineSegment(line: line, range: word)])
    }

    private func wrapped(_ segments: [InlineSegment]) -> EditCommands.Result? {
        guard let first = segments.first, let last = segments.last else { return nil }
        var edits = SourceEdits()
        var caret: Int?
        for segment in segments {
            let isAddress = Words.isAddress(String(decoding: segment.units, as: UTF16.self))
            edits.add(segment.start..<segment.start, Array((isAddress ? "[](" : "[").utf16))
            caret = caret ?? edits.moved(segment.start, stickingAfter: false) + 1 + (isAddress ? 0 : segment.range.count + 2)
            edits.add(segment.end..<segment.end, Array((isAddress ? ")" : "]()").utf16))
        }
        guard let edit = edits.edit(in: lines), let caret else { return nil }
        if segments.count == 1 { return (edit, caret..<caret) }
        return (edit, first.start..<edits.moved(last.end, stickingAfter: true))
    }

    private func unwrapped(_ links: [(line: SourceLines.Line, span: Span)]) -> EditCommands.Result? {
        var edits = SourceEdits()
        var seen = Set<Int>()
        for (line, span) in links where seen.insert(line.start + span.open).inserted {
            edits.add((line.start + span.open)..<(line.start + span.text.lowerBound), [])
            edits.add((line.start + span.text.upperBound)..<(line.start + span.close), [])
        }
        guard let edit = edits.edit(in: lines), let first = links.first, let last = links.last else { return nil }
        let lower = edits.moved(first.line.start + first.span.text.lowerBound, stickingAfter: true)
        let upper = edits.moved(last.line.start + last.span.text.upperBound, stickingAfter: false)
        return (edit, lower..<max(lower, upper))
    }

    static func spans(in units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        var index = 0
        while index < units.count {
            if units[index] == .backslash {
                index += 2
                continue
            }
            if units[index] == openBracket, let span = span(in: units, at: index) {
                spans.append(span)
                index = span.close
                continue
            }
            index += 1
        }
        return spans
    }

    private static func span(in units: [UInt16], at bracket: Int) -> Span? {
        guard let textEnd = matching(closeBracket, opening: openBracket, in: units, from: bracket),
            textEnd + 1 < units.count, units[textEnd + 1] == openParenthesis,
            let end = matching(closeParenthesis, opening: openParenthesis, in: units, from: textEnd + 1)
        else { return nil }
        let isImage = bracket > 0 && units[bracket - 1] == exclamation
        return Span(
            open: isImage ? bracket - 1 : bracket, text: (bracket + 1)..<textEnd, destination: (textEnd + 2)..<end, close: end + 1,
            isImage: isImage)
    }

    private static func matching(_ closing: UInt16, opening: UInt16, in units: [UInt16], from start: Int) -> Int? {
        var depth = 0
        var index = start
        while index < units.count {
            switch units[index] {
            case .backslash:
                index += 1
            case opening:
                depth += 1
            case closing:
                depth -= 1
                if depth == 0 { return index }
            default:
                break
            }
            index += 1
        }
        return nil
    }
}

enum Words {
    static func range(in text: Substring, at offset: Int) -> Range<Int>? {
        var characters: [(range: Range<Int>, character: Character)] = []
        var position = 0
        for character in text {
            let width = character.utf16.count
            characters.append((position..<(position + width), character))
            position += width
        }
        let isWord = characters.indices.map { index in
            isWordCharacter(characters[index].character)
                || isJoiner(characters[index].character) && index > 0 && index < characters.count - 1
                    && isWordCharacter(characters[index - 1].character) && isWordCharacter(characters[index + 1].character)
        }
        guard let touched = characters.indices.first(where: { isWord[$0] && characters[$0].range.contains(offset) })
            ?? characters.indices.last(where: { isWord[$0] && characters[$0].range.upperBound == offset })
        else { return nil }
        var first = touched
        var last = touched
        while first > 0, isWord[first - 1] { first -= 1 }
        while last < characters.count - 1, isWord[last + 1] { last += 1 }
        return characters[first].range.lowerBound..<characters[last].range.upperBound
    }

    static func isAddress(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return ["http://", "https://", "mailto:"].contains { lowered.hasPrefix($0) } && !text.contains { $0.isWhitespace }
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character.unicodeScalars.first?.properties.generalCategory == .nonspacingMark
    }

    private static func isJoiner(_ character: Character) -> Bool {
        ["'", "\u{2019}", "-"].contains(character)
    }
}
