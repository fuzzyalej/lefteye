import AppKit

final class TypesetText {
    struct Line {
        let range: NSRange
        let width: CGFloat
        let inset: CGFloat
        let top: CGFloat
        let height: CGFloat
    }

    enum Alignment {
        case start, center, end
    }

    private struct Unit {
        let start: Int
        let visibleEnd: Int
        let end: Int
        let endsLine: Bool
    }

    private static let tolerance: CGFloat = 0.01
    private static let shortestTail = 3
    private static let codeBreakCharacters = Set(".:,;(/_-=&?".utf16)

    let text: NSAttributedString
    let lineHeight: CGFloat
    let baseline: CGFloat
    var continuationIndent: CGFloat = 0
    private let hasImages: Bool
    private let hasLineBreaks: Bool
    private var cached: (width: CGFloat, lines: [Line])?
    private lazy var plainWidth = makeFullWidth(imageWidth: .greatestFiniteMagnitude)

    init(_ text: NSAttributedString, lineHeight: CGFloat, baseline: CGFloat) {
        self.text = text
        self.lineHeight = lineHeight
        self.baseline = baseline
        hasImages = text.hasImages
        hasLineBreaks = (text.string as NSString).rangeOfCharacter(from: .lineSeparators).location != NSNotFound
    }

    var isEmpty: Bool { text.length == 0 }

    var fullWidth: CGFloat {
        plainWidth
    }

    func minimumWidth(imageWidth: CGFloat) -> CGFloat {
        guard !isEmpty else { return 0 }
        let sums = advanceSums(imageWidth: imageWidth)
        return units().map { sums[$0.visibleEnd] - sums[$0.start] + inset(at: $0.start) }.max() ?? 0
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard !fitsOnOneLine(width) else { return lineHeight }
        return lines(forWidth: width).last.map { $0.top + $0.height } ?? lineHeight
    }

    func firstLineHeight(forWidth width: CGFloat) -> CGFloat {
        guard hasImages else { return lineHeight }
        return lines(forWidth: width).first?.height ?? lineHeight
    }

    func lines(forWidth width: CGFloat) -> [Line] {
        if let cached, cached.width == width { return cached.lines }
        let lines = makeLines(width)
        cached = (width, lines)
        return lines
    }

    func forgetLines() {
        cached = nil
        if hasImages { plainWidth = makeFullWidth(imageWidth: .greatestFiniteMagnitude) }
    }

    private func fitsOnOneLine(_ width: CGFloat) -> Bool {
        !hasImages && !hasLineBreaks && fullWidth <= width + Self.tolerance
    }

    private func makeFullWidth(imageWidth: CGFloat) -> CGFloat {
        guard !isEmpty else { return 0 }
        let sums = advanceSums(imageWidth: imageWidth)
        guard hasLineBreaks else {
            return sums[text.string.visibleLength(in: 0..<text.length)] + inset(at: 0)
        }
        return makeLines(.greatestFiniteMagnitude).map(\.width).max() ?? 0
    }

    private func makeLines(_ width: CGFloat) -> [Line] {
        guard !isEmpty else { return [Line(range: NSRange(), width: 0, inset: 0, top: 0, height: lineHeight)] }
        let sums = advanceSums(imageWidth: width)
        if !hasLineBreaks {
            let end = text.string.visibleLength(in: 0..<text.length)
            let full = sums[end] + inset(at: 0)
            if full <= width + Self.tolerance { return stacked([(0..<text.length, full, inset(at: 0))], width) }
        }
        var lines: [(Range<Int>, CGFloat, CGFloat)] = []
        var start = 0
        var end = 0
        var visibleEnd = 0
        func available() -> CGFloat { width - inset(at: start) - (lines.isEmpty ? 0 : continuationIndent) + Self.tolerance }
        func finish() {
            lines.append((start..<end, sums[visibleEnd] - sums[start] + inset(at: start), inset(at: start)))
            start = end
            visibleEnd = end
        }
        for unit in units() {
            if unit.visibleEnd == unit.start, !unit.endsLine, end == start, let last = lines.popLast() {
                lines.append((last.0.lowerBound..<unit.end, last.1, last.2))
                start = unit.end
                end = unit.end
                visibleEnd = unit.end
                continue
            }
            if sums[unit.visibleEnd] - sums[start] > available(), end > start { finish() }
            while sums[unit.visibleEnd] - sums[start] > available() {
                let fitting = keepingATail(clusterBreak(from: start, to: unit.visibleEnd, sums, available()), from: start, to: unit.visibleEnd)
                guard fitting < unit.visibleEnd else { break }
                end = fitting
                visibleEnd = fitting
                finish()
            }
            end = unit.end
            visibleEnd = unit.visibleEnd
            if unit.endsLine { finish() }
        }
        if end > start || lines.isEmpty { finish() }
        return stacked(lines, width)
    }

    private func stacked(_ lines: [(range: Range<Int>, width: CGFloat, inset: CGFloat)], _ width: CGFloat) -> [Line] {
        var top: CGFloat = 0
        return lines.map { line in
            let range = NSRange(line.range)
            let height = max(lineHeight, hasImages ? text.tallestImage(in: range, imageWidth: width) : 0)
            defer { top += height }
            return Line(range: range, width: line.width, inset: line.inset, top: top, height: height)
        }
    }

