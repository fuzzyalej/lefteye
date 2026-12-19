public struct BlockSplice: Equatable, Sendable {
    public let start: Int
    public let oldEnd: Int
    public let newEnd: Int

    public var growth: Int { newEnd - oldEnd }
}

extension RenderedBlock {
    static let shortestSpliced = 64 * 1024
    private static let longestPrefixScan = 64

    func spliced(_ old: Range<Int>, with replacement: String, removed: String) -> (block: RenderedBlock, splice: BlockSplice)? {
        guard isActive, old.lowerBound >= 0, old.upperBound <= text.utf16.count, removed.utf16.count == old.count,
            Self.isPlain(replacement, allowingLines: true), Self.isPlain(removed, allowingLines: true)
        else { return nil }
        let isInContent = Self.isPlain(replacement) && Self.isPlain(removed)
            && startsAfterContent(old.lowerBound) && endsBeforeContent(old.upperBound)
        guard isInContent || takesLines(at: old) else { return nil }
        let inserted = Array(replacement.utf16)
        let growth = inserted.count - old.count
        let count = text.utf16.count
        guard (count >= LongLines.shortestText) == (count + growth >= LongLines.shortestText) else { return nil }
        let newSource = source.replacingUnits(in: old, with: replacement)
        var changed = old.lowerBound..<(old.lowerBound + inserted.count)
        var newText: String
        var newBreaks = breaks
        if count >= LongLines.shortestText {
            let rebroken = rebreaking(old, with: inserted)
            changed = rebroken.changed
            newBreaks = rebroken.breaks
            newText = text.replacingUnits(in: changed.lowerBound..<(changed.upperBound - growth), with: rebroken.middle)
        } else {
            newText = text.replacingUnits(in: old, with: replacement)
        }
        let map = map.identity(splicing: replacement, source: newSource, text: newText, count: count + growth)
        let range = block.range.lowerBound..<(block.range.upperBound + growth)
        let spliced = RenderedBlock(
            block: Block(kind: block.kind, containers: block.containers, range: range), source: newSource, text: newText,
            runs: Self.splicing(runs, old, insertedCount: inserted.count), map: map, isActive: true, breaks: newBreaks,
            isProvisional: isProvisional || !hasExactSplices)
        let splice = BlockSplice(
            start: min(changed.lowerBound, old.lowerBound), oldEnd: max(changed.upperBound - growth, old.upperBound),
            newEnd: max(changed.upperBound, old.lowerBound + inserted.count))
        return (spliced, splice)
    }

    func splice(from old: RenderedBlock) -> BlockSplice? {
        guard isActive, old.isActive, block.kind == old.block.kind, block.containers == old.block.containers,
            block.range.count >= Self.shortestSpliced, old.block.range.count >= Self.shortestSpliced
        else { return nil }
        let shared = text.sharedUnits(with: old.text)
        let growth = block.range.count - old.block.range.count
        var changes: [Range<Int>] = []
        if shared.prefix < block.range.count - shared.suffix || shared.prefix < old.block.range.count - shared.suffix {
            changes.append(shared.prefix..<(block.range.count - shared.suffix))
        }
        let count = min(runs.count, old.runs.count)
        var first = 0
        while first < count, runs[first] == old.runs[first] { first += 1 }
        var last = 0
        while last < count - first {
            let new = runs[runs.count - 1 - last]
            let previous = old.runs[old.runs.count - 1 - last]
            guard new.styles == previous.styles, new.range == previous.range.shifted(by: growth) else { break }
            last += 1
        }
        let newRuns = runs[first..<(runs.count - last)]
        let oldRuns = old.runs[first..<(old.runs.count - last)]
        if let lower = newRuns.first, let upper = newRuns.last { changes.append(lower.range.lowerBound..<upper.range.upperBound) }
        if let lower = oldRuns.first, let upper = oldRuns.last {
            changes.append(lower.range.lowerBound..<max(lower.range.lowerBound, upper.range.upperBound + growth))
        }
        guard let start = changes.map(\.lowerBound).min(), let end = changes.map(\.upperBound).max() else { return nil }
        let newEnd = max(start, end, start + growth)
        return BlockSplice(start: start, oldEnd: newEnd - growth, newEnd: newEnd)
    }

    private var hasExactSplices: Bool {
        switch block.kind {
        case .code, .table: true
        default: false
        }
    }

    private static func isPlain(_ text: String, allowingLines: Bool = false) -> Bool {
        !text.utf8.contains { $0 == .carriageReturn || $0 == 0 || !allowingLines && $0 == .lineFeed }
    }

