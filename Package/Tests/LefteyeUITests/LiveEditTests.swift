import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct LiveEditTests {
    private static let source = "one two\n\nthree **four** `five`\n\nsix"

    @Test func typingInTheActiveBlockKeepsTheCaret() {
        let page = editablePage()
        let caret = type("Z", after: "three", in: page)
        sync(page, inserting: "Z", at: 14)
        #expect(page.storage.string == "one two\nthreeZ **four** `five`\nsix")
        #expect(page.textView.selectedRange() == NSRange(location: caret + 1, length: 0))
        expectFreshLook(page)
    }

    @Test func typingAgainAndAgainStaysInStep() {
        let page = editablePage()
        var offset = 14
        for letter in ["a", "b", "\u{1F389}", "c", "\u{5D0}"] {
            _ = type(letter, after: nil, in: page, at: offset)
            sync(page, inserting: letter, at: offset)
            offset += letter.utf16.count
            #expect(page.textView.selectedRange() == NSRange(location: offset - 1, length: 0))
            expectFreshLook(page)
        }
        #expect(page.model.source.contains("threeab\u{1F389}c\u{5D0} **four**"))
    }

    @Test func markedTextSurvives() {
        let page = editablePage()
        page.textView.setSelectedRange(NSRange(location: 13, length: 0))
        page.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: .notFound)
        page.controller.page.recordEdit(inStorage: NSRange(location: 13, length: 0), replacementLength: 1)
        sync(page, inserting: "´", at: 14)
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        #expect(page.textView.hasMarkedText())
        #expect(page.textView.markedRange() == NSRange(location: 13, length: 1))
        #expect(page.textView.selectedRange() == NSRange(location: 14, length: 0))
        page.textView.insertText("á", replacementRange: .notFound)
        page.controller.page.recordEdit(inStorage: NSRange(location: 13, length: 1), replacementLength: 1)
        let edit = page.model.apply([SourceEdit(range: 14..<15, replacement: "á")], cursor: 15)
        page.controller.apply(edit.changes, around: 14..<15)
        #expect(!page.textView.hasMarkedText())
        #expect(page.storage.string == "one two\nthreeá **four** `five`\nsix")
        #expect(page.textView.selectedRange() == NSRange(location: 14, length: 0))
        expectFreshLook(page)
    }

    @Test func replacingASelectionAcrossBlocksCatchesUp() {
        let page = editablePage()
        page.textView.setSelectedRange(NSRange(location: 4, length: 9))
        page.textView.insertText("X", replacementRange: .notFound)
        page.controller.page.recordEdit(inStorage: NSRange(location: 4, length: 9), replacementLength: 1)
        page.controller.apply(page.model.apply([SourceEdit(range: 4..<14, replacement: "X")], cursor: 5).changes, around: 4..<5)
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        expectFreshLook(page)
    }

    @Test func activatingABlockReplacesOnlyItsSymbols() {
        let page = OpenPage(Self.source)
        page.textView.setSelectedRange((page.storage.string as NSString).range(of: "four"))
        page.activate("three")
        #expect((page.storage.string as NSString).substring(with: page.textView.selectedRange()) == "four")
        page.activate(nil)
        #expect((page.storage.string as NSString).substring(with: page.textView.selectedRange()) == "four")
    }

    @Test func anEditElsewhereKeepsTheSelection() {
        let page = OpenPage(Self.source)
        page.textView.setSelectedRange(NSRange(location: 4, length: 3))
        page.controller.apply(page.model.apply([SourceEdit(range: 0..<3, replacement: "ONE!")], cursor: nil).changes, around: 0..<4)
        #expect((page.storage.string as NSString).substring(with: page.textView.selectedRange()) == "two")
    }

    @Test(arguments: [
        ("", ""), ("a", ""), ("", "b"), ("a b", "a **b**"), ("**b** c", "b c"), ("\u{1F389}x", "\u{1F38A}x"), ("abc", "xbz"), ("aaa", "aa"),
        ("e\u{301}", "e"), ("same", "same"),
    ])
    func differencesRebuildTheNewText(old: String, new: String) {
        let text = NSMutableString(string: old)
        for edit in TextDifference.edits(from: old, to: new).reversed() {
            text.replaceCharacters(in: NSRange(edit.range), with: edit.replacement)
        }
        #expect(text as String == new)
        #expect((old == new) == TextDifference.edits(from: old, to: new).isEmpty)
    }

    @Test(arguments: [
        [(15, 0, "text\n\n"), (12, 3, "---\n"), (17, 1, "text\n\n")], [(3, 0, "```\n"), (7, 3, ""), (15, 0, "\n"), (0, 0, "a")],
        [(10, 0, "- "), (3, 0, "- "), (8, 1, "---\n"), (16, 3, "text\n\n")],
    ])
    func severalEditsWithoutALayoutKeepBlocksInPlace(edits: [(Int, Int, String)]) {
        let page = OpenPage("# A\n\nwords here\n\n- b\n- c\n\n> q")
        for (start, length, text) in edits { replace(start, length, text, in: page) }
        expectBlocksTouch(page)
    }

    @Test(arguments: [CGFloat(120), 900]) func manyRandomEditsKeepBlocksInPlace(height: CGFloat) {
        let pieces = ["a", "\n", "\n\n", "# ", "> ", "- ", "```\n", "", "", "---\n", "> [!NOTE]\n> ", "text\n\n"]
        for seed in UInt64(1)...60 {
            var random = Random(seed: seed)
            let page = OpenPage("# A\n\nwords here\n\n- b\n- c\n\n> q", height: height)
            for _ in 0..<30 {
                let count = page.model.source.utf16.count
                let start = Int.random(in: 0...count, using: &random)
                let length = min(count - start, [0, 0, 1, 3, 12].randomElement(using: &random)!)
                replace(start, length, pieces.randomElement(using: &random)!, in: page)
            }
            expectBlocksTouch(page)
        }
    }

    private func editablePage() -> OpenPage {
        let page = OpenPage(Self.source)
        page.activate("three")
        page.textView.isEditable = true
        page.window.makeFirstResponder(page.textView)
        return page
    }

    private func type(_ text: String, after word: String?, in page: OpenPage, at sourceOffset: Int = 0) -> Int {
        let range = word.map { (page.storage.string as NSString).range(of: $0) }
        let caret = range.map { $0.location + $0.length } ?? page.controller.page.location(ofSource: sourceOffset)
        page.textView.setSelectedRange(NSRange(location: caret, length: 0))
        page.textView.insertText(text, replacementRange: .notFound)
        page.controller.page.recordEdit(inStorage: NSRange(location: caret, length: 0), replacementLength: text.utf16.count)
        return caret
    }

    private func sync(_ page: OpenPage, inserting text: String, at offset: Int) {
        let end = offset + text.utf16.count
        let edit = page.model.apply([SourceEdit(range: offset..<offset, replacement: text)], cursor: end)
        page.controller.apply(edit.changes, around: offset..<end)
    }

    private func replace(_ start: Int, _ length: Int, _ text: String, in page: OpenPage) {
        let edit = SourceEdit(range: start..<(start + length), replacement: text)
        page.controller.apply(page.model.apply([edit], cursor: nil).changes, around: start..<(start + text.utf16.count))
    }

    private func expectBlocksTouch(_ page: OpenPage) {
        var bottom: CGFloat = 0
        for fragment in page.fragments {
            #expect(abs(fragment.layoutFragmentFrame.minY - bottom) < 0.01)
            bottom = fragment.layoutFragmentFrame.maxY
        }
    }

    private func expectFreshLook(_ page: OpenPage) {
        let expected = AttributedPage(model: page.model, theme: page.theme)
        #expect(Look(page.controller.page).firstDifference(from: Look(expected)) == nil)
    }
}

extension NSRange {
    fileprivate static let notFound = NSRange(location: NSNotFound, length: 0)
}
