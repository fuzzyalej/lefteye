import Foundation
import Testing

@testable import LefteyeCore

@MainActor @Suite struct ActivationTests {
    @Test func activateSwapsTwoBlocks() {
        let model = PageModel(source: "a **b**\n\nc\n\n# D")
        #expect(model.activate(at: 1).map(\.replaced) == [0..<1])
        let changes = model.activate(at: 13)
        #expect(changes.map(\.replaced) == [0..<1, 2..<3])
        #expect(changes.map { $0.blocks.map(\.text) } == [["a b"], ["# D"]])
        #expect(model.activeIndex == 2)
        #expect(model.cursor == 13)
        #expect(model.blocks.map(\.isActive) == [false, false, true])
    }

    @Test func movingInsideTheActiveBlockChangesNothing() {
        let model = PageModel(source: "abc\n\nd")
        _ = model.activate(at: 0)
        #expect(model.activate(at: 3) == [])
        #expect(model.cursor == 3)
    }

    @Test func nilLeavesNoBlockActive() {
        let model = PageModel(source: "*a*\n\nb")
        _ = model.activate(at: 1)
        #expect(model.activate(at: nil).map(\.replaced) == [0..<1])
        #expect(model.activeIndex == nil)
        #expect(model.cursor == nil)
        #expect(model.blocks.map(\.text) == ["a", "b"])
    }

    @Test(arguments: [("", 0, 0), ("\n\n", 1, 0), ("a\n", 2, 1), ("a\n\n\nb", 3, 1), ("- a\n\n  b", 4, 1), ("\na", 0, 0), ("a\n  \nb", 3, 1)])
    func blankPositionGetsABlock(source: String, offset: Int, index: Int) throws {
        let model = PageModel(source: source)
        let before = model.blocks
        let changes = model.activate(at: offset)
        #expect(changes.map(\.replaced) == [index..<index])
        try #require(model.activeIndex == index)
        #expect(model.blocks[index].block == Block(kind: .paragraph, containers: [], range: offset..<offset))
        #expect(model.blocks[index].text == "")
        #expect(model.blocks[index].isActive)
        #expect(model.activate(at: nil).map(\.replaced) == [index..<(index + 1)])
        #expect(model.blocks == before)
        #expect(model.source == source)
    }

    @Test func blankBlockMovesWithTheCursor() {
        let model = PageModel(source: "a\n\n\n\nb")
        _ = model.activate(at: 3)
        #expect(model.activate(at: 4) == [])
        #expect(model.blocks[1].block.range == 4..<4)
        #expect(model.activate(at: 6).count == 2)
        #expect(model.blocks.map(\.text) == ["a", "b"])
    }

    @Test(arguments: ["1. a\n   -\t [x] \n     b\n     - [X] c\n\nd", "-\t [x] \n  b\n  - c\n\nd"])
    func parsedBlocksAreNeverEmpty(source: String) {
        #expect(PageModel(source: source).blocks.allSatisfy { !$0.block.range.isEmpty })
    }

    @Test func outOfRangeOffsetsClamp() {
        let model = PageModel(source: "a\n\nb")
        _ = model.activate(at: .max)
        #expect(model.cursor == 4)
        _ = model.activate(at: .min)
        #expect(model.cursor == 0)
    }

    @Test func positionIsInTheBlockThatHoldsTheOffset() {
        let model = PageModel(source: "a **b**\n\n\nc")
        #expect(model.position(forSource: 4) == DisplayPosition(block: 0, offset: 2))
        #expect(model.position(forSource: 10) == DisplayPosition(block: 1, offset: 0))
        #expect(model.position(forSource: 8) == nil)
        #expect(model.position(forSource: -1) == nil)
        #expect(model.position(forSource: 12) == nil)
        _ = model.activate(at: 4)
        #expect(model.position(forSource: 4) == DisplayPosition(block: 0, offset: 4))
    }
}

@MainActor @Suite struct ApplyTests {
    @discardableResult
    private func type(_ text: String, at offset: Int, in model: PageModel) -> EditResult {
        model.apply([SourceEdit(range: offset..<offset, replacement: text)], cursor: offset + text.utf16.count)
    }

    private func kinds(_ model: PageModel) -> [Block.Kind] {
        model.blocks.map(\.block.kind)
    }

