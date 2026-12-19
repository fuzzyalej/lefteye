import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct PageTextViewTests {
    @Test func clickingACharacterActivatesTheBlockBeforeIt() {
        let page = EditingPage("a **b** c\n\nnext")
        defer { page.finish() }
        page.click(page.point(at: page.location(of: "b"), share: 0.2))
        #expect(page.model.activeIndex == 0)
        #expect(page.model.cursor == 4)
        #expect(page.storage.string == "a **b** c\nnext")
        #expect(page.textView.selectedRange() == NSRange(location: 4, length: 0))
        page.expectInStep()
    }

    @Test func theClickedBlockStaysInPlaceWhenATallBlockAboveCloses() {
        let rows = (1...40).map { "| row \($0) | value \($0) |" }.joined(separator: "\n")
        let paragraphs = (1...30).map { "Paragraph \($0) has some text that wraps around once or twice in the column." }
        let source = "Intro\n\n| a | b |\n|---|---|\n\(rows)\n\n" + paragraphs.joined(separator: "\n\n")
        let page = EditingPage(source, height: 600)
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "row 30"))
        #expect(page.model.blocks[page.model.activeIndex!].block.kind == .table)
        let clip = page.open.scrollView.contentView
        let target = page.location(of: "Paragraph 2 ")
        let wanted = page.textView.frame(ofLocation: target).minY - 300
        clip.scroll(to: NSPoint(x: 0, y: wanted))
        page.open.scrollView.reflectScrolledClipView(clip)
        page.open.settleViewport()
        let before = page.screenTop(ofBlockAt: target)
        page.click(page.point(at: page.location(of: "some text", in: "Paragraph 2 ")))
        #expect(page.model.blocks[page.model.activeIndex!].source.hasPrefix("Paragraph 2 "))
        let after = page.screenTop(ofBlockAt: page.location(of: "Paragraph 2 "))
        #expect(abs(after - before) < 1, "moved from \(before) to \(after)")
        page.expectInStep()
    }

    @Test func escapeDeactivatesAndArrowsCrossBlocks() {
        let page = EditingPage("# One\n\ntwo *x*\n\nthree")
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "One") + 3)
        #expect(page.model.activeIndex == 0)
        page.textView.doCommand(by: #selector(NSResponder.moveRight(_:)))
        #expect(page.model.activeIndex == 1)
        #expect(page.model.cursor == page.offset(of: "two"))
        page.expectInStep()
        page.textView.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(page.model.activeIndex == 2)
        page.expectInStep()
        page.textView.doCommand(by: #selector(NSResponder.moveUp(_:)))
        #expect(page.model.activeIndex == 1)
        page.textView.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        #expect(page.model.activeIndex == 0)
        #expect(page.model.cursor == page.offset(of: "One") + 3)
        page.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(page.model.activeIndex == nil)
        #expect(page.storage.string == "One\ntwo x\nthree")
        page.expectInStep()
    }

    @Test func mouseDownActivatesOnlyAfterAClick() throws {
        let page = EditingPage("a **b** c\n\nsecond block\n\nthird block\n\nfourth block")
        defer { page.finish() }
        let textView = page.textView
        textView.trackMouse = { event in
            let location = textView.characterIndexForInsertion(at: textView.convert(event.locationInWindow, from: nil))
            textView.setSelectedRange(NSRange(location: location, length: 0))
        }
        textView.mouseDown(with: page.mouseEvent(at: page.point(at: page.location(of: "b"), share: 0.2)))
        #expect(page.model.activeIndex == 0)
        #expect(page.model.cursor == 4)
        let start = page.location(of: "second") + 2
        let end = page.location(of: "fourth") + 2
        textView.trackMouse = { _ in textView.setSelectedRange(NSRange(location: start, length: end - start)) }
        textView.mouseDown(with: page.mouseEvent(at: page.point(at: start)))
        #expect(page.model.activeIndex == 0)
        #expect(textView.selectedRange() == NSRange(location: start, length: end - start))
        page.expectInStep()
    }

    @Test func aDragFromAWideTableKeepsTheActiveBlock() throws {
        let wide = (1...14).map { "column\($0)" }.joined(separator: " | ")
        let page = EditingPage("first\n\n| \(wide) |\n|\(String(repeating: "---|", count: 14))\n| \(wide) |\n\nsecond\n\nthird", width: 500)
        defer { page.finish() }
        page.caret(atSource: 1)
        page.open.settleViewport()
        let table = try #require(page.open.wideTables.first)
        let canvas = try #require(table.documentView)
        let third = page.location(of: "third")
        var tracked = 0
        page.textView.trackMouse = { _ in
            tracked += 1
            page.textView.setSelectedRange(NSRange(location: 6, length: third + 2 - 6))
        }
        canvas.mouseDown(with: page.mouseEvent(at: CGPoint(x: table.frame.midX, y: table.frame.midY)))
        #expect(tracked == 1)
        #expect(page.model.activeIndex == 0)
        #expect(page.textView.selectedRange().length > 0)
    }

    @Test func aSelectionAcrossBlocksKeepsTheActiveBlock() {
        let page = EditingPage("first block\n\nsecond block\n\nthird block\n\nfourth block")
        defer { page.finish() }
        page.caret(atSource: 2)
        let start = page.location(of: "second") + 2
        let end = page.location(of: "fourth") + 2
        page.textView.setSelectedRange(NSRange(location: start, length: 0), affinity: .downstream, stillSelecting: true)
        page.textView.setSelectedRange(NSRange(location: start, length: end - start), affinity: .downstream, stillSelecting: true)
        page.textView.setSelectedRange(NSRange(location: start, length: end - start), affinity: .downstream, stillSelecting: false)
        page.textView.finishClick(objectOffset: nil, isBelowText: false)
        #expect(page.model.activeIndex == 0)
        page.expectInStep()
    }

    @Test func typingOverThreeBlocksReplacesTheMappedSource() {
        let source = "one **bold** end\n\n- item two\n\n> three *quoted* text"
        let page = EditingPage(source)
        defer { page.finish() }
        let start = page.location(of: "bold") + 2
        let end = page.location(of: "quoted") + 3
        page.textView.setSelectedRange(NSRange(location: start, length: end - start))
        let expected = PageModel(source: source)
        let positions = page.textView.displayPositions(NSRange(location: start, length: end - start))
        let (edits, cursor) = expected.edits(replacing: positions.0, positions.1, with: "X")
        _ = expected.apply(edits, cursor: cursor)
        page.type("X")
        #expect(page.source == expected.source)
        #expect(page.source == "one **boX***ted* text")
        #expect(page.model.cursor == cursor)
        page.expectInStep()
    }

    @Test func copyWritesMarkdownAndStyledText() throws {
        let page = EditingPage("a **bold** move\n\n- [link](https://example.com) here")
        defer { page.finish() }
        page.textView.setSelectedRange(NSRange(location: 2, length: page.storage.length - 2))
        page.textView.copy(nil)
        #expect(page.pasteboard.string(forType: .string) == "**bold** move\n\n- [link](https://example.com) here")
        let data = try #require(page.pasteboard.data(forType: .rtf))
        let styled = try #require(NSAttributedString(rtf: data, documentAttributes: nil))
        #expect(styled.string == "bold move\nlink here")
        let font = try #require(styled.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(styled.attribute(.link, at: styled.length - 7, effectiveRange: nil) != nil)
    }

    @Test func compositionInsideStrongCommitsOnceAsOneUndoStep() {
        let page = EditingPage("a **xy** c\n\nend")
        defer { page.finish() }
        page.caret(atSource: 5)
        page.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(page.source == "a **x´y** c\n\nend")
        page.type("é")
        #expect(!page.textView.hasMarkedText())
        #expect(page.source == "a **xéy** c\n\nend")
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == "a **xy** c\n\nend")
        #expect(!page.undo.canUndo)
        page.undo.redo()
        #expect(page.source == "a **xéy** c\n\nend")
        page.expectInStep()
    }

    @Test func undoAndRedoRestoreSourceAndSelection() {
        let page = EditingPage("one two\n\nthree")
        defer { page.finish() }
        page.caret(atSource: 3)
        for letter in ["a", "b", "c"] { page.type(letter) }
        page.textView.deleteBackward(nil)
        page.type("d")
        #expect(page.source == "oneabd two\n\nthree")
        page.textView.setSelectedRange(NSRange(location: 0, length: 0))
        page.textView.activateAtCaret()
        page.undo.undo()
        #expect(page.source == "one two\n\nthree")
        #expect(page.model.cursor == 3)
        #expect(page.textView.selectedRange() == NSRange(location: 3, length: 0))
        #expect(!page.undo.canUndo)
        page.undo.redo()
        #expect(page.source == "oneabd two\n\nthree")
        #expect(page.textView.selectedRange() == NSRange(location: 6, length: 0))
        page.expectInStep()
        let three = page.location(of: "three")
        page.textView.setSelectedRange(NSRange(location: 4, length: three + 2 - 4))
        page.textView.deleteBackward(nil)
        let deleted = page.source
        page.undo.undo()
        #expect(page.source == "oneabd two\n\nthree")
        #expect(page.textView.sourceSelection == 4..<(page.offset(of: "three") + 2))
        page.undo.redo()
        #expect(page.source == deleted)
        page.expectInStep()
    }

    @Test func anEmptyFileInvitesWriting() throws {
        let page = EditingPage("")
        defer { page.finish() }
        let image = page.open.capture()
        let origin = page.textView.textContainerOrigin
        let left = origin.x + page.page.theme.layout.gutter
        let secondary = page.page.theme.colors.light[.secondary]
        let found = stride(from: left, to: left + 120, by: 0.5).contains { x in
            stride(from: origin.y, to: origin.y + page.page.bodyLineHeight, by: 0.5).contains { image.shows(secondary, at: CGPoint(x: x, y: $0)) }
        }
        #expect(found)
        page.click(CGPoint(x: left + 40, y: origin.y + 300))
        page.type("Hi")
        #expect(page.source == "Hi")
        page.expectInStep()
    }

    @Test(arguments: ["abc\n", "abc", "# Title\n", "```\ncode\n```\n", "- item\n"])
    func clickingBelowTheTextLetsYouType(source: String) {
        let page = EditingPage(source)
        defer { page.finish() }
        let bottom = page.textView.bounds.maxY - 20
        page.click(CGPoint(x: page.textView.bounds.midX, y: bottom))
        page.type("x")
        if source.hasSuffix("\n") {
            #expect(page.source == source + "\nx")
            #expect(page.model.blocks.last?.source == "x")
        } else {
            #expect(page.source == source + "\n\nx")
            #expect(page.model.blocks.last?.source == "x")
        }
        page.expectInStep()
    }

    @Test func savingChangesOnlyTheEditedLine() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lefteye-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("note.md")
        let original = Data("# Title\r\n\r\nFirst line\r\nsecond line  \r\n\r\n- item\r\n".utf8)
        try original.write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        defer { document.close() }
        let view = try #require(document.windowControllers.first?.contentViewController as? PageViewController).textView
        let offset = document.model.source.utf16.count - 1
        view.select(source: offset..<offset)
        view.activateAtCaret()
        view.insertText("s", replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        #expect(document.isDocumentEdited)
        let saved = try document.data(ofType: "net.daringfireball.markdown")
        #expect(saved == Data("# Title\r\n\r\nFirst line\r\nsecond line  \r\n\r\n- items\r\n".utf8))
        let lines = { (data: Data) in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) }
        let changed = zip(lines(original), lines(saved)).filter { $0 != $1 }
        #expect(changed.count == 1)
    }
}

extension EditingPage {
    func location(of text: String, in block: String) -> Int {
        let start = location(of: block)
        return (storage.string as NSString).range(of: text, range: NSRange(location: start, length: storage.length - start)).location
    }
}

extension PageTextView {
    func frame(ofLocation location: Int) -> CGRect {
        let contents = page.storage
        let start = contents.location(contents.documentRange.location, offsetBy: location)!
        textLayoutManager!.ensureLayout(for: NSTextRange(location: contents.documentRange.location, end: start)!)
        let fragment = textLayoutManager!.textLayoutFragment(for: start)!
        return fragment.layoutFragmentFrame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}