    private func takesLines(at old: Range<Int>) -> Bool {
        guard block.containers.isEmpty, old.lowerBound > 0, old.upperBound < source.utf16.count else { return false }
        switch block.kind {
        case .table: return runs.isEmpty
        case .code:
            let units = source.utf16
            guard let first = units.first, first == .backtick || first == .tilde, let opening = units.firstIndex(of: .newline),
                let closing = units.lastIndex(of: .newline)
            else { return false }
            return units.distance(from: units.startIndex, to: opening) + 1 < old.lowerBound
                && old.upperBound <= units.distance(from: units.startIndex, to: closing)
        default: return false
        }
    }

    private func startsAfterContent(_ offset: Int) -> Bool {
        let all = source.utf16
        let end = all.index(source.startIndex, offsetBy: offset)
        var units = all[all.index(end, offsetBy: -min(offset, Self.longestPrefixScan))..<end]
        var position = offset
        while let unit = units.popLast() {
            position -= 1
            if unit == .newline { return false }
            if unit == .space || unit == .tab || isSymbol(at: position) { continue }
            return true
        }
        return false
    }

    private func endsBeforeContent(_ offset: Int) -> Bool {
        let start = source.utf16.index(source.startIndex, offsetBy: offset)
        let rest = source.utf16[start...]
        var scanned = 0
        for unit in rest {
            if unit == .newline || scanned == Self.longestPrefixScan { return false }
            if unit == .space || unit == .tab || unit == .backslash {
                scanned += 1
                continue
            }
            return true
        }
        return true
    }

    private func isSymbol(at position: Int) -> Bool {
        let index = runs.partitionPoint { $0.range.upperBound <= position }
        guard index < runs.count, runs[index].range.contains(position) else { return false }
        return runs[index].styles.contains(.symbol)
    }

    private static func splicing(_ runs: [Run], _ old: Range<Int>, insertedCount: Int) -> [Run] {
        let growth = insertedCount - old.count
        let insertion = old.lowerBound..<(old.lowerBound + insertedCount)
        func start(_ offset: Int) -> Int {
            offset < old.lowerBound ? offset : offset >= old.upperBound ? offset + growth : insertion.upperBound
        }
        func end(_ offset: Int) -> Int {
            offset <= old.lowerBound ? offset : offset > old.upperBound ? offset + growth : old.lowerBound
        }
        func ownsInsertion(_ run: Run) -> Bool {
            let range = run.range
            if range.lowerBound < old.lowerBound, old.upperBound < range.upperBound { return true }
            guard !run.styles.contains(.symbol) else { return false }
            if old.isEmpty { return range.lowerBound < old.lowerBound && range.upperBound == old.lowerBound }
            return range.lowerBound <= old.lowerBound && old.lowerBound < range.upperBound
        }
        let first = runs.partitionPoint { $0.range.upperBound < old.lowerBound }
        var spliced = Array(runs[..<first])
        spliced.reserveCapacity(runs.count + 1)
        var isOwned = false
        for run in runs[first...] {
            guard run.range.lowerBound <= old.upperBound else {
                spliced.append(Run(range: run.range.shifted(by: growth), styles: run.styles))
                continue
            }
            var range = start(run.range.lowerBound)..<max(start(run.range.lowerBound), end(run.range.upperBound))
            if !isOwned, ownsInsertion(run) {
                isOwned = true
                range = min(range.lowerBound, insertion.lowerBound)..<max(range.upperBound, insertion.upperBound)
            }
            guard !range.isEmpty else { continue }
            spliced.append(Run(range: range, styles: run.styles))
        }
        return spliced
    }

    private func rebreaking(_ old: Range<Int>, with inserted: [UInt16]) -> (changed: Range<Int>, middle: String, breaks: [Int]) {
        let growth = inserted.count - old.count
        let insertionEnd = old.lowerBound + inserted.count
        let start = restart(before: old.lowerBound)
        var units = SplicedUnits(text: text, breaks: breaks, from: start, edit: old, inserted: inserted)
        var found: [Int] = []
        var position = start
        var stop = start
        var resumes = breaks.count
        searching: while true {
            switch LongLines.step(from: position, in: &units) {
            case .piece(let piece):
                if piece >= insertionEnd {
                    let index = breaks.partitionPoint { $0 < piece - growth }
                    if index < breaks.count, breaks[index] == piece - growth {
                        stop = piece
                        resumes = index
                        break searching
                    }
                }
                found.append(piece)
                position = piece + 1
            case .lineEnd(let end):
                if end < insertionEnd {
                    position = end + 1
                    continue searching
                }
                stop = end
                resumes = breaks.partitionPoint { $0 <= end - growth }
                break searching
            }
        }
        let kept = breaks.partitionPoint { $0 < start }
        let newBreaks = Array(breaks[..<kept]) + found + breaks[resumes...].map { $0 + growth }
        var middle = units.units(from: start, to: stop)
        for piece in found { middle[piece - start] = .newline }
        return (start..<stop, String(decoding: middle, as: UTF16.self), newBreaks)
    }