    @Test func typingChangesOneBlock() {
        let model = PageModel(source: "a\n\nb **c**\n\nd")
        _ = model.activate(at: 4)
        let result = type("x", at: 4, in: model)
        #expect(result.changes.map(\.replaced) == [1..<2])
        #expect(result.changes.map { $0.blocks.map(\.text) } == [["bx **c**"]])
        #expect(result.inverse == [SourceEdit(range: 4..<5, replacement: "")])
        #expect(model.source == "a\n\nbx **c**\n\nd")
        #expect(model.blocks.map(\.block.range) == [0..<1, 3..<11, 13..<14])
        #expect(model.activeIndex == 1)
    }

    @Test func severalEditsAreOneStep() {
        let model = PageModel(source: "aa bb\n\ncc")
        let edits = [
            SourceEdit(range: 0..<1, replacement: "xyz"), SourceEdit(range: 1..<1, replacement: "-"),
            SourceEdit(range: 3..<5, replacement: ""), SourceEdit(range: 7..<9, replacement: "😀"),
        ]
        let result = model.apply(edits, cursor: nil)
        #expect(model.source == "xyz-a \n\n😀")
        #expect(result.inverse.count == 4)
        #expect(model.activeIndex == nil)
        let back = model.apply(result.inverse, cursor: 0)
        #expect(model.source == "aa bb\n\ncc")
        #expect(back.inverse == edits)
        #expect(model.activeIndex == 0)
    }

    @Test func lineEndingsInReplacementsAreConverted() {
        let model = PageModel(source: "a")
        let result = model.apply([SourceEdit(range: 1..<1, replacement: "b\r\nc\rd\n\r\n")], cursor: 7)
        #expect(Array(model.source.utf16) == Array("ab\nc\nd\n\n".utf16))
        #expect(result.inverse == [SourceEdit(range: 1..<8, replacement: "")])
    }

    @Test func invalidRangesAreClamped() {
        let model = PageModel(source: "a😀b")
        let result = model.apply(
            [SourceEdit(range: -5..<0, replacement: "x"), SourceEdit(range: 2..<2, replacement: "y"), SourceEdit(range: 1..<90, replacement: "z")], cursor: 99)
        #expect(model.cursor == model.source.utf16.count)
        _ = model.apply(result.inverse, cursor: nil)
        #expect(model.source == "a😀b")
        _ = model.apply([], cursor: 1)
        #expect(model.cursor == 1)
    }

    @Test func cursorInAnotherBlockActivatesIt() {
        let model = PageModel(source: "*a*\n\n*b*\n\n*c*")
        _ = model.activate(at: 0)
        let old = model.blocks
        let result = model.apply([SourceEdit(range: 6..<7, replacement: "x")], cursor: 12)
        #expect(model.blocks.map(\.text) == ["a", "x", "*c*"])
        #expect(model.activeIndex == 2)
        #expect(replay(result.changes, on: old).map(\.text) == ["a", "x", "*c*"])
        #expect(result.changes.flatMap(\.blocks).count == 3)
    }

    @Test func shiftedBlocksAreNotChanges() {
        let model = PageModel(source: "a\n\nb\n\nc")
        let result = model.apply([SourceEdit(range: 1..<2, replacement: "\n\n")], cursor: nil)
        #expect(result.changes == [])
        #expect(model.blocks.map(\.block.range) == [0..<1, 4..<5, 7..<8])
    }

    @Test func structureUpdatesAtOnce() {
        let model = PageModel(source: "a\n\nb c\n\nd")
        type("# ", at: 3, in: model)
        #expect(kinds(model) == [.paragraph, .heading(1), .paragraph])
        type("\n\n", at: 6, in: model)
        #expect(model.blocks.map(\.text) == ["a", "b", " c", "d"])
        #expect(kinds(model) == [.paragraph, .heading(1), .paragraph, .paragraph])
        #expect(model.activeIndex == 2)
        type("- ", at: 8, in: model)
        #expect(model.blocks[2].block.containers == [.bullet(first: true)])
    }

