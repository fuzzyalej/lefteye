import Foundation

public struct SourceDifference: Equatable, Sendable {
    public struct Hunk: Equatable, Sendable {
        public let old: Range<Int>
        public let new: Range<Int>

        public init(old: Range<Int>, new: Range<Int>) {
            self.old = old
            self.new = new
        }
    }

    static let mostDiffWork = 100_000_000
    static let largestChangedShare = 0.5
    static let chunkLength = 4096

    public let hunks: [Hunk]
    public let edits: [SourceEdit]
    public let isRewrite: Bool
    private let removesText: [Bool]

    public var isEmpty: Bool { hunks.isEmpty }

    public init(from old: String, to new: String) {
        var old = old
        var new = new
        old.makeContiguousUTF8()
        new.makeContiguousUTF8()
        let found: LineDifference? =
            old.utf8.withContiguousStorageIfAvailable { oldBytes in
                new.utf8.withContiguousStorageIfAvailable { newBytes in LineDifference(oldBytes, newBytes) } ?? nil
            } ?? nil
        guard let found else {
            self.init(hunks: [], edits: [], isRewrite: false, removesText: [])
            return
        }
        let oldStart = old.utf16Offset(ofByte: found.prefix)
        let newStart = new.utf16Offset(ofByte: found.prefix)
        var hunks: [Hunk] = []
        var edits: [SourceEdit] = []
        for range in found.ranges {
            let oldRange = (oldStart + found.oldUnits[range.old.lowerBound])..<(oldStart + found.oldUnits[range.old.upperBound])
            let newRange = (newStart + found.newUnits[range.new.lowerBound])..<(newStart + found.newUnits[range.new.upperBound])
            let bytes = (found.prefix + found.newBytes[range.new.lowerBound])..<(found.prefix + found.newBytes[range.new.upperBound])
            hunks.append(Hunk(old: oldRange, new: newRange))
            edits.append(SourceEdit(range: oldRange, replacement: new.text(inBytes: bytes)))
        }
        let changed = hunks.reduce(0) { $0 + $1.old.count + $1.new.count }
        let total = old.utf16.count + new.utf16.count
        let isRewrite = found.isTooCostly || Double(changed) > Self.largestChangedShare * Double(total)
        self.init(hunks: hunks, edits: edits, isRewrite: isRewrite, removesText: found.removesText)
    }

    private init(hunks: [Hunk], edits: [SourceEdit], isRewrite: Bool, removesText: [Bool]) {
        self.hunks = hunks
        self.edits = edits
        self.isRewrite = isRewrite
        self.removesText = removesText
    }

    public func marks(in blocks: [RenderedBlock]) -> [ChangeMark] {
        var marks: [ChangeMark] = []
        for (hunk, removes) in zip(hunks, removesText) {
            var low = 0
            var high = blocks.count
            while low < high {
                let middle = (low + high) / 2
                if blocks[middle].block.range.upperBound <= hunk.new.lowerBound { low = middle + 1 } else { high = middle }
            }
            var touched: Range<Int>?
            var index = low
            while index < blocks.count, blocks[index].block.range.lowerBound < max(hunk.new.upperBound, hunk.new.lowerBound + 1) {
                let range = blocks[index].block.range
                if !range.isEmpty, Self.touches(hunk.new, range) {
                    touched = touched.map { min($0.lowerBound, range.lowerBound)..<max($0.upperBound, range.upperBound) } ?? range
                }
                index += 1
            }
            if let touched {
                if case .changed(let last) = marks.last, last.upperBound >= touched.lowerBound {
                    marks[marks.count - 1] = .changed(last.lowerBound..<max(last.upperBound, touched.upperBound))
                } else {
                    marks.append(.changed(touched))
                }
            } else if removes {
                let next = blocks[low...].first { $0.block.range.lowerBound >= hunk.new.lowerBound }
                marks.append(.removed(next?.block.range.lowerBound ?? hunk.new.lowerBound))
            }
        }
        return marks
    }

