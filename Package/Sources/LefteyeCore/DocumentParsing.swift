import Foundation
import Markdown

func withDocument<T: Sendable>(parsing text: String, _ body: @escaping @Sendable (Document) -> T) -> T? {
    withDocuments(parsing: [text]) { document, _ in body(document) }[0]
}

func withDocuments<T: Sendable>(parsing texts: [String], _ body: @escaping @Sendable (Document, Int) -> T) -> [T?] {
    let depths = texts.map { Nesting($0).depth }
    let allowed = texts.indices.filter { depths[$0] <= Nesting.maximumDepth }
    var results: [T?] = texts.map { _ in nil }
    guard let depth = allowed.map({ depths[$0] }).max() else { return results }
    let parsed = LargeStackThread.run(depth: depth) {
        allowed.map { position in body(parse(texts[position]), position) }
    }
    for (position, result) in zip(allowed, parsed) {
        results[position] = result
    }
    return results
}

func withFlattenedDocument<T: Sendable>(
    parsing text: String, _ body: @escaping @Sendable (Document, _ isFlattened: Bool) -> T
) -> T {
    if let result = withDocument(parsing: text, { body($0, false) }) { return result }
    let flattened = Nesting(text).flattened()
    return LargeStackThread.run(depth: Nesting.maximumDepth) { body(parse(flattened), true) }
}

private func parse(_ text: String) -> Document {
    Document(parsing: text, options: [.disableSmartOpts])
}

private final class LargeStackThread<T: Sendable>: Thread, @unchecked Sendable {
    private let body: @Sendable () -> T
    private let finishedBody = DispatchSemaphore(value: 0)
    private var result: T?

    private init(depth: Int, _ body: @escaping @Sendable () -> T) {
        self.body = body
        super.init()
        stackSize = (64 << 20) + depth * (12 << 10)
        qualityOfService = Thread.current.qualityOfService
    }

    static func run(depth: Int, _ body: @escaping @Sendable () -> T) -> T {
        let thread = LargeStackThread(depth: depth, body)
        thread.start()
        thread.finishedBody.wait()
        return thread.result!
    }

    override func main() {
        result = body()
        finishedBody.signal()
    }
}

struct Nesting {
    static let maximumDepth = 80_000

    let depth: Int
    private let index: LineIndex
    private let stretches: [Stretch]

    private struct Stretch {
        var lines: Range<Int>
        var openers = 0
    }

    init(_ text: String) {
        let index = LineIndex(text)
        var stretches: [Stretch] = []
        var containers = 0
        var isOpen = false
        for line in 0..<index.count {
            let range = index.byteRange(ofLine: line)
            guard !index.bytes[range].allSatisfy(\.isSpaceOrTab) else {
                isOpen = false
                continue
            }
            if !isOpen { stretches.append(Stretch(lines: line..<line)) }
            isOpen = true
            containers = max(containers, Self.containerBound(index.bytes[range]))
            let last = stretches.count - 1
            stretches[last].lines = stretches[last].lines.lowerBound..<(line + 1)
            Self.forEachOpener(in: index.bytes, range) { _ in stretches[last].openers += 1 }
        }
        self.index = index
        self.stretches = stretches
        self.depth = containers + (stretches.map(\.openers).max() ?? 0)
    }

    func flattened(inlineLimit: Int = maximumDepth / 2, containerLimit: Int = maximumDepth / 2) -> String {
        let bytes = index.bytes
        var flattened: [UInt8] = []
        flattened.reserveCapacity(bytes.count + bytes.count / 4)
        var copied = 0
        func escape(_ position: Int) {
            flattened.append(contentsOf: bytes[copied..<position])
            flattened.append(UInt8(ascii: "\\"))
            copied = position
        }
        for stretch in stretches {
            for line in stretch.lines {
                let range = index.byteRange(ofLine: line)
                var escaped: Int?
                if Self.containerBound(bytes[range]) > containerLimit {
                    escaped = bytes[range].firstIndex { !$0.isSpaceOrTab }
                    escaped.map(escape)
                }
                guard stretch.openers > inlineLimit else { continue }
                Self.forEachOpener(in: bytes, range) { if $0 != escaped { escape($0) } }
            }
        }
        flattened.append(contentsOf: bytes[copied...])
        return String(decoding: flattened, as: UTF8.self)
    }

    private static func containerBound(_ line: ArraySlice<UInt8>) -> Int {
        var bound = 0
        for byte in line {
            switch byte {
            case UInt8(ascii: " "), UInt8(ascii: ">"): bound += 1
            case UInt8(ascii: "\t"): bound += 4
            case UInt8(ascii: "*"), UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: ")"): continue
            case UInt8(ascii: "0")...UInt8(ascii: "9"), 0xEF, 0xBB, 0xBF: continue
            default: return bound
            }
        }
        return bound
    }

    private static func forEachOpener(in bytes: [UInt8], _ line: Range<Int>, _ body: (Int) -> Void) {
        var position = line.lowerBound
        while position < line.upperBound {
            let byte = bytes[position]
            let next = position + 1 < line.upperBound ? bytes[position + 1] : nil
            switch byte {
            case UInt8(ascii: "\\"):
                position += next?.isASCIIPunctuation == true ? 2 : 1
            case UInt8(ascii: "]"):
                if next == UInt8(ascii: "(") || next == UInt8(ascii: "[") { body(position) }
                position += 1
            case UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"):
                let end = bytes[position..<line.upperBound].firstIndex { $0 != byte } ?? line.upperBound
                let before = position > line.lowerBound ? bytes[position - 1] : nil
                if canOpen(byte, count: end - position, before: before, after: end < line.upperBound ? bytes[end] : nil) {
                    (position..<end).forEach(body)
                }
                position = end
            default:
                position += 1
            }
        }
    }

    private static func canOpen(_ delimiter: UInt8, count: Int, before: UInt8?, after: UInt8?) -> Bool {
        guard let after, !after.isSpaceOrTab else { return false }
        switch delimiter {
        case UInt8(ascii: "_"): return before?.isASCIILetterOrDigit != true
        case UInt8(ascii: "~"): return !(3...100).contains(count)
        default: return true
        }
    }
}