    @Test func removedBlankLineJoinsTheNextBlockAtOnce() {
        let model = PageModel(source: "a\n\nb\n\nc\n\nd")
        _ = model.apply([SourceEdit(range: 4..<5, replacement: "")], cursor: nil)
        #expect(model.blocks.map(\.text) == ["a", "b c", "d"])
        _ = model.apply([SourceEdit(range: 4..<4, replacement: "\n")], cursor: nil)
        #expect(model.blocks.map(\.text) == ["a", "b", "c", "d"])
    }

    @Test func returnCreatesALineToTypeOn() {
        let model = PageModel(source: "a\n\nb")
        _ = model.activate(at: 1)
        type("\n\n", at: 1, in: model)
        #expect(model.blocks.map(\.text) == ["a", "", "b"])
        #expect(model.activeIndex == 1)
        let result = type("x", at: 3, in: model)
        #expect(result.changes.map(\.replaced) == [1..<2])
        #expect(model.blocks.map(\.text) == ["a", "x", "b"])
        _ = model.apply([SourceEdit(range: 3..<4, replacement: "")], cursor: 3)
        #expect(model.blocks.map(\.text) == ["a", "", "b"])
        #expect(model.activate(at: 0).count == 2)
        #expect(model.blocks.map(\.text) == ["a", "b"])
    }

    @Test func emptyFileCanBeTypedInto() {
        let model = PageModel(source: "")
        _ = model.activate(at: 0)
        type("#", at: 0, in: model)
        type(" ", at: 1, in: model)
        type("a", at: 2, in: model)
        #expect(model.blocks.map(\.text) == ["# a"])
        #expect(kinds(model) == [.heading(1)])
        _ = model.apply([SourceEdit(range: 0..<3, replacement: "")], cursor: 0)
        #expect(model.blocks.map(\.text) == [""])
        #expect(model.activeIndex == 0)
    }

    @Test func aRegionInTheMiddleHasNoFrontMatter() {
        let model = PageModel(source: "a\n\n---\n\nb: c\n\n---\n\nd")
        _ = model.apply([SourceEdit(range: 10..<11, replacement: "x")], cursor: nil)
        #expect(kinds(model) == [.paragraph, .rule, .paragraph, .rule, .paragraph])
        let start = PageModel(source: "\n---\nb: c\n---\n\nd")
        _ = start.apply([SourceEdit(range: 0..<1, replacement: "")], cursor: nil)
        #expect(kinds(start) == [.frontMatter, .paragraph])
    }

    @Test func regionUsesTheDefinitionsOfTheFile() {
        let model = PageModel(source: "[a]\n\n![b][q]\n\nc\n\nd\n\ne\n\n[a]: u\n[q]: v")
        _ = model.apply([SourceEdit(range: 3..<3, replacement: " x")], cursor: nil)
        #expect(model.blocks[0].text == "a x")
        _ = model.apply([SourceEdit(range: 7..<7, replacement: "\n")], cursor: nil)
        #expect(model.blocks[1].block.kind == .image)
    }

    @Test func canonicallyEquivalentTextIsAChange() async {
        let model = PageModel(source: "caf\u{E9} a\n\nb")
        let result = model.apply([SourceEdit(range: 3..<4, replacement: "e\u{301}")], cursor: nil)
        #expect(result.changes.count == 1)
        #expect(Array(model.blocks[0].source.utf16) == Array("cafe\u{301} a".utf16))
        #expect(model.blocks.map(\.block.range) == [0..<7, 9..<10])
    }

    @Test func aLargeRegionKeepsItsKinds() async {
        let items = (0..<6000).map { "- item number \($0)" }.joined(separator: "\n")
        let model = PageModel(source: items)
        let offset = model.blocks[3000].block.range.upperBound
        let result = type("x\n\n# y", at: offset, in: model)
        #expect(result.changes.map(\.replaced) == [3000..<3001])
        #expect(model.blocks.count == 6000)
        #expect(model.blocks[3000].block.kind == .paragraph)
        #expect(model.blocks[3000].source.hasSuffix("x\n\n# y"))
        #expect(await model.reparse() != [])
        #expect(problem(comparing: model, to: fresh(model)) == nil)
    }

