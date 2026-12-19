import Foundation

public enum SourceTextError: Error {
    case notRepresentable
}

public struct SourceText: Sendable {
    public let text: String

    private var byteOrderMark: [UInt8]
    private var encoding: TextEncoding
    private let endings: LineEndings

    public init(data: Data) {
        let bytes = [UInt8](data)
        let marked = TextEncoding.byteOrderMarks.first { bytes.starts(with: $0.mark) }
        let mark = marked?.mark ?? []
        let (encoding, source) = TextEncoding.detect(in: bytes.dropFirst(mark.count), marked: marked?.encoding)
        let (normalized, endings) = LineEndings.normalize(Array(source.utf8))
        self.text = String(decoding: normalized, as: UTF8.self)
        self.byteOrderMark = mark
        self.encoding = encoding
        self.endings = endings
    }

    public func convertedToUTF8() -> SourceText {
        var converted = self
        converted.encoding = .utf8
        converted.byteOrderMark = byteOrderMark == [0xEF, 0xBB, 0xBF] ? byteOrderMark : []
        return converted
    }

    public func encode(_ edited: String, changes: SourceChanges? = nil) throws(SourceTextError) -> Data {
        let restored = endings.restore(in: Array(edited.utf8), original: text, changes: changes)
        guard let payload = encoding.encode(restored) else { throw .notRepresentable }
        return Data(byteOrderMark) + payload
    }
}

private enum TextEncoding {
    case utf8, utf16LittleEndian, utf16BigEndian, windows1252, latin1

    static let byteOrderMarks: [(mark: [UInt8], encoding: TextEncoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8),
        ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]

    static func detect(in bytes: ArraySlice<UInt8>, marked: TextEncoding?) -> (TextEncoding, String) {
        for encoding in [marked, .utf8, .windows1252].compactMap({ $0 }) {
            if let decoded = encoding.decode(bytes) { return (encoding, decoded) }
        }
        return (.latin1, decodeLatin1(bytes))
    }

    private static func decodeLatin1(_ bytes: ArraySlice<UInt8>) -> String {
        String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
    }

    private func decode(_ bytes: ArraySlice<UInt8>) -> String? {
        switch self {
        case .utf8:
            return String(validating: bytes, as: UTF8.self)
        case .utf16LittleEndian, .utf16BigEndian:
            guard bytes.count.isMultiple(of: 2) else { return nil }
            let units = stride(from: bytes.startIndex, to: bytes.endIndex, by: 2).map { index in
                let first = UInt16(bytes[index])
                let second = UInt16(bytes[index + 1])
                return self == .utf16LittleEndian ? second << 8 | first : first << 8 | second
            }
            return String(validating: units, as: UTF16.self)
        case .windows1252:
            return String(data: Data(bytes), encoding: .windowsCP1252)
        case .latin1:
            return Self.decodeLatin1(bytes)
        }
    }

    func encode(_ utf8: [UInt8]) -> Data? {
        switch self {
        case .utf8:
            return Data(utf8)
        case .utf16LittleEndian, .utf16BigEndian:
            var bytes: [UInt8] = []
            bytes.reserveCapacity(utf8.count * 2)
            for unit in String(decoding: utf8, as: UTF8.self).utf16 {
                let low = UInt8(truncatingIfNeeded: unit)
                let high = UInt8(unit >> 8)
                bytes.append(self == .utf16LittleEndian ? low : high)
                bytes.append(self == .utf16LittleEndian ? high : low)
            }
            return Data(bytes)
        case .windows1252:
            return String(decoding: utf8, as: UTF8.self).data(using: .windowsCP1252)
        case .latin1:
            return String(decoding: utf8, as: UTF8.self).data(using: .isoLatin1)
        }
    }
}

private enum LineEnding {
    case lineFeed, carriageReturnLineFeed
}

private struct LineEndings {
    private struct Window {
        var old: Range<Int>
        var new: Range<Int>
    }

