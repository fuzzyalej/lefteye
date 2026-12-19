import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct StagedPageTests {
    private static let type = "net.daringfireball.markdown"
    private static let document = KeystrokeTimingTests.document(bytes: 300_000)

    @Test func aStagedPageEndsInStepWithTheWholeFile() async {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        #expect(page.model.isLoading)
        #expect(page.storage.length < Self.document.utf16.count / 2)
        await page.textView.finishLoading()
        #expect(!page.model.isLoading)
        #expect(page.source == Self.document)
        page.expectInStep()
    }

    @Test func typingWhileLoadingKeepsTheTextAndThePage() async {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        let offset = page.offset(of: "Search runs on the same")
        page.caret(atSource: offset)
        page.type("x")
        #expect(page.model.isLoading)
        await page.textView.finishLoading()
        var expected = Self.document
        expected.insert("x", at: expected.utf16.index(expected.startIndex, offsetBy: offset))
        #expect(page.source == expected)
        await page.textView.reparseNow()
        page.expectInStep()
    }

    @Test func loadingWaitsForAComposition() async throws {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "Search runs on the same"))
        page.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let loaded = page.model.source
        try await Task.sleep(for: .milliseconds(400))
        #expect(page.model.isLoading)
        #expect(page.model.source == loaded)
        page.textView.unmarkText()
        await page.textView.finishLoading()
        #expect(!page.model.isLoading)
        page.expectInStep()
    }

    @Test func savingBeforeTheFileIsLoadedWritesTheWholeFile() throws {
        let data = Data(Self.document.utf8)
        let document = MarkdownDocument()
        try document.read(from: data, ofType: Self.type)
        #expect(document.model.isLoading)
        #expect(try document.data(ofType: Self.type) == data)
    }

    @Test func closingTheWindowReleasesThePageAndItsText() async throws {
        weak var controller: PageViewController?
        weak var storage: NSTextContentStorage?
        weak var manager: NSTextLayoutManager?
        try autoreleasepool {
            let document = MarkdownDocument()
            try document.read(from: Data(Self.document.utf8), ofType: Self.type)
            document.makeWindowControllers()
            let window = try #require(document.windowControllers.first?.window)
            let page = try #require(window.contentViewController as? PageViewController)
            controller = page
            storage = page.page.storage
            manager = page.textView.textLayoutManager
            window.layoutIfNeeded()
            window.displayIfNeeded()
            window.close()
            document.close()
        }
        for _ in 0..<100 where controller != nil || storage != nil || manager != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(controller == nil)
        #expect(storage == nil)
        #expect(manager == nil)
    }

    @Test func revertingALargeFileShowsTheStartAndLoadsTheRest() async throws {
        let data = Data(Self.document.utf8)
        let document = MarkdownDocument()
        try document.read(from: data, ofType: Self.type)
        document.makeWindowControllers()
        defer { document.close() }
        let controller = try #require(document.windowControllers.first?.contentViewController as? PageViewController)
        let view = controller.textView
        await view.finishLoading()
        let offset = document.model.source.utf16.distance(
            from: document.model.source.startIndex, to: document.model.source.range(of: "Search runs on the same")!.lowerBound)
        view.select(source: offset..<offset)
        view.activateAtCaret()
        view.insertText("changed ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(document.undoManager?.canUndo == true)
        try document.read(from: data, ofType: Self.type)
        #expect(document.model.isLoading)
        #expect((controller.page.storage.textStorage?.length ?? 0) < Self.document.utf16.count / 2)
        #expect(view.selectedRange() == NSRange(location: 0, length: 0))
        #expect(document.undoManager?.canUndo != true)
        #expect(try document.data(ofType: Self.type) == data)
        await view.finishLoading()
        #expect(!document.model.isLoading)
        #expect(document.model.source == Self.document)
        #expect(controller.page.storage.textStorage?.string == document.model.blocks.map(\.text).joined(separator: "\n"))
        #expect(try document.data(ofType: Self.type) == data)
    }

    @Test func revertingDuringACompositionDiscardsTheMarkedText() {
        let page = EditingPage("# Title\n\nbody text")
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "text"))
        page.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(page.textView.hasMarkedText())
        page.textView.replaceSource(with: "# Other\n\nnew words")
        #expect(!page.textView.hasMarkedText())
        #expect(page.textView.editing.composition == nil)
        #expect(!page.page.isOutOfStep)
        #expect(page.source == "# Other\n\nnew words")
        page.expectInStep()
        page.caret(atSource: page.offset(of: "words"))
        page.type("x")
        #expect(page.source == "# Other\n\nnew xwords")
        page.expectInStep()
    }

    @Test func selectingAllWhileLoadingSelectsAndCopiesTheWholeFile() {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        #expect(page.model.isLoading)
        page.textView.selectAll(nil)
        #expect(!page.model.isLoading)
        #expect(page.textView.selectedRange() == NSRange(location: 0, length: page.storage.length))
        page.textView.copy(nil)
        #expect(page.pasteboard.string(forType: .string) == page.model.markdown(from: page.textView.displayPositions(page.textView.selectedRange()).0, to: page.textView.displayPositions(page.textView.selectedRange()).1))
        #expect(page.pasteboard.string(forType: .string)?.hasSuffix(String(Self.document.trimmingCharacters(in: .newlines).suffix(200))) == true)
        page.expectInStep()
    }

    @Test func cuttingToTheEndWhileLoadingCutsTheRest() {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        let offset = page.offset(of: "Search runs on the same")
        let location = page.page.location(ofSource: offset)
        page.textView.setSelectedRange(NSRange(location: location, length: page.storage.length - location))
        #expect(page.model.isLoading)
        page.textView.cut(nil)
        #expect(!page.model.isLoading)
        let prefix = String(Self.document.utf16.prefix(offset))!
        #expect(page.source.hasPrefix(prefix.trimmingCharacters(in: .newlines)))
        #expect(page.source.utf16.count < offset + 10)
        #expect(page.pasteboard.string(forType: .string)?.hasSuffix(String(Self.document.trimmingCharacters(in: .newlines).suffix(200))) == true)
    }

    @Test func replacingAllWhileLoadingReplacesInTheWholeFile() async {
        let session = FindSession(Self.document, staged: true)
        defer { session.finish() }
        let count = Self.document.components(separatedBy: "Search runs on the same").count - 1
        #expect(count > 10)
        #expect(!session.page.model.isLoading)
        await session.search("Search runs on the same", replacing: true)
        await session.replaceAll(with: "Look runs on the same")
        #expect(session.source == Self.document.replacingOccurrences(of: "Search runs on the same", with: "Look runs on the same"))
    }

    @Test func restylingALargePageStylesTheScreenFirstAndEndsInStep() async {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        await page.textView.finishLoading()
        let offset = page.offset(of: "Search runs on the same", after: "Rollout order")
        page.caret(atSource: offset)
        page.textView.scrollRangeToVisible(page.textView.selectedRange())
        page.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        page.open.controller.theme = Theme.all.first { $0.id != page.open.controller.theme.id }!
        #expect(page.page.hasUnstyledBlocks)
        #expect(page.textView.sourceSelection == offset..<offset)
        page.type("x")
        await page.textView.finishRestyling()
        #expect(!page.page.hasUnstyledBlocks)
        #expect(page.source.utf16.count == Self.document.utf16.count + 1)
        page.expectInStep()
        page.open.controller.makeTextBigger(nil)
        await page.textView.finishRestyling()
        page.expectInStep()
    }

    @Test func restylingWhileLoadingEndsInStep() async {
        let page = EditingPage(Self.document, staged: true)
        defer { page.finish() }
        page.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        #expect(page.model.isLoading)
        page.open.controller.options.wrapsCode.toggle()
        await page.textView.finishLoading()
        page.open.controller.theme = Theme.all.first { $0.id != page.open.controller.theme.id }!
        await page.textView.finishRestyling()
        #expect(page.source == Self.document)
        page.expectInStep()
    }
}