    private static func touches(_ hunk: Range<Int>, _ range: Range<Int>) -> Bool {
        if hunk.isEmpty { return range.lowerBound < hunk.lowerBound && hunk.lowerBound < range.upperBound }
        return hunk.lowerBound < range.upperBound && range.lowerBound < hunk.upperBound
    }

    public func newOffset(forOld offset: Int) -> Int {
        var growth = 0
        for hunk in hunks {
            if hunk.old.upperBound <= offset {
                growth += hunk.new.count - hunk.old.count
                continue
            }
            if hunk.old.lowerBound <= offset { return hunk.new.lowerBound }
            break
        }
        return offset + growth
    }

    public func changes(old range: Range<Int>) -> Bool {
        hunks.contains { hunk in
            if hunk.old.isEmpty { return range.lowerBound < hunk.old.lowerBound && hunk.old.lowerBound < range.upperBound }
            return hunk.old.lowerBound < range.upperBound && range.lowerBound < hunk.old.upperBound
                || range.isEmpty && hunk.old.contains(range.lowerBound)
        }
    }

    public func changes(new range: Range<Int>) -> Bool {
        hunks.contains { hunk in
            if hunk.new.isEmpty { return range.lowerBound < hunk.new.lowerBound && hunk.new.lowerBound < range.upperBound }
            return hunk.new.lowerBound < range.upperBound && range.lowerBound < hunk.new.upperBound
                || range.isEmpty && hunk.new.contains(range.lowerBound)
        }
    }
}

public enum ChangeMark: Equatable, Sendable {
    case changed(Range<Int>)
    case removed(Int)
}

private struct LineDifference {
    struct Lines {
        let old: Range<Int>
        let new: Range<Int>
    }

    private static let lineFeed = UInt8(ascii: "\n")

    let prefix: Int
    let ranges: [Lines]
    let oldUnits: [Int]
    let newUnits: [Int]
    let newBytes: [Int]
    let isTooCostly: Bool
    let removesText: [Bool]

    init?(_ old: UnsafeBufferPointer<UInt8>, _ new: UnsafeBufferPointer<UInt8>) {
        var prefix = Self.commonPrefix(old, new)
        guard prefix < old.count || prefix < new.count else { return nil }
        while prefix > 0, old[prefix - 1] != Self.lineFeed { prefix -= 1 }
        var suffix = Self.commonSuffix(old, new, limit: min(old.count, new.count) - prefix)
        while suffix > 0, !Self.startsLine(old, at: old.count - suffix, after: prefix) || !Self.startsLine(new, at: new.count - suffix, after: prefix) {
            suffix -= 1
        }
        self.prefix = prefix
        let oldLines = Self.lineStarts(old, from: prefix, to: old.count - suffix)
        let newLines = Self.lineStarts(new, from: prefix, to: new.count - suffix)
        oldUnits = Self.units(old, starts: oldLines)
        newUnits = Self.units(new, starts: newLines)
        newBytes = newLines.map { $0 - prefix }
        let (oldIDs, newIDs) = Self.identifiers(old, oldLines, new, newLines)
        let whole = Lines(old: 0..<oldIDs.count, new: 0..<newIDs.count)
        let isTooCostly = !Self.isSmall(oldIDs, newIDs)
        let ranges = isTooCostly ? [whole] : Self.ranges(oldIDs, newIDs)
        self.isTooCostly = isTooCostly
        self.ranges = ranges
        removesText = ranges.map { range in
            range.old.contains { line in old[oldLines[line]..<oldLines[line + 1]].contains { !Self.isBlank($0) } }
        }
    }

    private static func isBlank(_ byte: UInt8) -> Bool {
        byte == lineFeed || byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
    }

    private static func startsLine(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int, after prefix: Int) -> Bool {
        offset == bytes.count || offset <= prefix || bytes[offset - 1] == lineFeed
    }

    private static func commonPrefix(_ old: UnsafeBufferPointer<UInt8>, _ new: UnsafeBufferPointer<UInt8>) -> Int {
        let shorter = min(old.count, new.count)
        guard let oldBase = old.baseAddress, let newBase = new.baseAddress else { return 0 }
        var offset = 0
        while offset + SourceDifference.chunkLength <= shorter,
            memcmp(oldBase + offset, newBase + offset, SourceDifference.chunkLength) == 0
        {
            offset += SourceDifference.chunkLength
        }
        while offset < shorter, old[offset] == new[offset] { offset += 1 }
        return offset
    }