    private static let carriageReturn = UInt8(ascii: "\r")
    private static let mostDiffedLines = 4_000
    private static let mostDiffWork = 100_000_000
    private static let lineFeed = UInt8(ascii: "\n")

    private let perLine: [LineEnding]
    private let mostCommon: LineEnding
    private let isMixed: Bool

    private init(perLine: [LineEnding]) {
        let pairs = perLine.count { $0 == .carriageReturnLineFeed }
        let feeds = perLine.count - pairs
        self.perLine = perLine
        self.mostCommon = pairs > 0 && pairs >= feeds ? .carriageReturnLineFeed : .lineFeed
        self.isMixed = pairs > 0 && feeds > 0
    }

    static func normalize(_ bytes: [UInt8]) -> (bytes: [UInt8], endings: LineEndings) {
        var normalized: [UInt8] = []
        normalized.reserveCapacity(bytes.count)
        var perLine: [LineEnding] = []
        for byte in bytes {
            if byte == lineFeed {
                if normalized.last == carriageReturn {
                    normalized.removeLast()
                    perLine.append(.carriageReturnLineFeed)
                } else {
                    perLine.append(.lineFeed)
                }
            }
            normalized.append(byte)
        }
        return (normalized, LineEndings(perLine: perLine))
    }

    func restore(in edited: [UInt8], original: String, changes: SourceChanges?) -> [UInt8] {
        if !isMixed && mostCommon == .lineFeed { return edited }

        let matched = isMixed ? matchedEndings(in: edited, original: Array(original.utf8), changes: changes) : []
        var restored: [UInt8] = []
        restored.reserveCapacity(edited.count + edited.count / 16)
        var line = 0
        for byte in edited {
            if byte == Self.lineFeed {
                if (line < matched.count ? matched[line] : nil) ?? mostCommon == .carriageReturnLineFeed {
                    restored.append(Self.carriageReturn)
                }
                line += 1
            }
            restored.append(byte)
        }
        return restored
    }

    private func matchedEndings(in edited: [UInt8], original: [UInt8], changes: SourceChanges?) -> [LineEnding?] {
        let oldLines = Self.terminatedLines(in: original)
        let newLines = Self.terminatedLines(in: edited)
        let whole = [Window(old: 0..<oldLines.count, new: 0..<newLines.count)]
        let windows = changes.map { Self.windows(of: $0, old: original, new: edited, oldCount: oldLines.count, newCount: newLines.count) }
        var matched = [LineEnding?](repeating: nil, count: newLines.count)
        if let windows, match(windows, oldLines, newLines, &matched) { return matched }
        matched = [LineEnding?](repeating: nil, count: newLines.count)
        _ = match(whole, oldLines, newLines, &matched)
        return matched
    }

    private func match(_ windows: [Window], _ oldLines: [ArraySlice<UInt8>], _ newLines: [ArraySlice<UInt8>], _ matched: inout [LineEnding?]) -> Bool {
        var old = 0
        var new = 0
        let end = Window(old: oldLines.count..<oldLines.count, new: newLines.count..<newLines.count)
        for window in windows + [end] {
            let gap = window.old.lowerBound - old
            guard gap >= 0, window.new.lowerBound - new == gap, window.old.upperBound <= oldLines.count, window.new.upperBound <= newLines.count
            else { return false }
            for offset in 0..<gap {
                guard oldLines[old + offset] == newLines[new + offset] else { return false }
                matched[new + offset] = perLine[old + offset]
            }
            match(window, oldLines, newLines, &matched)
            old = window.old.upperBound
            new = window.new.upperBound
        }
        return true
    }

