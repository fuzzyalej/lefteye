import Foundation
import Testing

@testable import LefteyeCore

@Suite struct SelectionPropertyTests {
    private static let typedTexts = ["", "X"]

    @Test(arguments: Fixture.names, typedTexts)
    func editingAcrossBlocksInAFixtureLeavesTheRest(name: String, typed: String) throws {
        let text = try Fixture.text(name)
        var summary = SelectionSummary()
        for seed in 0..<10 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            summary.check(excerpt(of: text, using: &random), count: 20, typing: typed, using: &random)
        }
        summary.report(name, typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: Fixture.names, typedTexts)
    func editingFromOrToTheActiveBlockLeavesTheOthers(name: String, typed: String) throws {
        let text = try Fixture.text(name)
        var summary = SelectionSummary()
        for seed in 0..<10 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            summary.check(excerpt(of: text, using: &random), count: 15, typing: typed, activating: true, using: &random)
        }
        summary.report("\(name), active", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: 0..<6 as Range<UInt64>, typedTexts)
    func editingFromOrToTheActiveBlockInARandomListLeavesTheOthers(batch: UInt64, typed: String) {
        var summary = SelectionSummary()
        for seed in (batch * 8)..<(batch * 8 + 8) {
            var random = SeededGenerator(seed: seed)
            summary.check(randomDocument(using: &random), count: 15, typing: typed, activating: true, using: &random)
        }
        summary.report("random lists \(batch), active", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: 0..<6 as Range<UInt64>)
    func typingOnAnActiveBlankLineInARandomListLeavesTheOthers(batch: UInt64) {
        var summary = SelectionSummary()
        for seed in (batch * 25)..<(batch * 25 + 25) {
            var random = SeededGenerator(seed: seed)
            summary.checkTypingOnEveryBlankLine(of: randomDocument(using: &random))
        }
        summary.report("random lists \(batch), blank lines", typing: "X")
        #expect(summary.problems == [])
    }

    @Test(arguments: Fixture.names, typedTexts)
    func replacingAnyWholeBlockLeavesTheOthers(name: String, typed: String) throws {
        let page = Page(try Fixture.text(name))
        var summary = SelectionSummary()
        summary.checkEveryWholeBlock(of: page, typing: typed, step: max(1, page.blocks.count / 60))
        summary.report("\(name), whole blocks", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: [
        "- ab\n    - cd\n    - ef\n- gh", "xy\n\n- ab\n    - cd\n    - ef\n- gh", "1. ab\n\n   cd\n2. ef\n3. gh", "xy\n\n1. ab\n\n   cd\n2. ef",
        "1. ab\n\n    ```sh\n    cd\n    ```\n\n2. ef", "xy\n\n- ab\n  - c d\n  - ef\n- gh", "- [ ] ab\n\n  cd\n  - [x] ef\n- [ ] gh",
        "> 1. ab\n>\n>    cd\n> 2. ef\n\ngh", "-\tab\n\t- cd\n\t\t- ef\n\n\tgh\n- ij", "- ab\n  - cd\n    - ef\n\n      gh\n  - ij\n- kl",
        "ab\n\n- cd\n\n  > ef\n  >\n  > - gh\n- ij", "# ab\n- cd\n\n      ef\n- gh", "10. ab\n\n    cd\n\n    - ef\n11. gh", "- - ab\n  - cd\n\n  ef\n- gh",
        "ab\n\n- cd\n\n  | e |\n  |---|\n  | f |\n- gh", "> - ab\n>     - cd\n>     - ef\n> - gh", "- ab\n\n  <p>\n  cd\n  </p>\n- ef",
    ], ["", "X"])
    func everySelectionInListsLeavesTheBlocksOutsideIntact(document: String, typed: String) {
        var summary = SelectionSummary()
        summary.checkEverySelection(in: document, typing: typed)
        summary.checkEveryWholeBlock(of: Page(document), typing: typed, step: 1)
        summary.report("small lists", typing: typed)
        #expect(summary.problems == [])
        #expect(summary.excludedForOtherBlocks == 0)
    }

    @Test(arguments: 0..<10 as Range<UInt64>, typedTexts)
    func editingInARandomListLeavesTheRest(batch: UInt64, typed: String) {
        var summary = SelectionSummary()
        for seed in (batch * 8)..<(batch * 8 + 8) {
            var random = SeededGenerator(seed: seed)
            let page = Page(randomDocument(using: &random))
            summary.check(page.buffer.text, count: 12, typing: typed, using: &random)
            summary.checkEveryWholeBlock(of: page, typing: typed, step: max(1, page.blocks.count / 8))
        }
        summary.report("random lists \(batch)", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: Fixture.names)
    func retypingInAFixtureEqualsTypingOver(name: String) throws {
        let text = try Fixture.text(name)
        var summary = RetypingSummary()
        for seed in 0..<10 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            summary.check(Page(excerpt(of: text, using: &random)), count: 30, using: &random)
        }
        summary.report(name)
        #expect(summary.problems == [])
    }

    @Test(arguments: 0..<10 as Range<UInt64>)
    func retypingInARandomListEqualsTypingOver(batch: UInt64) {
        var summary = RetypingSummary()
        for seed in (batch * 10)..<(batch * 10 + 10) {
            var random = SeededGenerator(seed: seed)
            summary.check(Page(randomDocument(using: &random)), count: 20, using: &random)
        }
        summary.report("random lists \(batch)")
        #expect(summary.problems == [])
    }

    @Test(arguments: 0..<10 as Range<UInt64>)
    func retypingInAMutatedFixtureEqualsTypingOver(batch: UInt64) throws {
        var summary = RetypingSummary()
        for (seed, text) in try mutatedFixtures(batch: batch) {
            var random = SeededGenerator(seed: ~seed)
            summary.check(Page(text.replacing("\r\n", with: "\n").replacing("\r", with: "\n")), count: 5, using: &random)
        }
        summary.report("mutations \(batch)")
        #expect(summary.problems == [])
    }

    @Test(arguments: 0..<10 as Range<UInt64>, typedTexts)
    func editingAcrossBlocksInAMutatedFixtureLeavesTheRest(batch: UInt64, typed: String) throws {
        var summary = SelectionSummary()
        for (seed, text) in try mutatedFixtures(batch: batch) {
            var random = SeededGenerator(seed: ~seed)
            let text = text.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
            summary.check(text, count: 4, typing: typed, using: &random)
        }
        summary.report("mutations \(batch)", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: [
        "- ```\n  a\n\n  b c\n\td\n  ```\n\ne", "- ```\n\ta\n\tb\n  c\n  ```\n\nd", "> ```\n>a\n>\n>   c\n> ```\n\nd", "  ```\na\nb\n   c\n  ```\n\nd",
        "> - ```\n>   a\n>\n>\tb\n>    c\n>   ```\n\nd", "1. ```\n    b\n\te f\n\n   ```", "- [ ] a\n\n  ~~~\n  b\n\n c\n  ~~~", "1. > ```\n   >a\n   > b\n   >\n   > ```",
        "```\na\n\n b\n```\n\nc", "- a\n\n  ```\n  b\n\n  c\n  ```\n\n  d", "-\t```\n\ta\n\n\tb\n\t```", "- - ```\n    a\n\n    b\n    ```",
    ], ["", "X", "X\nY", " ", "\n", "X\n\n  Y\n"])
    func everySelectionInCodeKeepsTheRestOfTheCode(document: String, typed: String) throws {
        let page = Page(document)
        let index = try #require(page.blocks.firstIndex { if case .code = $0.block.kind { true } else { false } })
        let before = page.blocks[index]
        let units = Array(before.text.utf16)
        for start in 0...units.count {
            for end in start...units.count where start..<end != 0..<units.count {
                let places = [start, end].map { DisplayPosition(block: index, offset: $0) }
                let result = SelectionEditor.edits(in: page, replacing: places[0], places[1], with: typed)
                let source = String(decoding: applying(result.edits, to: Array(document.utf16)), as: UTF16.self)
                let after = Page(source)
                let expected = String(decoding: units[..<start] + Array(typed.utf16) + units[end...], as: UTF16.self)
                let name = "\(document.debugDescription) \(start)..<\(end) gives \(source.debugDescription)"
                #expect(after.blocks.map(\.text) == page.blocks.enumerated().map { $0 == index ? expected : $1.text }, "\(name)")
                let caret = after.blocks[index].map.display(forSource: result.cursor - after.blocks[index].block.range.lowerBound)
                #expect(caret == start + typed.utf16.count, "\(name)")
            }
        }
    }

    @Test(arguments: [
        "ab\n\n- cd\n- e\n\n  f", "# a\nbc\n***\nd", "ab\n\n```\nc\nd\n```\n\ne", "> a\n> b\n>\n> - c\n>\n>   d\n\ne", "1. a\n2. b\n3. c\n\nd",
        "ab\n===\n\ncd\n---\ne", "a\n\n| b |\n|---|\n| c |\n\nd", "- a\n\n  ```\n  b\n\n  c\n  ```\n- d", "1.  a\n\n    b\n\n        c\n\n    d",
        "> [!TIP]\n> a\n>\n> b\n\n<div>\na\n</div>\n\nc", "- a\n  - b\n    - c\n  - d\n- e", "---\na: b\n---\n\nc\n\n[d]: e\n\nf",
        "- [ ] a\n- [x] b\n\n  > c\n  > d\n\n  e", "    a\n\n    b\n\nc\n\n    d", "a **bc** d\n\n*e* f\n\n`g`",
    ], typedTexts)
    func everySelectionAcrossBlocksLeavesTheRest(document: String, typed: String) {
        var summary = SelectionSummary()
        summary.checkEverySelection(in: document, typing: typed)
        summary.report("small documents", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: Fixture.names)
    func copiedMarkdownShowsTheSelection(name: String) throws {
        let text = try Fixture.text(name)
        var checked = 0
        var excluded = 0
        var problems: [String] = []
        for seed in 0..<6 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            let page = Page(excerpt(of: text, using: &random))
            let definitions = LinkDefinitions(blocks: page.blocks.map(\.block), in: page.buffer.text)
            for _ in 0..<50 {
                let first = Int.random(in: 0..<page.blocks.count, using: &random)
                let last = min(page.blocks.count - 1, first + Int.random(in: 0...3, using: &random))
                let offsets = [first, last].map { boundaries(of: page.blocks[$0].text).sorted().randomElement(using: &random)! }
                let (start, end) = first == last ? (offsets.min()!, offsets.max()!) : (offsets[0], offsets[1])
                let places = (DisplayPosition(block: first, offset: start), DisplayPosition(block: last, offset: end))
                let markdown = SelectedMarkdown(page, from: places.0, to: places.1).text
                let selected = (first...last).map { index in
                    let units = Array(page.blocks[index].text.utf16)
                    return String(decoding: units[(index == first ? start : 0)..<(index == last ? end : units.count)], as: UTF16.self)
                }.joined(separator: "\n")
                checked += 1
                let rendered = BlockRenderer.render(BlockParser.parse(markdown), in: markdown, definitions: definitions, active: nil)
                let shown = rendered.map(\.text).joined(separator: "\n")
                if shown.filter({ !$0.isWhitespace }) == selected.filter({ !$0.isWhitespace }) { continue }
                if first == last, markdown == selected { continue }
                let isLastCut = end < page.blocks[last].text.utf16.count
                let cut = (start > 0 ? [page.blocks[first]] : []) + (isLastCut ? [page.blocks[last]] : [])
                if cut.contains(where: { [.html, .linkDefinitions].contains($0.block.kind) || $0.source.contains("\n|--") }) {
                    excluded += 1
                    continue
                }
                let sources = [first, last].map { page.blocks[$0].source.debugDescription }
                problems.append("\(sources[0]) \(start) to \(sources[1]) \(end) gives \(markdown.debugDescription)")
            }
        }
        print("Copied from \(name): \(checked) checked, cut html, definition, or table \(excluded)")
        #expect(problems == [])
    }

    @MainActor @Test(arguments: Fixture.names, 0..<3 as Range<UInt64>)
    func selectionEditsKeepTheModelRight(name: String, seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        let text = try Fixture.text(name)
        let model = PageModel(source: excerpt(of: text, using: &random))
        for step in 0..<40 {
            let first = Int.random(in: 0..<model.blocks.count, using: &random)
            let last = min(model.blocks.count - 1, first + [0, 0, 1, 2].randomElement(using: &random)!)
            let places = [first, last].map { index in
                DisplayPosition(block: index, offset: boundaries(of: model.blocks[index].text).sorted().randomElement(using: &random)!)
            }
            let typed = ["", "x", "\n", "a\n\nb", "# "].randomElement(using: &random)!
            let old = model.blocks
            let source = model.source
            let edits = model.edits(replacing: places[0], places[1], with: typed)
            let result = model.apply(edits.edits, cursor: edits.cursor)
            let name = "\(name) \(seed) step \(step) \(edits.edits)"
            #expect(problem(replaying: result.changes, on: old, gives: model) == nil, "\(name)")
            #expect(stateProblem(model) == nil, "\(name)")
            #expect(uncoveredText(in: model) == "", "\(name)")
            let restored = PageModel(source: model.source)
            _ = restored.apply(result.inverse, cursor: nil)
            #expect(Array(restored.source.utf16) == Array(source.utf16), "\(name)")
            _ = await model.reparse()
            #expect(problem(comparing: model, to: fresh(model)) == nil, "\(name)")
        }
    }
}
