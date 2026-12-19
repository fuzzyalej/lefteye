import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct NativeEditTests {
    nonisolated static let hangingSource = """
        - [ ] Write the undo steps in the [on-call guide](on-call.md)
        - [ ] Tell the support team what customers might notice
        ```bash
        curl "localhost:8108/search?q=rain+jacket&limit=5"
        ```
        > [!CAUTION]
        > Don’t delete the `prodp
        q# ucts_live` i ndeébx to fix a stuck worker. Searc stays empty until a full copy ends, which t> éakes about 3 hours.
        ###### Log files
        Logs stay on the server for 14 days, then move to storage.
        """

    @Test func editsThatMoveParagraphBreaksDoNotHangTheLayout() {
        let watchdog = Watchdog(seconds: 60, "opening a block after edits that move paragraph breaks")
        defer { watchdog.stop() }
        _ = NSApplication.shared
        let source = Self.hangingSource
        let model = PageModel(source: source)
        let controller = PageViewController(model: model, theme: .plain, baseURL: nil)
        let window = PageWindowController.makeWindow(for: controller)
        window.setContentSize(NSSize(width: controller.standardSize.width, height: 200))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        func offset(_ text: String) -> Int { source.utf16.distance(from: source.startIndex, to: source.range(of: text)!.lowerBound) }
        controller.apply(model.activate(at: offset(" stays empty")))
        window.displayIfNeeded()
        controller.textView.scrollToEndOfDocument(nil)
        window.displayIfNeeded()
        controller.apply(model.activate(at: offset("Tell the support")))
        window.displayIfNeeded()
        #expect(controller.page.storage.textStorage?.string == model.blocks.map(\.text).joined(separator: "\n"))
    }

    nonisolated static let source = "one two\n\nthree n **four** `five` end\n\nsix"

    @Test(arguments: ["\n", "\n\n", "p1\n\n- p2\n- p3\n\n> q\n", "x", "# "])
    func typingAtTheStartOfTheActiveBlockKeepsTheStorageInStep(text: String) {
        let page = editablePage()
        let start = page.model.blocks[1].block.range.lowerBound
        nativeEdit(page, replacing: start..<start, with: text)
        expectInStep(page)
    }

    @Test(arguments: ["**four**", "`five`", "n"]) func retypingTheSameTextRestoresItsLook(text: String) {
        let page = editablePage()
        let start = page.model.source.utf16.distance(
            from: page.model.source.startIndex, to: page.model.source.range(of: text, range: page.model.source.range(of: "three")!.upperBound..<page.model.source.endIndex)!.lowerBound)
        nativeEdit(page, replacing: start..<(start + text.utf16.count), with: text)
        expectInStep(page)
    }

    @Test(arguments: [
        "- one\n- two\n\n> three", "# One\n\ntext", "```\ncode\n```\n\nafter", "| a |\n|---|\n| b |\n\nafter", "> [!NOTE]\n> body\n\nend",
    ])
    func everyBlockKindStaysInStepAfterReturnAndPaste(source: String) {
        for place in [0, 1] {
            for text in ["\n", "\n\nnew\n\n", "a\n- b"] {
                let page = OpenPage(source)
                let index = min(place, page.model.blocks.count - 1)
                page.activate(String(page.model.blocks[index].source.prefix(3)))
                page.textView.isEditable = true
                let start = page.model.blocks[page.model.activeIndex ?? index].block.range.lowerBound
                nativeEdit(page, replacing: start..<start, with: text)
                expectInStep(page)
            }
        }
    }

    @Test(arguments: ["one\n\n- two", "one\n\n```\ncode\n```", "one\n\n| a |\n|---|\n| b |", "one\n\n# two"])
    func composingBeforeBlockSymbolsKeepsTheMarkedText(source: String) {
        let page = OpenPage(source)
        page.activate(String(source.dropFirst(5).prefix(2)))
        page.textView.isEditable = true
        page.window.makeFirstResponder(page.textView)
        let start = page.model.blocks[1].block.range.lowerBound
        let location = page.controller.page.location(ofSource: start)
        page.textView.setSelectedRange(NSRange(location: location, length: 0))
        page.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        page.controller.page.recordEdit(inStorage: NSRange(location: location, length: 0), replacementLength: 1)
        var edit = page.model.apply([SourceEdit(range: start..<start, replacement: "´")], cursor: start + 1)
        page.controller.apply(edit.changes, around: start..<(start + 1))
        #expect(page.textView.hasMarkedText())
        #expect(page.textView.markedRange() == NSRange(location: location, length: 1))
        page.textView.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.controller.page.recordEdit(inStorage: NSRange(location: location, length: 1), replacementLength: 1)
        edit = page.model.apply([SourceEdit(range: start..<(start + 1), replacement: "é")], cursor: start + 1)
        page.controller.apply(edit.changes, around: start..<(start + 1))
        #expect(!page.textView.hasMarkedText())
        #expect(page.model.source.contains("é"))
        expectInStep(page)
    }

    private func editablePage() -> OpenPage {
        let page = OpenPage(Self.source)
        page.activate("three")
        page.textView.isEditable = true
        page.window.makeFirstResponder(page.textView)
        return page
    }

    private func nativeEdit(_ page: OpenPage, replacing source: Range<Int>, with text: String) {
        let start = page.controller.page.location(ofSource: source.lowerBound)
        let end = page.controller.page.location(ofSource: source.upperBound)
        let range = NSRange(location: start, length: end - start)
        page.textView.setSelectedRange(range)
        page.textView.insertText(text, replacementRange: range)
        page.controller.page.recordEdit(inStorage: range, replacementLength: text.utf16.count)
        let edit = page.model.apply([SourceEdit(range: source, replacement: text)], cursor: source.lowerBound + text.utf16.count)
        page.controller.apply(edit.changes, around: source.lowerBound..<(source.lowerBound + text.utf16.count))
    }

    private func expectInStep(_ page: OpenPage, sourceLocation: SourceLocation = #_sourceLocation) {
        let blocks = page.model.blocks
        #expect(page.storage.string == blocks.map(\.text).joined(separator: "\n"), sourceLocation: sourceLocation)
        for index in blocks.indices {
            #expect(page.controller.page.range(ofBlock: index).length == blocks[index].text.utf16.count, sourceLocation: sourceLocation)
        }
        let expected = AttributedPage(model: page.model, theme: page.theme)
        #expect(Look(page.controller.page).firstDifference(from: Look(expected)) == nil, sourceLocation: sourceLocation)
    }
}