    private func match(_ window: Window, _ oldLines: [ArraySlice<UInt8>], _ newLines: [ArraySlice<UInt8>], _ matched: inout [LineEnding?]) {
        let shorter = min(window.old.count, window.new.count)
        var head = 0
        while head < shorter, oldLines[window.old.lowerBound + head] == newLines[window.new.lowerBound + head] {
            matched[window.new.lowerBound + head] = perLine[window.old.lowerBound + head]
            head += 1
        }
        var tail = 0
        while tail < shorter - head, oldLines[window.old.upperBound - 1 - tail] == newLines[window.new.upperBound - 1 - tail] {
            matched[window.new.upperBound - 1 - tail] = perLine[window.old.upperBound - 1 - tail]
            tail += 1
        }
        let oldMiddle = oldLines[(window.old.lowerBound + head)..<(window.old.upperBound - tail)]
        let newMiddle = newLines[(window.new.lowerBound + head)..<(window.new.upperBound - tail)]
        guard !oldMiddle.isEmpty, !newMiddle.isEmpty else { return }
        guard Self.isSmallDifference(oldMiddle, newMiddle) else {
            if oldMiddle.count == newMiddle.count {
                for (new, old) in zip(newMiddle.indices, oldMiddle.indices) { matched[new] = perLine[old] }
            }
            return
        }
        var removed = IndexSet()
        var inserted = IndexSet()
        for change in newMiddle.difference(from: oldMiddle) {
            switch change {
            case .remove(let offset, _, _): removed.insert(oldMiddle.startIndex + offset)
            case .insert(let offset, _, _): inserted.insert(newMiddle.startIndex + offset)
            }
        }
        let keptOld = oldMiddle.indices.lazy.filter { !removed.contains($0) }
        let keptNew = newMiddle.indices.lazy.filter { !inserted.contains($0) }
        for (new, old) in zip(keptNew, keptOld) { matched[new] = perLine[old] }
    }

    private static func isSmallDifference(_ old: ArraySlice<ArraySlice<UInt8>>, _ new: ArraySlice<ArraySlice<UInt8>>) -> Bool {
        let total = old.count + new.count
        guard total > mostDiffedLines else { return true }
        var counts: [ArraySlice<UInt8>: Int] = [:]
        counts.reserveCapacity(new.count)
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
        return total * (removed + inserted) <= mostDiffWork
    }

    private static func windows(of changes: SourceChanges, old: [UInt8], new: [UInt8], oldCount: Int, newCount: Int) -> [Window] {
        let oldStarts = lineStarts(in: old)
        let newStarts = lineStarts(in: new)
        var windows: [Window] = []
        for segment in changes.segments {
            let window = Window(
                old: lines(touching: segment.old, starts: oldStarts, count: oldCount),
                new: lines(touching: segment.new, starts: newStarts, count: newCount))
            if let last = windows.last, window.old.lowerBound < last.old.upperBound || window.new.lowerBound < last.new.upperBound {
                windows[windows.count - 1] = Window(
                    old: last.old.lowerBound..<max(last.old.upperBound, window.old.upperBound),
                    new: last.new.lowerBound..<max(last.new.upperBound, window.new.upperBound))
            } else {
                windows.append(window)
            }
        }
        return windows
    }

    private static func lines(touching range: Range<Int>, starts: [Int], count: Int) -> Range<Int> {
        let first = min(line(at: range.lowerBound, starts: starts), count)
        let last = min(line(at: range.upperBound, starts: starts) + 1, count)
        return first..<max(first, last)
    }

    private static func line(at offset: Int, starts: [Int]) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }

    private static func lineStarts(in bytes: [UInt8]) -> [Int] {
        var starts = [0]
        var offset = 0
        for byte in bytes {
            offset += LineIndex.utf16Width(ofByte: byte)
            if byte == lineFeed { starts.append(offset) }
        }
        return starts
    }

    private static func terminatedLines(in bytes: [UInt8]) -> [ArraySlice<UInt8>] {
        bytes.split(separator: lineFeed, omittingEmptySubsequences: false).dropLast()
    }
}