    private static func commonSuffix(_ old: UnsafeBufferPointer<UInt8>, _ new: UnsafeBufferPointer<UInt8>, limit: Int) -> Int {
        guard limit > 0, let oldBase = old.baseAddress, let newBase = new.baseAddress else { return 0 }
        var length = 0
        let chunk = SourceDifference.chunkLength
        while length + chunk <= limit, memcmp(oldBase + old.count - length - chunk, newBase + new.count - length - chunk, chunk) == 0 {
            length += chunk
        }
        while length < limit, old[old.count - 1 - length] == new[new.count - 1 - length] { length += 1 }
        return length
    }

    private static func lineStarts(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> [Int] {
        var starts = [start]
        var offset = start
        while offset < end {
            if bytes[offset] == lineFeed, offset + 1 < end { starts.append(offset + 1) }
            offset += 1
        }
        if end > start { starts.append(end) }
        return starts
    }

    private static func units(_ bytes: UnsafeBufferPointer<UInt8>, starts: [Int]) -> [Int] {
        var units = [0]
        units.reserveCapacity(starts.count)
        var count = 0
        for index in starts.indices.dropFirst() {
            for offset in starts[index - 1]..<starts[index] { count += LineIndex.utf16Width(ofByte: bytes[offset]) }
            units.append(count)
        }
        return units
    }

    private static func identifiers(
        _ old: UnsafeBufferPointer<UInt8>, _ oldStarts: [Int], _ new: UnsafeBufferPointer<UInt8>, _ newStarts: [Int]
    ) -> ([Int], [Int]) {
        var known: [ArraySlice<UInt8>: Int] = [:]
        func ids(_ bytes: UnsafeBufferPointer<UInt8>, _ starts: [Int]) -> [Int] {
            zip(starts, starts.dropFirst()).map { start, end in
                let line = ArraySlice(bytes[start..<end])
                if let id = known[line] { return id }
                known[line] = known.count
                return known.count - 1
            }
        }
        return (ids(old, oldStarts), ids(new, newStarts))
    }

    private static func isSmall(_ old: [Int], _ new: [Int]) -> Bool {
        var counts: [Int: Int] = [:]
        for line in new { counts[line, default: 0] += 1 }
        var removed = 0
        for line in old {
            if let count = counts[line], count > 0 {
                counts[line] = count - 1
            } else {
                removed += 1
            }
        }
        let inserted = new.count - (old.count - removed)
        return (old.count + new.count) * (removed + inserted) <= SourceDifference.mostDiffWork
    }

    private static func ranges(_ old: [Int], _ new: [Int]) -> [Lines] {
        var removed = [Bool](repeating: false, count: old.count)
        var inserted = [Bool](repeating: false, count: new.count)
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed[offset] = true
            case .insert(let offset, _, _): inserted[offset] = true
            }
        }
        var ranges: [Lines] = []
        var oldLine = 0
        var newLine = 0
        while oldLine < old.count || newLine < new.count {
            if oldLine < old.count, newLine < new.count, !removed[oldLine], !inserted[newLine] {
                oldLine += 1
                newLine += 1
                continue
            }
            let oldStart = oldLine
            let newStart = newLine
            while oldLine < old.count, removed[oldLine] { oldLine += 1 }
            while newLine < new.count, inserted[newLine] { newLine += 1 }
            ranges.append(Lines(old: oldStart..<oldLine, new: newStart..<newLine))
        }
        return ranges
    }
}

extension String {
    fileprivate func text(inBytes range: Range<Int>) -> String {
        let start = utf8.index(startIndex, offsetBy: range.lowerBound)
        let end = utf8.index(start, offsetBy: range.count)
        return String(Substring(utf8[start..<end]))
    }

    fileprivate func utf16Offset(ofByte byte: Int) -> Int {
        utf16.distance(from: startIndex, to: utf8.index(startIndex, offsetBy: byte))
    }
}
