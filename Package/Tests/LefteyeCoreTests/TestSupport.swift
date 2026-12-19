import Foundation
import Testing

@testable import LefteyeCore

enum Fixture {
    static let names = ["agent-plan", "commonmark-spec", "nested-lists", "tables"]

    static func text(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "md", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

func mutate(_ source: String, using random: inout SeededGenerator) -> String {
    let fragments = [
        "```", "~~~", "> ", "- ", "|", "|---|\n", "\n", "\n\n", "    ", "\t", "\r", "\0", "1. ", "* ", "[ ] ",
        "[x] ", "# ", "\n===\n", "\n---\n", "[a]: b\n", "[a]:", "\"", "<!--", "-->", "<div>\n", "![", "](", "`", "😀", "é",
    ]
    var characters = Array(source.unicodeScalars)
    for _ in 0..<Int.random(in: 1...12, using: &random) {
        let start = Int.random(in: 0...characters.count, using: &random)
        let end = min(characters.count, start + Int.random(in: 1...40, using: &random))
        switch Int.random(in: 0..<4, using: &random) {
        case 0: characters.removeSubrange(start..<end)
        case 1: characters.insert(contentsOf: characters[start..<end], at: start)
        default: characters.insert(contentsOf: fragments.randomElement(using: &random)!.unicodeScalars, at: start)
        }
    }
    var mutated = String.UnicodeScalarView()
    mutated.append(contentsOf: characters)
    return String(mutated)
}

func excerpt(of source: String, using random: inout SeededGenerator) -> String {
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    let start = Int.random(in: 0..<max(1, lines.count - 150), using: &random)
    return lines[start..<min(lines.count, start + 150)].joined(separator: "\n")
}

func mutatedFixtures(batch: UInt64) throws -> [(seed: UInt64, text: String)] {
    let texts = try Fixture.names.map(Fixture.text)
    return ((batch * 50)..<(batch * 50 + 50)).map { seed in
        var random = SeededGenerator(seed: seed)
        let source = excerpt(of: texts[Int(seed) % texts.count], using: &random)
        return (seed, mutate(source, using: &random))
    }
}

func rendered(_ source: String, active: Bool = false, at position: Int = 0) -> RenderedBlock {
    let blocks = BlockParser.parse(source)
    let definitions = LinkDefinitions(blocks: blocks, in: source)
    return BlockRenderer.render(blocks[position], in: source, definitions: definitions, active: active)
}

func boundaries(of text: String) -> Set<Int> {
    var offset = 0
    var boundaries: Set<Int> = [0]
    for character in text {
        offset += character.utf16.count
        boundaries.insert(offset)
    }
    return boundaries
}

func mapProblem(_ rendered: RenderedBlock) -> String? {
    let source = Array(rendered.source.utf16)
    let text = Array(rendered.text.utf16)
    let map = rendered.map
    let sourceBoundaries = boundaries(of: rendered.source)
    let displayBoundaries = boundaries(of: rendered.text)
    if source.count != rendered.block.range.count { return "the source isn't the block's" }
    if rendered.isActive, text.count != source.count { return "the active text has another length" }

    var end = 0
    for run in rendered.runs {
        if run.range.isEmpty || run.styles.isEmpty { return "\(run) is empty" }
        if run.range.lowerBound < end || run.range.upperBound > text.count { return "\(run) overlaps or is out of bounds" }
        end = run.range.upperBound
    }

    var last = 0
    for offset in -2...(source.count + 2) {
        let display = map.display(forSource: offset)
        if !displayBoundaries.contains(display) { return "source \(offset) maps into a cluster at \(display)" }
        if display < last { return "source \(offset) maps backwards" }
        last = display
    }
    last = 0
    for display in -2...(text.count + 2) {
        let offset = map.source(forDisplay: display)
        if !sourceBoundaries.contains(offset) { return "display \(display) maps into a cluster at \(offset)" }
        if offset < last { return "display \(display) maps backwards" }
        last = offset
    }
    for display in displayBoundaries where !rendered.isActive {
        let offset = map.source(forDisplay: display)
        if map.display(forSource: offset) != display { return "display \(display) doesn't survive a round trip" }
        guard display < text.count, let scalar = Unicode.Scalar(text[display]), scalar.properties.isAlphabetic else { continue }
        if source[offset] != text[display], source[offset] != UInt16(UInt8(ascii: "&")) {
            return "display \(display) maps to another character at \(offset)"
        }
    }
    return sourceRangeProblem(rendered, displayBoundaries.sorted(), sourceBoundaries)
}

private func sourceRangeProblem(_ rendered: RenderedBlock, _ displays: [Int], _ sourceBoundaries: Set<Int>) -> String? {
    let map = rendered.map
    let count = rendered.text.utf16.count
    for (position, lower) in displays.enumerated() {
        for upper in displays[position...].prefix(8) {
            let range = map.sourceRange(forDisplay: lower..<upper)
            if lower == upper {
                if !range.isEmpty { return "the empty range at \(lower) isn't empty" }
                continue
            }
            if lower == 0, upper == count, range != 0..<rendered.source.utf16.count { return "the whole text isn't the whole block" }
            if range.lowerBound > map.source(forDisplay: lower) { return "\(lower)..<\(upper) starts too late" }
            if upper < count, range.upperBound > map.source(forDisplay: upper), rendered.source.utf8.allSatisfy({ $0 < 0x80 && $0 != 0x0D }) {
                return "\(lower)..<\(upper) ends too late"
            }
            if range.isEmpty { return "\(lower)..<\(upper) is empty" }
            if !sourceBoundaries.isSuperset(of: [range.lowerBound, range.upperBound]) { return "\(lower)..<\(upper) splits a cluster" }
        }
    }
    return nil
}

func deleting(_ ranges: [Range<Int>], from source: String) -> String {
    var units = Array(source.utf16)
    for range in ranges.reversed() { units.removeSubrange(range) }
    return String(decoding: units, as: UTF16.self)
}

func replacing(_ ranges: [Range<Int>], with text: String, at offset: Int, in source: String) -> String {
    let removedBefore = ranges.reduce(0) { $0 + max(0, min($1.upperBound, offset) - $1.lowerBound) }
    var units = Array(deleting(ranges, from: source).utf16)
    units.insert(contentsOf: text.utf16, at: offset - removedBefore)
    return String(decoding: units, as: UTF16.self)
}