    private func restart(before offset: Int) -> Int {
        let last = breaks.partitionPoint { $0 < offset - 1 }
        let floor = last > 0 ? breaks[last - 1] + 1 : 0
        guard offset - 1 > floor else { return floor }
        let units = text.utf16
        let lower = units.index(text.startIndex, offsetBy: floor)
        var index = units.index(text.startIndex, offsetBy: offset - 1)
        var position = offset - 1
        while index > lower {
            index = units.index(before: index)
            position -= 1
            if units[index] == .newline { return position + 1 }
        }
        return floor
    }
}

private struct SplicedUnits: DisplayUnits {
    private static let readSize = 4_096

    private let text: String
    private let breaks: [Int]
    private let start: Int
    private var buffer: [UInt16] = []
    private var next: String.Index
    private var nextOld: Int
    private var nextBreak: Int

    init(text: String, breaks: [Int], from start: Int, edit: Range<Int>, inserted: [UInt16]) {
        self.text = text
        self.breaks = breaks
        self.start = start
        let units = text.utf16
        let lower = units.index(text.startIndex, offsetBy: start)
        let upper = units.index(lower, offsetBy: edit.lowerBound - start)
        let firstBreak = breaks.partitionPoint { $0 < start }
        buffer = Array(units[lower..<upper])
        for position in breaks[firstBreak...].prefix(while: { $0 < edit.lowerBound }) { buffer[position - start] = .space }
        buffer += inserted
        next = units.index(upper, offsetBy: edit.count)
        nextOld = edit.upperBound
        nextBreak = breaks.partitionPoint { $0 < edit.upperBound }
    }

    mutating func unit(at position: Int) -> UInt16? {
        let index = position - start
        while index >= buffer.count, next < text.endIndex { read() }
        return index < buffer.count && index >= 0 ? buffer[index] : nil
    }

    mutating func units(from lower: Int, to upper: Int) -> [UInt16] {
        _ = unit(at: upper - 1)
        return Array(buffer[(lower - start)..<(upper - start)])
    }

    private mutating func read() {
        let units = text.utf16
        let end = units.index(next, offsetBy: Self.readSize, limitedBy: text.endIndex) ?? text.endIndex
        let first = buffer.count
        buffer += units[next..<end]
        let read = buffer.count - first
        while nextBreak < breaks.count, breaks[nextBreak] < nextOld + read {
            buffer[first + breaks[nextBreak] - nextOld] = .space
            nextBreak += 1
        }
        nextOld += read
        next = end
    }
}

extension String {
    func replacingUnits(in range: Range<Int>, with replacement: some StringProtocol) -> String {
        let units = utf16
        let lower = units.index(startIndex, offsetBy: range.lowerBound)
        let upper = units.index(lower, offsetBy: range.count)
        var result = String(self[..<lower])
        result.reserveCapacity(utf8.count + replacement.utf8.count)
        result += replacement
        result += self[upper...]
        return result
    }

    func sharedUnits(with other: String) -> (prefix: Int, suffix: Int) {
        var mine = self
        var theirs = other
        return mine.withUTF8 { first in
            theirs.withUTF8 { second in
                let shortest = min(first.count, second.count)
                var prefix = 0
                while prefix < shortest, first[prefix] == second[prefix] { prefix += 1 }
                while prefix > 0, prefix < first.count, first[prefix] & 0xC0 == 0x80 { prefix -= 1 }
                var suffix = 0
                while suffix < shortest - prefix, first[first.count - 1 - suffix] == second[second.count - 1 - suffix] { suffix += 1 }
                while suffix > 0, first[first.count - suffix] & 0xC0 == 0x80 { suffix -= 1 }
                return (Self.unitCount(first[..<prefix]), Self.unitCount(first[(first.count - suffix)...]))
            }
        }
    }

    private static func unitCount(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) -> Int {
        bytes.reduce(0) { $0 + LineIndex.utf16Width(ofByte: $1) }
    }
}

extension UInt16 {
    fileprivate static let tab = UInt16(UInt8(ascii: "\t"))
    fileprivate static let backtick = UInt16(UInt8(ascii: "`"))
    fileprivate static let tilde = UInt16(UInt8(ascii: "~"))
}
