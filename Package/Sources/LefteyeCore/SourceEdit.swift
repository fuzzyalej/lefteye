import Foundation

public struct SourceEdit: Equatable, Sendable {
    public let range: Range<Int>
    public let replacement: String

    public init(range: Range<Int>, replacement: String) {
        self.range = range
        self.replacement = replacement
    }
}

public struct PageChange: Equatable, Sendable {
    public let replaced: Range<Int>
    public let blocks: [RenderedBlock]
    public let splice: BlockSplice?

    public init(replaced: Range<Int>, blocks: [RenderedBlock], splice: BlockSplice? = nil) {
        self.replaced = replaced
        self.blocks = blocks
        self.splice = splice
    }
}

public struct EditResult: Equatable, Sendable {
    public let changes: [PageChange]
    public let inverse: [SourceEdit]
}

public struct DisplayPosition: Comparable, Sendable {
    public let block: Int
    public let offset: Int

    public init(block: Int, offset: Int) {
        self.block = block
        self.offset = offset
    }

    public static func < (first: DisplayPosition, second: DisplayPosition) -> Bool {
        (first.block, first.offset) < (second.block, second.offset)
    }
}

extension String {
    var withUnixLineEndings: String {
        guard utf8.contains(.carriageReturn) else { return self }
        var bytes: [UInt8] = []
        var previous: UInt8?
        for byte in utf8 {
            if byte != .lineFeed || previous != .carriageReturn { bytes.append(byte == .carriageReturn ? .lineFeed : byte) }
            previous = byte
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    func isIdentical(to other: String) -> Bool {
        let isSame = utf8.withContiguousStorageIfAvailable { bytes in
            other.utf8.withContiguousStorageIfAvailable { bytes.isIdentical(to: $0) }
        }
        return (isSame ?? nil) ?? utf8.elementsEqual(other.utf8)
    }
}

extension UnsafeBufferPointer<UInt8> {
    func isIdentical(to other: UnsafeBufferPointer<UInt8>) -> Bool {
        guard count == other.count else { return false }
        guard let start = baseAddress, let otherStart = other.baseAddress, start != otherStart else { return true }
        return memcmp(start, otherStart, count) == 0
    }
}

struct EditStep {
    struct Edit {
        let old: Range<Int>
        let new: Range<Int>
    }

    let edits: [Edit]
    let inverse: [SourceEdit]

    var oldRange: Range<Int> { edits[0].old.lowerBound..<edits[edits.count - 1].old.upperBound }
    var growth: Int { edits.last.map { $0.new.upperBound - $0.old.upperBound } ?? 0 }
}

struct SourceBuffer: Sendable {
    private static let mostEditsInPlace = 4

    private(set) var text: String
    private(set) var count: Int

    init(_ text: String) {
        self.text = text
        self.text.makeContiguousUTF8()
        count = text.utf16.count
    }

    mutating func append(_ more: String) {
        text += more
        count += more.utf16.count
    }

    subscript(range: Range<Int>) -> String {
        var position = Position()
        let start = index(range.lowerBound, after: &position)
        return String(text[start..<index(range.upperBound, after: &position)])
    }

    func texts(in ranges: [Range<Int>]) -> [Substring] {
        var position = Position()
        return ranges.map { range in
            let start = index(range.lowerBound, after: &position)
            return text[start..<index(range.upperBound, after: &position)]
        }
    }

    func byteRanges(of ranges: [Range<Int>]) -> [Range<Int>] {
        var position = Position()
        return ranges.map { range in
            _ = index(range.lowerBound, after: &position)
            let start = position.byte
            _ = index(range.upperBound, after: &position)
            return start..<position.byte
        }
    }

    mutating func apply(_ edits: [SourceEdit], keepingLineEndings: Bool = false) -> EditStep {
        var position = Position()
        var growth = 0
        var end = 0
        var step: [EditStep.Edit] = []
        var inverse: [SourceEdit] = []
        var replacements: [(range: Range<String.Index>, text: String)] = []
        for edit in edits {
            let start = index(min(max(edit.range.lowerBound, end), count), after: &position)
            let lower = position.unit
            let stop = index(min(max(edit.range.upperBound, lower), count), after: &position)
            end = position.unit
            let replacement = keepingLineEndings ? edit.replacement : edit.replacement.withUnixLineEndings
            let new = (lower + growth)..<(lower + growth + replacement.utf16.count)
            step.append(EditStep.Edit(old: lower..<end, new: new))
            inverse.append(SourceEdit(range: new, replacement: String(text[start..<stop])))
            replacements.append((start..<stop, replacement))
            growth += new.count - (end - lower)
        }
        replace(replacements)
        count += growth
        return EditStep(edits: step, inverse: inverse)
    }

    private mutating func replace(_ replacements: [(range: Range<String.Index>, text: String)]) {
        guard replacements.count > Self.mostEditsInPlace else {
            for (range, replacement) in replacements.reversed() { text.replaceSubrange(range, with: replacement) }
            return
        }
        var edited = ""
        edited.reserveCapacity(text.utf8.count + replacements.reduce(0) { $0 + $1.text.utf8.count })
        var start = text.startIndex
        for (range, replacement) in replacements {
            edited += text[start..<range.lowerBound]
            edited += replacement
            start = range.upperBound
        }
        edited += text[start...]
        text = edited
    }
}

extension SourceBuffer {
    private struct Position {
        private static let chunkSize = 64

        var byte = 0
        var unit = 0

        mutating func advance(to target: Int, in bytes: UnsafeBufferPointer<UInt8>) {
            while byte + Self.chunkSize <= bytes.count {
                var width: UInt8 = 0
                for offset in 0..<Self.chunkSize {
                    let value = bytes[byte &+ offset]
                    width &+= (value & 0xC0 == 0x80 ? 0 : 1) &+ (value >= 0xF0 ? 1 : 0)
                }
                guard unit + Int(width) <= target else { break }
                byte += Self.chunkSize
                unit += Int(width)
            }
            while byte < bytes.count {
                let width = LineIndex.utf16Width(ofByte: bytes[byte])
                guard unit + width <= target else { return }
                byte += 1
                unit += width
            }
        }
    }

    private func index(_ offset: Int, after position: inout Position) -> String.Index {
        text.utf8.withContiguousStorageIfAvailable { position.advance(to: offset, in: $0) }
        return text.utf8.index(text.startIndex, offsetBy: position.byte)
    }
}
