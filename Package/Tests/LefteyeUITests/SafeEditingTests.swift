import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct SafeEditingTests {
    private static let fenced = "first\n\nsecond\n\nthird\n\nlast paragraph"

    @Test func aReparseThatMergesBlocksKeepsTheCaretInALaterBlock() async {
        let page = EditingPage(Self.fenced)
        defer { page.finish() }
        page.textView.editing.reparseDelay = .seconds(3_600)
        page.caret(atSource: 0)
        page.type("```")
        page.textView.setSelectedRange(NSRange(location: page.location(of: "paragraph"), length: 0))
        page.textView.activateAtCaret()
        let before = page.model.blocks.count
        await page.textView.reparseNow()
        #expect(page.model.blocks.count < before)
        let offset = page.offset(of: "paragraph")
        #expect(page.textView.sourceSelection == offset..<offset)
        page.expectInStep()
    }

    @Test(arguments: ["caret", "selection", "all"])
    func anUnclosedFenceKeepsTheSelectionInALaterBlock(kind: String) async {
        let page = EditingPage(Self.fenced + "\n\nmore text after")
        defer { page.finish() }
        page.textView.editing.reparseDelay = .seconds(3_600)
        page.caret(atSource: 0)
        page.type("```")
        let wanted: Range<Int>
        switch kind {
        case "caret":
            page.textView.setSelectedRange(NSRange(location: page.location(of: "after"), length: 0))
            page.textView.activateAtCaret()
            wanted = page.offset(of: "after")..<page.offset(of: "after")
        case "selection":
            let start = page.location(of: "paragraph")
            page.textView.setSelectedRange(NSRange(location: start, length: page.location(of: "text after") - start))
            wanted = page.offset(of: "paragraph")..<page.offset(of: "text after")
        default:
            page.textView.selectAll(nil)
            wanted = 0..<page.source.utf16.count
        }
        let before = page.model.blocks.count
        await page.textView.reparseNow()
        #expect(page.model.blocks.count < before)
        #expect(page.textView.sourceSelection == wanted)
        page.expectInStep()
        page.type("Z")
        let fresh = page.source
        #expect(fresh.utf16.count == Self.fenced.utf16.count + "\n\nmore text after".utf16.count + 3 - wanted.count + 1)
        page.expectInStep("typed")
    }

    @Test func aDropThatOpensAFenceKeepsTheCaretInALaterBlock() async {
        let page = EditingPage("first\n\nsecond\n\nthird\n\nlast paragraph")
        defer { page.finish() }
        page.textView.editing.reparseDelay = .seconds(3_600)
        page.caret(atSource: page.offset(of: "last"))
        page.textView.drop("```", at: page.location(of: "first"), moving: nil)
        #expect(page.source == "```first\n\nsecond\n\nthird\n\nlast paragraph")
        #expect(page.textView.sourceSelection == 0..<3)
        page.click(page.point(at: page.location(of: "paragraph")))
        let offset = page.offset(of: "paragraph")
        #expect(page.textView.sourceSelection == offset..<offset)
        let before = page.model.blocks.count
        await page.textView.reparseNow()
        #expect(page.model.blocks.count < before)
        #expect(page.textView.sourceSelection == offset..<offset)
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == "first\n\nsecond\n\nthird\n\nlast paragraph")
        page.expectInStep("undone")
    }

    @Test func aDragMoveWithinTheFileKeepsTheMovedTextSelected() async {
        let source = "first\n\nsecond\n\nthird\n\nlast paragraph ```"
        let page = EditingPage(source)
        defer { page.finish() }
        page.textView.editing.reparseDelay = .seconds(3_600)
        page.caret(atSource: page.offset(of: "last"))
        let fence = (page.storage.string as NSString).range(of: "```")
        page.textView.setSelectedRange(fence)
        page.textView.drop("```", at: page.location(of: "first"), moving: fence)
        #expect(page.source == "```first\n\nsecond\n\nthird\n\nlast paragraph ")
        await page.textView.reparseNow()
        #expect(page.textView.sourceSelection == 0..<3)
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == source)
        page.expectInStep("undone")
    }

    @Test func positionsStaySafeWhenTheModelHasFewerBlocksThanThePage() async {
        let model = PageModel(source: "a\n\nb\n\nc")
        let page = AttributedPage(model: model, theme: .plain)
        page.apply(model.apply([SourceEdit(range: 0..<0, replacement: "```")], cursor: nil).changes)
        let shown = model.blocks.count
        _ = await model.reparse()
        #expect(model.blocks.count < shown)
        let length = page.storage.textStorage?.length ?? 0
        for location in 0...length {
            #expect((0...model.source.utf16.count).contains(page.sourceOffset(at: location)))
        }
        for offset in 0...model.source.utf16.count {
            #expect((0...length).contains(page.location(ofSource: offset)))
        }
    }

    @Test func deletingAMultiRangeSelectionRemovesEachRangeAsOneStep() {
        let source = "# Title here\n\nfirst **para** words\n\nsecond para words"
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: 4)
        let first = page.location(of: "first") + 1
        let second = page.location(of: "second") + 1
        let ranges = [NSRange(location: 2, length: 3), NSRange(location: first, length: 3), NSRange(location: second, length: 3)]
        page.textView.setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
        page.textView.deleteBackward(nil)
        #expect(page.source == "# le here\n\nft **para** words\n\nsnd para words")
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == source)
        page.expectInStep("undone")
        page.undo.redo()
        #expect(page.source == "# le here\n\nft **para** words\n\nsnd para words")
        page.expectInStep("redone")
    }

    @Test func typingOverAMultiRangeSelectionReplacesTheFirstRange() {
        let source = "first para words\n\nsecond para words"
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: 0)
        let ranges = [NSRange(location: page.location(of: "para"), length: 4), NSRange(location: page.location(of: "second"), length: 6)]
        page.textView.setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
        page.type("Q")
        #expect(page.source == "first Q words\n\nsecond para words")
        page.expectInStep()
    }

    @Test func aMultiRangeSelectionInsideOneBlockDeletesEachRange() {
        let source = "alpha beta gamma delta"
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: 0)
        let ranges = [NSRange(location: 0, length: 2), NSRange(location: 6, length: 2), NSRange(location: 17, length: 2)]
        page.textView.setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
        page.textView.deleteBackward(nil)
        #expect(page.source == "pha ta gamma lta")
        #expect(page.textView.sourceSelection == 0..<0)
        page.expectInStep()
    }

    @Test(arguments: ["```\nx\n```", "| a |\n|---|\n| b |", "- item", "# Head", "para"])
    func clickingBelowAFileWithoutAFinalNewlineStartsAParagraph(source: String) {
        let page = EditingPage(source)
        defer { page.finish() }
        page.click(CGPoint(x: page.textView.bounds.midX, y: page.textView.bounds.maxY - 20))
        page.type("z")
        #expect(page.source == source + "\n\nz")
        #expect(page.model.blocks.last?.source == "z")
        page.expectInStep()
        page.type("y")
        #expect(page.source == source + "\n\nzy")
        page.undo.undo()
        #expect(page.source == source)
        page.expectInStep("undone")
    }

    @Test func movingTheCaretAfterClickingBelowTypesAtTheCaret() {
        let page = EditingPage("para")
        defer { page.finish() }
        page.click(CGPoint(x: page.textView.bounds.midX, y: page.textView.bounds.maxY - 20))
        page.textView.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        page.type("z")
        #expect(page.source == "parza")
    }

    @Test func aPasteIsItsOwnUndoStep() {
        let page = EditingPage("first para")
        defer { page.finish() }
        page.caret(atSource: 5)
        page.type("a")
        page.type("b")
        page.pasteboard.clearContents()
        page.pasteboard.setString("PASTED", forType: .string)
        page.textView.paste(nil)
        page.type("c")
        #expect(page.source == "firstabPASTEDc para")
        page.undo.undo()
        #expect(page.source == "firstabPASTED para")
        page.undo.undo()
        #expect(page.source == "firstab para")
        page.undo.undo()
        #expect(page.source == "first para")
        page.pasteboard.setString("two\nlines", forType: .string)
        page.textView.paste(nil)
        page.type("d")
        page.undo.undo()
        #expect(page.source == "firsttwo\nlines para")
        page.expectInStep()
    }

    @Test func aCutIsItsOwnUndoStep() {
        let page = EditingPage("first para")
        defer { page.finish() }
        page.caret(atSource: 5)
        page.type("ab")
        page.textView.setSelectedRange(NSRange(location: 0, length: 2))
        page.textView.cut(nil)
        #expect(page.source == "rstab para")
        page.undo.undo()
        #expect(page.source == "firstab para")
    }

    @Test func leftAndRightArrowActivateTheBlockAtTheCaretWhenReading() {
        let page = EditingPage("first para\n\nsecond")
        defer { page.finish() }
        page.caret(atSource: 5)
        page.textView.cancelOperation(nil)
        #expect(page.model.activeIndex == nil)
        page.textView.doCommand(by: #selector(NSResponder.moveRight(_:)))
        #expect(page.model.activeIndex == 0)
        #expect(page.textView.sourceSelection == 5..<5)
        page.textView.doCommand(by: #selector(NSResponder.moveRight(_:)))
        page.type("Q")
        #expect(page.source == "first Qpara\n\nsecond")
        page.textView.cancelOperation(nil)
        page.textView.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        #expect(page.model.activeIndex == 0)
        #expect(page.textView.sourceSelection == 7..<7)
        page.expectInStep()
    }

    @Test(arguments: [
        (#selector(NSResponder.insertLineBreak(_:)), "first\\\n para"),
        (#selector(NSResponder.insertParagraphSeparator(_:)), "first\n\n para"),
    ])
    func lineAndParagraphSeparatorsWriteANewline(command: Selector, expected: String) {
        let page = EditingPage("first para")
        defer { page.finish() }
        page.caret(atSource: 5)
        page.textView.doCommand(by: command)
        #expect(page.source == expected)
        #expect(!page.source.contains("\u{2028}") && !page.source.contains("\u{2029}"))
        page.expectInStep()
    }

    @Test func changingTheTextSizeWaitsForTheComposition() {
        let page = EditingPage("para")
        defer { page.finish() }
        page.open.controller.makeTextBigger(nil)
        page.caret(atSource: 2)
        page.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let item = NSMenuItem(title: "", action: #selector(PageViewController.makeTextStandardSize(_:)), keyEquivalent: "")
        #expect(!page.open.controller.validateMenuItem(item))
        page.open.controller.makeTextStandardSize(nil)
        #expect(page.textView.hasMarkedText())
        page.type("漢")
        #expect(page.source == "pa漢ra")
        #expect(page.open.controller.validateMenuItem(item))
        page.open.controller.makeTextStandardSize(nil)
        #expect(page.source == "pa漢ra")
        page.expectInStep()
    }

    @Test(arguments: [false, true], [false, true])
    func cancellingACompositionThatChangedTheBlocksLeavesThePageInStep(bigger: Bool, unmarks: Bool) {
        let source = "para\n\n# Head\n\nnext"
        let page = EditingPage(source)
        defer { page.finish() }
        if bigger { page.open.controller.makeTextBigger(nil) }
        page.caret(atSource: page.offset(of: "Head"))
        let view = page.textView
        view.setSelectedRange(NSRange(location: page.location(of: "# Head"), length: 0))
        view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(page.page.isOutOfStep)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        if unmarks { view.unmarkText() }
        #expect(page.source == source)
        #expect(!page.page.isOutOfStep)
        page.expectInStep()
        page.type("Q")
        #expect(page.source == "para\n\nQ# Head\n\nnext")
        page.expectInStep("typed")
    }

    @Test func undoingADeleteAcrossALoneCarriageReturnRestoresIt() {
        let source = "line two\n\rmore text"
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: 4)
        let start = page.location(of: "two")
        let end = page.location(of: "text")
        page.textView.setSelectedRange(NSRange(location: start, length: end - start))
        page.textView.deleteBackward(nil)
        #expect(page.source == "line text")
        page.undo.undo()
        #expect(page.source.utf8.elementsEqual(source.utf8))
        page.undo.redo()
        #expect(page.source == "line text")
    }
}