    @Test func aLargeRegionStillCoversEveryLine() async {
        let code = (0..<9000).map { "    line \($0)" }.joined(separator: "\n")
        let source = "- a\n- b\n\n  c\n\n\n\n" + code.replacing("    line", with: "  line") + "\n\n- z"
        for (range, text) in [(0..<5, ""), (5..<5, "\n\n"), (1..<9, "x"), (13..<14, "new"), (14..<14, "p\n\nq"), (3..<3, "\n"), (0..<3, ""), (4..<12, "\n\n\n")] {
            let model = PageModel(source: source)
            let old = model.blocks
            let result = model.apply([SourceEdit(range: range, replacement: text)], cursor: range.lowerBound + text.utf16.count)
            #expect(uncoveredText(in: model) == "")
            #expect(problem(replaying: result.changes, on: old, gives: model) == nil)
            _ = model.apply(result.inverse, cursor: nil)
            #expect(model.source == source)
            #expect(uncoveredText(in: model) == "")
        }
    }

    @Test func editsFarApartUpdateEveryBlock() {
        let source = (0..<9000).map { "paragraph \($0) **bold**" }.joined(separator: "\n\n")
        let model = PageModel(source: source)
        let old = model.blocks
        let edits = [5, 4000, 8999].map { SourceEdit(range: old[$0].block.range.lowerBound..<(old[$0].block.range.lowerBound + 9), replacement: "# P") }
        let result = model.apply(edits, cursor: nil)
        #expect(result.changes.map(\.replaced) == [5..<6, 4000..<4001, 8999..<9000])
        #expect(problem(comparing: model, to: fresh(model)) == nil)
        #expect(problem(replaying: result.changes, on: old, gives: model) == nil)
    }
}

@MainActor @Suite struct ReparseTests {
    @Test func unclosedFenceKeepsText() async {
        let model = PageModel(source: "a\n\nb\n\nc\n")
        _ = model.apply([SourceEdit(range: 0..<0, replacement: "```\n")], cursor: 3)
        let old = model.blocks
        let changes = await model.reparse()
        #expect(model.source == "```\na\n\nb\n\nc\n")
        #expect(model.blocks.count == 1)
        #expect(model.activeIndex == 0)
        #expect(model.cursor == 3)
        #expect(problem(replaying: changes, on: old, gives: model) == nil)
    }

