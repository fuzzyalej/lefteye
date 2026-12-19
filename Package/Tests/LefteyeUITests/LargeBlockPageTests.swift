import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct LargeBlockPageTests {
    static let large = 64 * 1024
    static let sources = [
        "# Code\n\n- item\n\n```swift\n" + (0..<1_600).map { "    let value\($0) = compute(\($0), `text`) + offset\n" }.joined() + "```\n\nAfter.\n",
        "Before.\n\n| Name | Value |\n|---|---|\n" + (0..<4_000).map { "| Row \($0) | **\($0)** |\n" }.joined() + "\nAfter.\n",
        "Before.\n\n" + (0..<1_400).map { "Word \($0) has **bold** and `code` and a [link](https://example.com/\($0)) in it. " }.joined()
            + "\n\nAfter.\n",
        "Before.\n\n> " + (0..<2_000).map { "Слово \($0) e\u{301} 😀 **жирный** текст. " }.joined() + "\n\nAfter.\n",
    ]

    @Test(arguments: 0..<4) func splicedChangesLeaveThePageAsIfBuiltFromScratch(source: Int) async throws {
        let model = PageModel(source: Self.sources[source])
        let page = AttributedPage(model: model, theme: .plain)
        let index = try #require(model.blocks.firstIndex { $0.block.range.count >= Self.large })
        let range = model.blocks[index].block.range
        page.apply(model.activate(at: range.lowerBound + range.count / 2))
        var random = Random(seed: UInt64(source + 1))
        var spliced = 0
        for step in 0..<16 {
            let block = model.blocks[try #require(model.activeIndex)].block.range
            let units = Array(model.source.utf16)
            var offset = Int.random(in: (block.lowerBound + block.count / 10)..<(block.upperBound - block.count / 10), using: &random)
            while UTF16.isTrailSurrogate(units[offset]) { offset += 1 }
            let end = units[offset] == 0x0A || units[offset] == 0x7C || UTF16.isLeadSurrogate(units[offset]) ? offset : offset + Int.random(in: 0...1, using: &random)
            let piece = (["x", " ", "**", "`", "é", ""] + (source < 2 ? ["\n", "\n| x ", "\n  "] : [])).randomElement(using: &random)!
            let result = model.apply([SourceEdit(range: offset..<end, replacement: piece)], cursor: offset + piece.utf16.count)
            if result.changes.contains(where: { $0.splice != nil }) { spliced += 1 }
            page.apply(result.changes, around: offset..<(offset + piece.utf16.count))
            if step % 5 == 4 { page.apply(await model.reparse(), around: offset..<offset) }
            try #require(page.storage.textStorage?.string == model.blocks.map(\.text).joined(separator: "\n"), "step \(step)")
        }
        let difference = Look(page).firstDifference(from: Look(AttributedPage(model: model, theme: .plain)))
        #expect(difference == nil)
        #expect(spliced > 8)
    }

    @Test(arguments: ["\n", "\n  ", "x\n\n    y"]) func splittingAnIndentedCodeLineRestylesBothHalves(piece: String) throws {
        let model = PageModel(source: Self.sources[0])
        let page = AttributedPage(model: model, theme: .plain)
        let index = try #require(model.blocks.firstIndex { $0.block.range.count >= Self.large })
        let line = model.source.utf16.distance(from: model.source.startIndex, to: model.source.range(of: "    let value800 ")!.lowerBound)
        page.apply(model.activate(at: line + 8))
        let result = model.apply([SourceEdit(range: (line + 8)..<(line + 8), replacement: piece)], cursor: line + 8 + piece.utf16.count)
        #expect(result.changes.map(\.replaced) == [index..<(index + 1)])
        #expect(result.changes.first?.splice != nil)
        page.apply(result.changes)
        #expect(Look(page).firstDifference(from: Look(AttributedPage(model: model, theme: .plain))) == nil)
    }

    @Test(arguments: [0, 2, 3]) func typingInALargeBlockKeepsThePageInStep(source: Int) throws {
        let editing = EditingPage(Self.sources[source])
        defer { editing.finish() }
        editing.textView.editing.reparseDelay = .seconds(3_600)
        let index = try #require(editing.model.blocks.firstIndex { $0.block.range.count >= Self.large })
        let range = editing.model.blocks[index].block.range
        let original = editing.source
        let offset = editing.offset(of: " ", after: String(original.utf16.dropFirst(range.lowerBound + range.count / 2).prefix(10))!)
        editing.caret(atSource: offset)
        for text in ["a", "b", " ", "c", "**", "d"] { editing.type(text) }
        editing.textView.deleteBackward(nil)
        #expect(editing.source.utf16.count == original.utf16.count + 6)
        #expect(editing.textView.sourceSelection == (offset + 6)..<(offset + 6))
        editing.expectInStep("after typing")
        editing.undo.undo()
        #expect(editing.source == original)
        editing.expectInStep("after undo")
    }
}
