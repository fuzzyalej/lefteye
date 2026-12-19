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

func replay(_ changes: [PageChange], on blocks: [RenderedBlock]) -> [RenderedBlock] {
    changes.reduce(into: blocks) { $0.replaceSubrange($1.replaced, with: $1.blocks) }
}

func applying(_ edits: [SourceEdit], to units: [UInt16]) -> [UInt16] {
    var units = units
    for edit in edits.reversed() { units.replaceSubrange(edit.range, with: Array(edit.replacement.utf16)) }
    return units
}

func difference(_ first: [RenderedBlock], _ second: [RenderedBlock], ignoringPositions: Bool) -> String? {
    if first.count != second.count { return "\(first.count) blocks instead of \(second.count)" }
    for (position, (first, second)) in zip(first, second).enumerated() {
        let isSame =
            first.block.kind == second.block.kind && first.block.containers == second.block.containers
            && Array(first.source.utf16) == Array(second.source.utf16) && Array(first.text.utf16) == Array(second.text.utf16)
            && first.runs == second.runs && first.map == second.map && first.isActive == second.isActive
        if !isSame {
            return "block \(position) is \(first.block) \(first.text.debugDescription), not \(second.block) \(second.text.debugDescription)"
        }
        if !ignoringPositions, first.block.range != second.block.range {
            return "block \(position) is at \(first.block.range), not \(second.block.range)"
        }
    }
    return nil
}

@MainActor func fresh(_ model: PageModel) -> PageModel {
    let fresh = PageModel(source: model.source)
    _ = fresh.activate(at: model.cursor)
    return fresh
}

@MainActor func problem(comparing model: PageModel, to other: PageModel) -> String? {
    if model.activeIndex != other.activeIndex { return "block \(model.activeIndex ?? -1) is active, not \(other.activeIndex ?? -1)" }
    if model.cursor != other.cursor { return "the cursor differs" }
    return difference(model.blocks, other.blocks, ignoringPositions: false)
}

@MainActor func problem(replaying changes: [PageChange], on old: [RenderedBlock], gives model: PageModel) -> String? {
    difference(replay(changes, on: old), model.blocks, ignoringPositions: true)
}

@MainActor func stateProblem(_ model: PageModel) -> String? {
    let units = Array(model.source.utf16)
    var end = -1
    for (position, rendered) in model.blocks.enumerated() {
        let range = rendered.block.range
        if range.lowerBound <= end || range.upperBound > units.count { return "block \(position) at \(range) overlaps or is out of bounds" }
        if Array(units[range]) != Array(rendered.source.utf16) { return "block \(position) has another source" }
        if rendered.isActive != (position == model.activeIndex) { return "block \(position) has the wrong state" }
        if range.isEmpty, position != model.activeIndex { return "block \(position) is empty" }
        end = range.upperBound
    }
    guard let cursor = model.cursor else { return model.activeIndex == nil ? nil : "a block is active without a cursor" }
    guard let active = model.activeIndex else { return "no block is active" }
    let range = model.blocks[active].block.range
    return (range.lowerBound...range.upperBound).contains(cursor) ? nil : "the cursor \(cursor) isn't in \(range)"
}

@MainActor func uncoveredText(in model: PageModel) -> String {
    var units = Array(model.source.utf16)
    for rendered in model.blocks.reversed() { units.removeSubrange(rendered.block.range) }
    return String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func randomEdits(in source: String, near cursor: Int? = nil, using random: inout SeededGenerator) -> (edits: [SourceEdit], cursor: Int?) {
    let boundaries = boundaries(of: source).sorted()
    let texts = [
        "x", "x", "é", "😀", " ", "#", "# ", "- ", "> ", "1. ", "`", "```\n", "*", "**", "[a]", "[ref]: u\n", "---", "\n---\n", "|", "<div>", "    ", "\t",
        "\n", "\n", "\n\n", "\n\n", "a\n\nb\n\n- c\n- d", "\n\n# t\n\n> q\n> r\n\n", "```\ncode\n```\n", "\n  more\n  lines",
    ]
    func position() -> Int {
        guard let cursor, Int.random(in: 0..<3, using: &random) > 0 else { return Int.random(in: 0..<boundaries.count, using: &random) }
        return (boundaries.firstIndex { $0 >= cursor } ?? boundaries.count - 1)
    }
    func edit(at start: Int) -> SourceEdit {
        let end = min(boundaries.count - 1, start + [1, 1, 3, 12, 90].randomElement(using: &random)!)
        switch Int.random(in: 0..<5, using: &random) {
        case 0: return SourceEdit(range: boundaries[start]..<boundaries[end], replacement: "")
        case 1: return SourceEdit(range: boundaries[start]..<boundaries[end], replacement: texts.randomElement(using: &random)!)
        default: return SourceEdit(range: boundaries[start]..<boundaries[start], replacement: texts.randomElement(using: &random)!)
        }
    }
    let count = Int.random(in: 0..<4, using: &random) == 0 ? Int.random(in: 2...5, using: &random) : 1
    var edits: [SourceEdit] = []
    for start in (0..<count).map({ _ in position() }).sorted() {
        let edit = edit(at: start)
        if let last = edits.last, edit.range.lowerBound < last.range.upperBound { continue }
        edits.append(edit)
    }
    guard let last = edits.last, Int.random(in: 0..<8, using: &random) > 0 else { return (edits, nil) }
    let shift = edits.dropLast().reduce(0) { $0 + $1.replacement.utf16.count - $1.range.count }
    return (edits, last.range.lowerBound + shift + last.replacement.utf16.count)
}