    private func keepingATail(_ fitting: Int, from start: Int, to end: Int) -> Int {
        let string = text.string as NSString
        func clusters(_ range: Range<Int>) -> Int {
            var count = 0
            var position = range.lowerBound
            while position < range.upperBound {
                position = NSMaxRange(string.rangeOfComposedCharacterSequence(at: position))
                count += 1
            }
            return count
        }
        guard fitting < end, clusters(fitting..<end) < Self.shortestTail, clusters(start..<fitting) > 2 * Self.shortestTail else { return fitting }
        var position = fitting
        while clusters(position..<end) < Self.shortestTail {
            position = string.rangeOfComposedCharacterSequence(at: position - 1).location
        }
        return position
    }

    private func clusterBreak(from start: Int, to end: Int, _ sums: [CGFloat], _ width: CGFloat) -> Int {
        let string = text.string as NSString
        var position = start
        while position < end {
            let next = NSMaxRange(string.rangeOfComposedCharacterSequence(at: position))
            if sums[min(next, end)] - sums[start] > width, position > start { break }
            position = min(next, end)
        }
        return position
    }

    private func inset(at location: Int) -> CGFloat {
        guard location < text.length, let code = text.attribute(.inlineCode, at: location, effectiveRange: nil) as? InlineCodeStyle else {
            return 0
        }
        return code.style.padX
    }

    private func advanceSums(imageWidth: CGFloat) -> [CGFloat] {
        let line = ParagraphTypesetter(text, imageWidth: imageWidth).line(NSRange(location: 0, length: text.length))
        var sums = [CGFloat](repeating: 0, count: text.length + 1)
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var advances = [CGSize](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetAdvances(run, CFRange(), &advances)
            CTRunGetStringIndices(run, CFRange(), &indices)
            for (index, advance) in zip(indices, advances) { sums[index + 1] += advance.width }
        }
        for index in 1..<sums.count { sums[index] += sums[index - 1] }
        return sums
    }

    private func units() -> [Unit] {
        let string = text.string
        let full = CFRange(location: 0, length: text.length)
        let tokenizer = CFStringTokenizerCreate(nil, string as CFString, full, kCFStringTokenizerUnitLineBreak, nil)
        var ends: [Int] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let end = range.location + range.length
            ends += codeBreaks(in: range.location..<end)
            if end == text.length || !isInsideCode(end, where: { $0 <= $1.unbrokenLength }) { ends.append(end) }
        }
        if ends.last != text.length { ends.append(text.length) }
        var start = 0
        return ends.map { end in
            defer { start = end }
            let last = (string as NSString).character(at: end - 1)
            return Unit(start: start, visibleEnd: string.visibleLength(in: start..<end), end: end, endsLine: last.isLineBreak)
        }
    }

    private func codeBreaks(in range: Range<Int>) -> [Int] {
        guard range.count > 1 else { return [] }
        let string = text.string as NSString
        return range.dropFirst().filter { location in
            Self.codeBreakCharacters.contains(string.character(at: location - 1))
                && !Self.codeBreakCharacters.contains(string.character(at: location))
                && isInsideCode(location, where: { $0 > $1.unbrokenLength })
        }
    }

    private func isInsideCode(_ location: Int, where isWanted: (Int, Theme.InlineCode) -> Bool) -> Bool {
        var range = NSRange()
        let full = NSRange(location: 0, length: text.length)
        guard let code = text.attribute(.inlineCode, at: location, longestEffectiveRange: &range, in: full) as? InlineCodeStyle else {
            return false
        }
        return range.location < location && isWanted(range.length, code.style)
    }
}

extension TypesetText {
    struct Frame {
        let width: CGFloat
        var alignment = Alignment.start
        var isMirrored = false
    }

    func drawnLines(in frame: Frame) -> [DrawnTextLine] {
        guard !isEmpty else { return [] }
        let typesetter = ParagraphTypesetter(text, imageWidth: frame.width)
        return lines(forWidth: frame.width).enumerated().map { index, line in
            DrawnTextLine(
                line.range, of: typesetter, left: left(of: line, at: index, in: frame), top: line.top, height: line.height,
                baseline: baseline + (line.height - lineHeight) / 2, inset: line.inset)
        }
    }

    func index(at point: CGPoint, in frame: Frame) -> Int {
        let lines = lines(forWidth: frame.width)
        guard !isEmpty, let position = lines.lastIndex(where: { $0.top <= point.y }) ?? lines.indices.first else { return 0 }
        let line = lines[position]
        let typeset = ParagraphTypesetter(text, imageWidth: frame.width).line(line.range)
        let x = point.x - left(of: line, at: position, in: frame) - line.inset
        let index = CTLineGetStringIndexForPosition(typeset, CGPoint(x: x, y: 0))
        let range = line.range.location..<NSMaxRange(line.range)
        let end = position == lines.count - 1 ? range.upperBound : text.string.visibleLength(in: range)
        return index == kCFNotFound ? line.range.location : min(max(index, range.lowerBound), end)
    }

    private func left(of line: Line, at index: Int, in frame: Frame) -> CGFloat {
        let indent = index > 0 ? continuationIndent : 0
        let free = frame.width - line.width
        return switch (frame.alignment, frame.isMirrored) {
        case (.center, _): free / 2
        case (.start, false): indent
        case (.start, true): free - indent
        case (.end, false): free
        case (.end, true): 0
        }
    }
}

extension CharacterSet {
    fileprivate static let lineSeparators = CharacterSet(charactersIn: "\n\u{2028}")
}

extension unichar {
    var isLineBreak: Bool { self == 0x0A || self == 0x2028 }
    var isBlank: Bool { self == 0x20 || self == 0x09 || isLineBreak }
}

extension String {
    fileprivate func visibleLength(in range: Range<Int>) -> Int {
        let text = self as NSString
        var end = range.upperBound
        while end > range.lowerBound, text.character(at: end - 1).isBlank { end -= 1 }
        return end
    }
}