    @Test(arguments: [false, true]) func staleReparseIsDropped(parseEndsBeforeTheEdit: Bool) async {
        let model = PageModel(source: try! Fixture.text("commonmark-spec"))
        _ = model.apply([SourceEdit(range: 0..<0, replacement: "```\n")], cursor: 3)
        let stale = model.startParse()
        if parseEndsBeforeTheEdit { #expect(await stale.task.value != nil) }
        _ = model.apply([SourceEdit(range: 0..<4, replacement: "x")], cursor: 1)
        let blocks = model.blocks
        #expect(await model.finish(stale) == [])
        #expect(model.blocks == blocks)
        #expect(model.source.hasPrefix("x"))
    }

    @Test func newParseCancelsAnOutdatedOne() async {
        let model = PageModel(source: try! Fixture.text("commonmark-spec"))
        let first = model.startParse()
        let second = model.startParse()
        #expect(!first.task.isCancelled)
        _ = model.apply([SourceEdit(range: 0..<0, replacement: "```\n")], cursor: 3)
        let third = model.startParse()
        #expect(second.task.isCancelled)
        #expect(await model.finish(second) == [])
        #expect(await model.finish(third) != [])
        #expect(!model.holdsParse)
        #expect(problem(comparing: model, to: fresh(model)) == nil)
    }

    @Test func cursorCanMoveDuringAReparse() async {
        let model = PageModel(source: try! Fixture.text("commonmark-spec"))
        _ = model.apply([SourceEdit(range: 0..<0, replacement: "a\n\n\n")], cursor: 1)
        var old = model.blocks
        let running = model.startParse()
        old = replay(model.activate(at: 3), on: old)
        let changes = await model.finish(running)
        #expect(model.cursor == 3)
        #expect(problem(comparing: model, to: fresh(model)) == nil)
        #expect(problem(replaying: changes, on: old, gives: model) == nil)
    }

    @Test func unchangedSourceGivesNoChanges() async {
        let model = PageModel(source: try! Fixture.text("nested-lists"))
        _ = model.activate(at: 40)
        #expect(await model.reparse() == [])
        _ = model.activate(at: 8)
        #expect(await model.reparse() == [])
    }

    @Test func newDefinitionUpdatesItsLinks() async {
        let model = PageModel(source: "[a] b\n\nc\n\n![x][a]\n\nd\n\ne\n\nf")
        _ = model.apply([SourceEdit(range: 26..<26, replacement: "\n\n[a]: u")], cursor: nil)
        #expect(model.blocks[0].text == "[a] b")
        let changes = await model.reparse()
        #expect(changes.map(\.replaced) == [0..<1, 2..<3])
        #expect(model.blocks[0].text == "a b")
        #expect(model.blocks[2].block.kind == .image)
        _ = model.apply([SourceEdit(range: 33..<34, replacement: "\u{E9}")], cursor: nil)
        _ = await model.reparse()
        _ = model.apply([SourceEdit(range: 33..<34, replacement: "e\u{301}")], cursor: nil)
        _ = await model.reparse()
        #expect(model.blocks[0].runs.contains { $0.styles.contains { if case .link(let url) = $0 { url.utf16.count == 2 } else { false } } })
    }

    @Test func blocksBelowAChangedMarkerUpdate() async {
        let model = PageModel(source: "- a\n\n        code\n\nb")
        #expect(model.blocks[1].text == "  code")
        _ = model.apply([SourceEdit(range: 1..<2, replacement: "  ")], cursor: nil)
        #expect(model.blocks[1].text == " code")
        _ = await model.reparse()
        #expect(problem(comparing: model, to: fresh(model)) == nil)
    }
}

@MainActor @Suite struct PageModelPropertyTests {
    @Test(arguments: Fixture.names)
    func inverseRestoresSource(name: String) throws {
        let source = try Fixture.text(name)
        var random = SeededGenerator(seed: 1)
        for _ in 0..<200 {
            let model = PageModel(source: excerpt(of: source, using: &random))
            let original = Array(model.source.utf16)
            let edits = randomEdits(in: model.source, using: &random)
            let result = model.apply(edits.edits, cursor: edits.cursor)
            #expect(Array(model.source.utf16) == applying(edits.edits, to: original))
            let edited = model.source
            let redo = model.apply(result.inverse, cursor: nil).inverse
            #expect(Array(model.source.utf16) == original)
            _ = model.apply(redo, cursor: nil)
            #expect(Array(model.source.utf16) == Array(edited.utf16))
        }
    }

    @Test(arguments: Fixture.names, 0..<6 as Range<UInt64>)
    func modelMatchesFreshParse(name: String, seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        let text = try Fixture.text(name)
        let model = PageModel(source: excerpt(of: text, using: &random))
        for step in 0..<60 {
            let old = model.blocks
            let before = Array(model.source.utf16)
            let edits = randomEdits(in: model.source, near: model.cursor, using: &random)
            let result = model.apply(edits.edits, cursor: edits.cursor)
            let name = "\(name) \(seed) step \(step) \(edits.edits)"
            #expect(Array(model.source.utf16) == applying(edits.edits, to: before), "\(name)")
            #expect(problem(replaying: result.changes, on: old, gives: model) == nil, "\(name)")
            #expect(stateProblem(model) == nil, "\(name)")
            #expect(uncoveredText(in: model) == "", "\(name)")
            if step % 3 == 0 {
                let old = model.blocks
                let changes = await model.reparse()
                #expect(problem(replaying: changes, on: old, gives: model) == nil, "\(name)")
                #expect(problem(comparing: model, to: fresh(model)) == nil, "\(name)")
            }
        }
    }

    @Test(arguments: 0..<6 as Range<UInt64>)
    func mutatedFixturesMatchAFreshParse(batch: UInt64) async throws {
        for (seed, text) in try mutatedFixtures(batch: batch) {
            var random = SeededGenerator(seed: seed)
            let model = PageModel(source: text.replacing("\r\n", with: "\n").replacing("\r", with: "\n"))
            for _ in 0..<4 {
                let old = model.blocks
                let edits = randomEdits(in: model.source, near: model.cursor, using: &random)
                let result = model.apply(edits.edits, cursor: edits.cursor)
                #expect(problem(replaying: result.changes, on: old, gives: model) == nil, "\(seed)")
                #expect(stateProblem(model) == nil, "\(seed)")
                #expect(uncoveredText(in: model) == "", "\(seed)")
            }
            _ = await model.reparse()
            #expect(problem(comparing: model, to: fresh(model)) == nil, "\(seed)")
        }
    }
}

@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["LEFTEYE_TIMING"] != nil), .serialized)
struct PageModelTimingTests {
    private func time(_ body: @MainActor () async -> Void) async -> Double {
        let start = ContinuousClock.now
        await body()
        return (ContinuousClock.now - start) / .milliseconds(1)
    }

