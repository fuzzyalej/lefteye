import Foundation
import Testing

@testable import LefteyeCore

enum LargeSource: String, CaseIterable, Sendable {
    case code, table, paragraph, quote, wide, longCode

    var text: String {
        switch self {
        case .code:
            "# Code\n\n```swift\n" + (0..<2_000).map { "let value\($0) = compute(\($0), \"text\") + offset\n" }.joined() + "```\n\nAfter.\n"
        case .table:
            "Before.\n\n| Name | Value | Note |\n|---|---|---|\n" + (0..<2_500).map { "| Row \($0) | \($0 * 7) | Some **note** \($0) |\n" }.joined()
                + "\nAfter.\n"
        case .paragraph:
            "Before.\n\n" + (0..<1_500).map { "Word \($0) has **bold** and `code` and a [link](https://example.com/\($0)) in it. " }.joined()
                + "\n\nAfter.\n"
        case .quote:
            "Before.\n\n" + (0..<1_000).map { "> Line \($0) of a *quoted* paragraph that goes on for a while and then some more words\n" }.joined()
                + "\nAfter.\n"
        case .wide:
            "Before.\n\n" + (0..<2_000).map { "Слово \($0) e\u{301} 😀 ∑ **жирный** текст. " }.joined() + "\n\nAfter.\n"
        case .longCode:
            "```\n" + (0..<10_000).map { "token\($0) " }.joined() + "\nshort line\n```\n"
        }
    }

    var hasExactRuns: Bool { [.code, .table, .longCode].contains(self) }

    var takesLines: Bool { [.code, .table, .longCode].contains(self) }
}

