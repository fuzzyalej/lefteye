import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
struct SkippedRangesTests {
    static let source = "alpha beta gamma delta\n\nsecond para here"

    static func selectThreeRanges(_ page: EditingPage) {
        page.caret(atSource: 0)
        let ranges = [NSRange(location: 0, length: 2), NSRange(location: 6, length: 2), NSRange(location: 26, length: 3)]
        page.textView.setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
    }

    @Test(arguments: [
        #selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.deleteWordForward(_:)),
        #selector(NSResponder.deleteToEndOfParagraph(_:)), #selector(NSResponder.deleteBackward(_:)),
    ])
    func aLaterInsertAtAnOldRangeIsNotDropped(command: Selector) {
        let page = EditingPage(Self.source)
        defer { page.finish() }
        Self.selectThreeRanges(page)
        page.textView.doCommand(by: command)
        #expect(page.textView.editing.skippedRanges.isEmpty)
        let afterCommand = page.source
        page.undo.undo()
        #expect(page.source == Self.source)
        #expect(page.textView.editing.skippedRanges.isEmpty)
        page.textView.insertText("X", replacementRange: NSRange(location: 6, length: 2))
        #expect(page.source == "alpha Xta gamma delta\n\nsecond para here", "after \(afterCommand.debugDescription)")
        page.expectInStep()
    }

    @Test func anInsertRightAfterTheCommandIsNotDropped() {
        let page = EditingPage(Self.source)
        defer { page.finish() }
        Self.selectThreeRanges(page)
        page.textView.doCommand(by: #selector(NSResponder.deleteWordBackward(_:)))
        let deleted = page.source
        let location = page.location(of: "gamma")
        page.textView.insertText("X", replacementRange: NSRange(location: location, length: 2))
        #expect(page.source == deleted.replacingOccurrences(of: "gamma", with: "Xmma"))
        page.expectInStep()
    }

    @Test func undoAndRedoClearTheList() {
        let page = EditingPage(Self.source)
        defer { page.finish() }
        Self.selectThreeRanges(page)
        page.textView.editing.skippedRanges = [NSRange(location: 6, length: 2)]
        page.caret(atSource: 2)
        page.type("Q")
        #expect(page.textView.editing.skippedRanges.isEmpty)
        page.textView.editing.skippedRanges = [NSRange(location: 6, length: 2)]
        page.undo.undo()
        #expect(page.textView.editing.skippedRanges.isEmpty)
        page.textView.editing.skippedRanges = [NSRange(location: 6, length: 2)]
        page.undo.redo()
        #expect(page.textView.editing.skippedRanges.isEmpty)
    }

    @Test func aCommandSentAsAnActionLeavesNoListBehind() async {
        let page = EditingPage(Self.source)
        defer { page.finish() }
        Self.selectThreeRanges(page)
        #expect(page.textView.tryToPerform(#selector(NSResponder.deleteWordBackward(_:)), with: nil))
        await Task.yield()
        await Task.yield()
        #expect(page.textView.editing.skippedRanges.isEmpty)
        page.undo.undo()
        page.textView.insertText("X", replacementRange: NSRange(location: 6, length: 2))
        #expect(page.source == "alpha Xta gamma delta\n\nsecond para here")
        page.expectInStep()
    }

    @Test func cutLeavesNoListBehind() {
        let page = EditingPage(Self.source)
        defer { page.finish() }
        Self.selectThreeRanges(page)
        page.textView.cut(nil)
        #expect(page.textView.editing.skippedRanges.isEmpty)
        let cut = page.source
        #expect(cut.utf16.count == Self.source.utf16.count - 7)
        page.textView.insertText("X", replacementRange: NSRange(location: 6, length: 2))
        #expect(page.source.utf16.count == cut.utf16.count - 1)
        #expect(page.source.contains("X"))
        page.expectInStep()
    }

    @Test func aMultiRangeDeleteStillDeletesEveryRangeOnce() {
        let page = EditingPage(Self.source)
        defer { page.finish() }
        Self.selectThreeRanges(page)
        page.textView.deleteBackward(nil)
        #expect(page.source == "pha ta gamma delta\n\nsec para here")
        #expect(page.textView.editing.skippedRanges.isEmpty)
        page.undo.undo()
        #expect(page.source == Self.source)
        page.expectInStep()
    }
}