    private func median(of count: Int, _ body: @MainActor () async -> Double) async -> Double {
        var times: [Double] = []
        for _ in 0..<count { times.append(await body()) }
        return times.sorted()[count / 2]
    }

    @Test(arguments: [(100_000, 2.0), (1_100_000, 4.0), (5_000_000, 8.0)])
    func editInTheMiddle(size: Int, limit: Double) async throws {
        let fixtures = try Fixture.names.map(Fixture.text).joined(separator: "\n\n") + "\n\n"
        var source = ""
        while source.utf8.count < size { source += fixtures }
        if size < fixtures.utf8.count { source = String(decoding: Array(source.utf8)[..<size], as: UTF8.self) }
        let start = await median(of: 5) { await time { _ = PageModel(source: source) } }
        let model = PageModel(source: source)
        let paragraph = model.blocks[(model.blocks.count / 2)...].first { $0.block.kind == .paragraph && $0.block.containers.isEmpty }
        var offset = try #require(paragraph).block.range.upperBound
        _ = model.activate(at: offset)
        func insert(_ text: String) {
            _ = model.apply([SourceEdit(range: offset..<offset, replacement: text)], cursor: offset + text.utf16.count)
            offset += text.utf16.count
        }
        let typing = await median(of: 101) { await time { insert("x") } }
        let breaking = await median(of: 101) {
            let duration = await time { insert("\n\n") }
            insert("y")
            return duration
        }
        let replacing = await median(of: 101) {
            await time {
                guard let position = model.position(forSource: offset) else { return }
                _ = model.edits(replacing: position, position, with: "x")
            }
        }
        let reparsing = await median(of: 5) { await time { _ = await model.reparse() } }
        let during = await median(of: 5) {
            let running = model.startParse()
            let duration = await time { insert("x") }
            _ = await model.finish(running)
            return duration
        }
        let copying = await median(of: 5) {
            let end = DisplayPosition(block: model.blocks.count - 1, offset: .max)
            return await time { _ = model.markdown(from: DisplayPosition(block: 0, offset: 0), to: end) }
        }
        let names = ["init", "character", "Return", "edits", "character during reparse", "reparse", "copy all"]
        let values = zip(names, [start, typing, breaking, replacing, during, reparsing, copying]).map { "\($0) \(String(format: "%.2f", $1)) ms" }
        print("Timing \(source.utf8.count) bytes, \(model.blocks.count) blocks: \(values.joined(separator: ", "))")
        #expect(typing < limit)
        #expect(breaking < limit)
        #expect(copying < 50)
    }

    @Test func copyAndDeleteInAnItemWithManyChildren() async {
        let model = PageModel(source: "- parent\n" + (0..<20_000).map { "  - child \($0)\n" }.joined())
        let end = DisplayPosition(block: model.blocks.count - 1, offset: .max)
        let copying = await median(of: 5) { await time { _ = model.markdown(from: DisplayPosition(block: 0, offset: 0), to: end) } }
        let partly = await median(of: 5) { await time { _ = model.markdown(from: DisplayPosition(block: 0, offset: 3), to: end) } }
        let (start, stop) = (DisplayPosition(block: 0, offset: 0), DisplayPosition(block: 0, offset: 6))
        let deleting = await median(of: 5) { await time { _ = model.edits(replacing: start, stop, with: "") } }
        let values = [copying, partly, deleting].map { String(format: "%.2f ms", $0) }
        print("Timing 20,000 children: copy all \(values[0]), copy from inside the parent \(values[1]), delete the parent's text \(values[2])")
        #expect(copying < 20)
        #expect(partly < 20)
    }
}