@MainActor @Suite struct LargeBlockTests {
    @Test(arguments: LargeSource.allCases) func splicingMatchesAFreshRender(source: LargeSource) throws {
        let model = PageModel(source: source.text)
        let index = try #require(model.blocks.firstIndex { $0.block.range.count >= RenderedBlock.shortestSpliced })
        let range = model.blocks[index].block.range
        _ = model.activate(at: range.lowerBound + range.count / 2)
        var random = SeededGenerator(seed: UInt64(source.text.utf8.count))
        let pieces = ["x", " ", "yz", "é", "😀", "", "", " w "] + (source.takesLines ? ["\n", "\n| a ", "\nb\n"] : [])
        var spliced = 0
        for step in 0..<24 {
            let active = try #require(model.activeIndex)
            let block = model.blocks[active].block.range
            let text = Array(model.source.utf16)
            var offset = Int.random(in: (block.lowerBound + block.count / 10)..<(block.upperBound - block.count / 10), using: &random)
            while UTF16.isTrailSurrogate(text[offset]) { offset += 1 }
            var end = offset
            for _ in 0..<Int.random(in: 0...3, using: &random) where end < block.upperBound && (source.takesLines || text[end] != 0x0A) && text[end] != 0x7C {
                end += UTF16.isLeadSurrogate(text[end]) ? 2 : 1
            }
            let piece = pieces.randomElement(using: &random)!
            let cursor = offset + piece.utf16.count
            let result = model.apply([SourceEdit(range: offset..<end, replacement: piece)], cursor: cursor)
            if result.changes.count == 1, result.changes[0].splice != nil { spliced += 1 }
            let mine = try #require(model.activeIndex.map { model.blocks[$0] })
            let expected = BlockRenderer.render(mine.block, in: model.source, active: true)
            let fresh = PageModel(source: model.source)
            if fresh.blocks.map(\.block.kind) == model.blocks.map(\.block.kind) {
                #expect(fresh.blocks.map(\.block.range) == model.blocks.map(\.block.range), "step \(step)")
            }
            try #require(mine.text == expected.text, "step \(step)")
            #expect(mine.breaks == expected.breaks, "step \(step)")
            if source.hasExactRuns { #expect(mine.runs == expected.runs, "step \(step)") }
            #expect(zip(mine.runs, mine.runs.dropFirst()).allSatisfy { $0.range.upperBound <= $1.range.lowerBound }, "step \(step)")
            #expect(mine.runs.allSatisfy { !$0.range.isEmpty && $0.range.upperBound <= mine.block.range.count }, "step \(step)")
            for probe in [0, offset - block.lowerBound, cursor - block.lowerBound, mine.block.range.count] {
                #expect(mine.map.display(forSource: probe) == expected.map.display(forSource: probe), "step \(step)")
                #expect(mine.map.source(forDisplay: probe) == expected.map.source(forDisplay: probe), "step \(step)")
            }
        }
        #expect(spliced > 12)
    }

    @Test func reparseReplacesProvisionalStyles() async throws {
        let model = PageModel(source: LargeSource.paragraph.text)
        let index = try #require(model.blocks.firstIndex { $0.block.range.count >= RenderedBlock.shortestSpliced })
        let range = model.blocks[index].block.range
        var cursor = range.lowerBound + range.count / 2
        _ = model.activate(at: cursor)
        for character in " **new** " {
            let text = String(character)
            let result = model.apply([SourceEdit(range: cursor..<cursor, replacement: text)], cursor: cursor + 1)
            #expect(result.changes.first?.splice != nil)
            cursor += 1
        }
        #expect(model.blocks[index].isProvisional)
        let changes = await model.reparse()
        let expected = BlockRenderer.render(model.blocks[index].block, in: model.source, active: true)
        #expect(changes.map(\.replaced) == [index..<(index + 1)])
        #expect(changes.first?.splice != nil)
        #expect(model.blocks[index].runs == expected.runs)
        #expect(!model.blocks[index].isProvisional)
        #expect(await model.reparse().isEmpty)
    }

    @Test func longLinesBreakAtSpacesWithinBounds() {
        let model = PageModel(source: LargeSource.paragraph.text)
        let index = model.blocks.firstIndex { $0.block.range.count >= RenderedBlock.shortestSpliced }!
        _ = model.activate(at: model.blocks[index].block.range.lowerBound + 10)
        let block = model.blocks[index]
        let source = Array(block.source.utf16)
        let text = Array(block.text.utf16)
        #expect(block.breaks.count > 20)
        #expect(block.breaks.allSatisfy { source[$0] == 0x20 && text[$0] == 0x0A })
        let pieces = zip([-1] + block.breaks, block.breaks).map { $1 - $0 }
        #expect(pieces.allSatisfy { $0 > LongLines.shortestPiece })
        #expect(zip(source, text).filter { $0 != $1 }.count == block.breaks.count)
        #expect(block.map.source(forDisplay: block.breaks[0]) == block.breaks[0])
    }

    @Test func spliceFromADifferentRenderCoversEveryChange() throws {
        let model = PageModel(source: LargeSource.paragraph.text)
        let index = model.blocks.firstIndex { $0.block.range.count >= RenderedBlock.shortestSpliced }!
        let range = model.blocks[index].block.range
        _ = model.activate(at: range.lowerBound + 100)
        let old = model.blocks[index]
        let offset = range.lowerBound + range.count / 2
        _ = model.apply([SourceEdit(range: offset..<offset, replacement: "**")], cursor: offset + 2)
        let fresh = PageModel(source: model.source)
        _ = fresh.activate(at: offset + 2)
        let new = fresh.blocks[index]
        let splice = try #require(new.splice(from: old))
        let oldUnits = Array(old.text.utf16)
        let newUnits = Array(new.text.utf16)
        #expect(Array(oldUnits[..<splice.start]) == Array(newUnits[..<splice.start]))
        #expect(Array(oldUnits[splice.oldEnd...]) == Array(newUnits[splice.newEnd...]))
        let before = old.runs.filter { $0.range.upperBound <= splice.start }
        #expect(before == new.runs.filter { $0.range.upperBound <= splice.start })
        let after = old.runs.filter { $0.range.lowerBound >= splice.oldEnd }.map { Run(range: $0.range.shifted(by: splice.growth), styles: $0.styles) }
        #expect(after == new.runs.filter { $0.range.lowerBound >= splice.newEnd })
    }
}
