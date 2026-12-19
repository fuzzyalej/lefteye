import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct LiveFileTests {
    private static let type = "net.daringfireball.markdown"

    private static func paragraphs(_ count: Int, replacing changes: [Int: String] = [:], inserting inserts: [Int: String] = [:]) -> String {
        var blocks = ["# Live file"]
        for index in 0..<count {
            if let insert = inserts[index] { blocks.append(insert) }
            blocks.append(changes[index] ?? "Paragraph \(index) has enough words in it to wrap onto a second line in a narrow window, so it is tall.")
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func range(of text: String, in source: String) -> Range<Int> {
        let range = source.range(of: text)!
        let start = source.utf16.distance(from: source.startIndex, to: range.lowerBound)
        return start..<(start + text.utf16.count)
    }

    private func scroll(_ page: EditingPage, toTopOf text: String, into lead: CGFloat) {
        page.open.settleViewport()
        let clip = page.open.scrollView.contentView
        let top = page.screenTop(ofBlockAt: page.location(of: text))
        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + top + lead))
        page.open.scrollView.reflectScrolledClipView(clip)
        page.open.settleViewport()
    }

    @Test func anOutsideEditUpdatesInPlaceAndKeepsTheTopBlockInPlace() async {
        let page = EditingPage(Self.paragraphs(60), height: 400)
        defer { page.finish() }
        scroll(page, toTopOf: "Paragraph 30 has", into: 5)
        let before = page.screenTop(ofBlockAt: page.location(of: "Paragraph 30 has"))
        let new = Self.paragraphs(60, replacing: [33: "Paragraph 33 was edited."], inserting: [10: "A new paragraph."])
        #expect(page.textView.showChangedFile(new) == .inPlace)
        page.open.settleViewport()
        #expect(page.source == new)
        page.expectInStep()
        let after = page.screenTop(ofBlockAt: page.location(of: "Paragraph 30 has"))
        #expect(abs(after - before) < 1)
        await page.textView.reparseNow()
        page.expectInStep("after the reparse")
        #expect(abs(page.screenTop(ofBlockAt: page.location(of: "Paragraph 30 has")) - before) < 1)
    }

    @Test func aChangeInsideTheTopBlockKeepsItsStartNearTheTop() {
        let page = EditingPage(Self.paragraphs(60), height: 400)
        defer { page.finish() }
        scroll(page, toTopOf: "Paragraph 30 has", into: 0)
        let new = Self.paragraphs(60, replacing: [30: "Paragraph 30 is now short."], inserting: [5: "Inserted above."])
        #expect(page.textView.showChangedFile(new) == .inPlace)
        page.open.settleViewport()
        let top = page.screenTop(ofBlockAt: page.location(of: "Paragraph 30 is now short."))
        #expect(abs(top) <= page.page.theme.layout.blockGap + page.page.theme.layout.paragraphGap)
    }

    @Test func marksGoBesideChangedAndInsertedBlocksAndWhereBlocksWereRemoved() {
        let page = EditingPage(Self.paragraphs(6), height: 1600)
        defer { page.finish() }
        let old = Self.paragraphs(6).components(separatedBy: "\n\n")
        let new = [old[0], old[1], "Paragraph 1 changed.", old[3], old[5], "Inserted paragraph.", old[6]].joined(separator: "\n\n")
        #expect(page.textView.showChangedFile(new) == .inPlace)
        page.open.settleViewport()
        #expect(
            page.textView.changeMarks.marks == [
                .changed(Self.range(of: "Paragraph 1 changed.", in: new)), .removed(Self.range(of: "Paragraph 4 has", in: new).lowerBound),
                .changed(Self.range(of: "Inserted paragraph.", in: new)),
            ])
        let frames = page.textView.changeMarkFrames()
        let bars = frames.filter { !$0.isRemoval }.map(\.frame)
        let dots = frames.filter(\.isRemoval).map(\.frame)
        #expect(bars.count == 2)
        #expect(dots.count == 1)
        let style = page.page.theme.changes
        for (bar, text) in zip(bars, ["Paragraph 1 changed.", "Inserted paragraph."]) {
            let line = page.open.frame(of: text)
            #expect(bar.width == style.barWidth)
            #expect(bar.maxX == page.page.margin - style.barOffset)
            #expect(bar.minY <= line.minY + 1 && bar.maxY >= line.maxY - 1, "\(text)")
        }
        let below = page.open.frame(of: "Paragraph 4 has")
        let above = page.open.frame(of: "Paragraph 2 has")
        #expect(dots[0].width == style.removalSize)
        #expect(dots[0].midY > above.maxY && dots[0].midY < below.minY)
        let image = page.open.capture()
        let colors = page.page.theme.colors.light
        #expect(image.shows(colors[.changeMark], at: CGPoint(x: bars[0].midX, y: bars[0].midY)))
        #expect(image.shows(colors[.removalMark], at: CGPoint(x: dots[0].midX, y: dots[0].midY)))
    }

    @Test func marksFadeAndAnEditRemovesThem() {
        let page = EditingPage(Self.paragraphs(4), height: 900)
        defer { page.finish() }
        page.textView.showChangedFile(Self.paragraphs(4, replacing: [2: "Changed."]))
        #expect(page.textView.changeMarks.marks.count == 1)
        #expect(page.textView.changeMarks.holding != nil)
        page.textView.startFadingChangeMarks()
        page.textView.fadeChangeMarks(after: page.page.theme.changes.fadeTime / 2)
        #expect(abs(page.textView.changeMarks.opacity - 0.5) < 0.01)
        page.textView.fadeChangeMarks(after: page.page.theme.changes.fadeTime)
        #expect(page.textView.changeMarks.marks.isEmpty)
        #expect(page.textView.changeMarks.fading == nil)
        page.textView.showChangedFile(Self.paragraphs(4, replacing: [2: "Changed again."]))
        #expect(page.textView.changeMarks.marks.count == 1)
        page.caret(atSource: page.offset(of: "Paragraph 0"))
        page.type("x")
        #expect(page.textView.changeMarks.marks.isEmpty)
    }

    @Test func undoRevertsTheOutsideChangeThenTheEarlierEdits() {
        let page = EditingPage(Self.paragraphs(5), height: 900)
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "Paragraph 1 has"))
        page.type("Typed ")
        let typed = page.source
        page.textView.endTyping()
        let outside = typed.replacingOccurrences(of: "Paragraph 4 has", with: "Paragraph four has")
        #expect(page.textView.showChangedFile(outside) == .inPlace)
        #expect(page.undo.canUndo)
        page.undo.undo()
        #expect(page.source == typed)
        page.expectInStep("after undoing the outside change")
        page.undo.undo()
        #expect(page.source == Self.paragraphs(5))
        page.undo.redo()
        page.undo.redo()
        #expect(page.source == outside)
        page.expectInStep("after redo")
    }

    @Test func theCursorStaysInAnUnchangedBlockAndLeavesAChangedOne() {
        let page = EditingPage(Self.paragraphs(6), height: 900)
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "enough", after: "Paragraph 4"))
        #expect(page.model.activeIndex != nil)
        let new = Self.paragraphs(6, replacing: [1: "Short."], inserting: [0: "New first paragraph."])
        page.textView.showChangedFile(new)
        let wanted = Self.range(of: "enough words in it to wrap onto a second line in a narrow window, so it is tall.", in: String(new[new.range(of: "Paragraph 4")!.lowerBound...])).lowerBound
            + Self.range(of: "Paragraph 4", in: new).lowerBound
        #expect(page.textView.sourceSelection == wanted..<wanted)
        #expect(page.model.activeIndex.map { page.model.blocks[$0].text.hasPrefix("Paragraph 4") } == true)
        let changed = Self.paragraphs(6, replacing: [1: "Short.", 4: "Paragraph 4 is different now."], inserting: [0: "New first paragraph."])
        page.textView.showChangedFile(changed)
        let start = Self.range(of: "Paragraph 4 is different now.", in: changed).lowerBound
        #expect(page.textView.sourceSelection == start..<start)
        #expect(page.model.activeIndex == nil)
        page.expectInStep()
    }

    @Test func aRewriteRebuildsThePage() {
        let page = EditingPage(Self.paragraphs(6), height: 900)
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "Paragraph 1 has"))
        page.type("x")
        let new = "# Another file\n\n- one\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
        #expect(page.textView.showChangedFile(new) == .rebuilt)
        #expect(page.source == new)
        #expect(!page.undo.canUndo)
        #expect(page.textView.changeMarks.marks.isEmpty)
        page.expectInStep()
    }

    @Test func anUnchangedFileDoesNothing() {
        let page = EditingPage(Self.paragraphs(3), height: 900)
        defer { page.finish() }
        var announced: [String] = []
        page.textView.announce = { announced.append($0) }
        #expect(page.textView.showChangedFile(Self.paragraphs(3)) == .unchanged)
        #expect(!page.undo.canUndo)
        #expect(announced.isEmpty)
        page.textView.showChangedFile(Self.paragraphs(3, replacing: [1: "Other."]))
        #expect(announced == [PageTextView.fileChangedAnnouncement])
    }
}

@MainActor @Suite(.serialized) struct LiveDocumentTests {
    private static let type = "net.daringfireball.markdown"

    @MainActor final class OpenFile {
        let folder: URL
        let url: URL
        let document: MarkdownDocument

        init(_ text: String, name: String = "live.md") throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("lefteye-live-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            document = try MarkdownDocument(contentsOf: url, ofType: LiveDocumentTests.type)
            document.fileSettleTime = .milliseconds(1)
            document.makeWindowControllers()
        }

        var page: PageViewController { document.windowControllers.first!.contentViewController as! PageViewController }

        func write(_ data: Data) throws {
            let temporary = folder.appendingPathComponent("incoming.tmp")
            try data.write(to: temporary)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        }

        func notice() async {
            document.fileDidChange()
            await settle()
        }

        func settle() async {
            for _ in 0..<400 where document.isReloading { try? await Task.sleep(for: .milliseconds(5)) }
        }

        func close() {
            document.close()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @Test func anAtomicReplaceUpdatesThePageInPlace() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n\nSecond.\n")
        defer { file.close() }
        var announced: [String] = []
        file.page.textView.announce = { announced.append($0) }
        try file.write(Data("# Title\n\nFirst, edited.\n\nSecond.\n".utf8))
        await file.notice()
        #expect(file.document.model.source == "# Title\n\nFirst, edited.\n\nSecond.\n")
        #expect(file.page.textView.changeMarks.marks == [.changed(9..<23)])
        #expect(!file.document.isDocumentEdited)
        #expect(file.document.undoManager?.canUndo == true)
        #expect(announced == [PageTextView.fileChangedAnnouncement])
        #expect(try file.document.data(ofType: Self.type) == Data("# Title\n\nFirst, edited.\n\nSecond.\n".utf8))
        let date = try file.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(file.document.fileModificationDate == date)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!file.document.isDocumentEdited)
        file.document.undoManager?.undo()
        try await Task.sleep(for: .milliseconds(50))
        #expect(file.document.model.source == "# Title\n\nFirst.\n\nSecond.\n")
        #expect(file.document.isDocumentEdited)
        file.document.undoManager?.redo()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!file.document.isDocumentEdited)
    }

    @Test func theOutsideChangeIsCountedAtOnce() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        try file.write(Data("# Title\n\nFirst, edited.\n".utf8))
        file.document.reloadChangedFile()
        #expect(file.document.model.source == "# Title\n\nFirst, edited.\n")
        #expect(!file.document.isDocumentEdited)
        #expect(file.document.undoManager?.groupsByEvent == true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!file.document.isDocumentEdited)
    }

    @Test(arguments: [false, true]) func anEditRightAfterAnOutsideChangeLeavesTheDocumentEdited(nextTurn: Bool) async throws {
        let file = try OpenFile("# Title\n\nFirst.\n\nSecond.\n")
        defer { file.close() }
        try file.write(Data("# Title\n\nFirst, edited.\n\nSecond.\n".utf8))
        file.document.reloadChangedFile()
        #expect(file.document.model.source == "# Title\n\nFirst, edited.\n\nSecond.\n")
        if nextTurn { try await Task.sleep(for: .milliseconds(50)) }
        let view = file.page.textView
        view.select(source: 25..<25)
        view.activateAtCaret()
        view.insertText("Mine ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(file.document.model.source == "# Title\n\nFirst, edited.\n\nMine Second.\n")
        for _ in 0..<5 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(file.document.isDocumentEdited)
        try await Task.sleep(for: .milliseconds(1_100))
        #expect(file.document.isDocumentEdited)
        file.document.undoManager?.undo()
        #expect(file.document.model.source == "# Title\n\nFirst, edited.\n\nSecond.\n")
        try await Task.sleep(for: .milliseconds(50))
        if nextTurn { #expect(!file.document.isDocumentEdited) }
        #expect(file.document.undoManager?.undoActionName == PageTextView.outsideChangeActionName)
    }

    @Test func aChangeCountWithoutTheOutsideStepOnTopStaysDone() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        try file.write(Data("# Title\n\nFirst, edited.\n".utf8))
        file.document.reloadChangedFile()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!file.document.isDocumentEdited)
        file.document.updateChangeCount(.changeDone)
        #expect(file.document.isDocumentEdited)
    }

    @Test func anEditNotYetCountedBlocksTheReload() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        let undo = try #require(file.document.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let view = file.page.textView
        view.select(source: 9..<9)
        view.activateAtCaret()
        view.insertText("Mine ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!file.document.isDocumentEdited)
        try file.write(Data("# Title\n\nTheirs.\n".utf8))
        file.document.reloadChangedFile()
        #expect(file.document.model.source == "# Title\n\nMine First.\n")
        #expect(file.document.isReloading)
        undo.endUndoGrouping()
        undo.groupsByEvent = true
        await file.settle()
        try await Task.sleep(for: .milliseconds(50))
        #expect(file.document.model.source == "# Title\n\nMine First.\n")
        #expect(file.document.isDocumentEdited)
    }

    @Test func anAppendUpdatesThePage() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        let handle = try FileHandle(forWritingTo: file.url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\nAppended.\n".utf8))
        try handle.close()
        await file.notice()
        #expect(file.document.model.source == "# Title\n\nFirst.\n\nAppended.\n")
        #expect(file.page.textView.changeMarks.marks == [.changed(17..<26)])
    }

    @Test func aCRLFFileKeepsItsLineEndings() async throws {
        let file = try OpenFile("# Title\r\n\r\nFirst.\r\n\r\nSecond.\r\n")
        defer { file.close() }
        let new = Data("# Title\r\n\r\nFirst.\r\n\r\nSecond, edited.\r\n".utf8)
        try file.write(new)
        await file.notice()
        #expect(file.document.model.source == "# Title\n\nFirst.\n\nSecond, edited.\n")
        #expect(try file.document.data(ofType: Self.type) == new)
    }

    @Test func burstsOfChangesReloadOnce() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        file.document.fileSettleTime = .milliseconds(100)
        var announced: [String] = []
        file.page.textView.announce = { announced.append($0) }
        for index in 0..<5 {
            try file.write(Data("# Title\n\nFirst \(index).\n".utf8))
            file.document.fileDidChange()
        }
        #expect(file.document.model.source == "# Title\n\nFirst.\n")
        await file.settle()
        #expect(file.document.model.source == "# Title\n\nFirst 4.\n")
        #expect(announced.count == 1)
    }

    @Test func unsavedEditsKeepTheStandardConflictHandling() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        let view = file.page.textView
        view.select(source: 9..<9)
        view.activateAtCaret()
        view.insertText("Mine ", replacementRange: NSRange(location: NSNotFound, length: 0))
        file.document.updateChangeCount(.changeDone)
        let opened = file.document.fileModificationDate
        try await Task.sleep(for: .milliseconds(20))
        try file.write(Data("# Title\n\nTheirs.\n".utf8))
        await file.notice()
        #expect(file.document.model.source == "# Title\n\nMine First.\n")
        #expect(file.document.fileModificationDate == opened)
        let onDisk = try file.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(onDisk != opened)
        #expect(file.document.hasUnsavedEdits)
        try await Task.sleep(for: .milliseconds(50))
        #expect(file.document.model.source == "# Title\n\nMine First.\n")
    }

    @Test func aDeletedFileKeepsThePage() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        try FileManager.default.removeItem(at: file.url)
        await file.notice()
        #expect(file.document.model.source == "# Title\n\nFirst.\n")
        #expect(!file.document.isDocumentEdited)
        let view = file.page.textView
        view.select(source: 9..<9)
        view.activateAtCaret()
        view.insertText("New ", replacementRange: NSRange(location: NSNotFound, length: 0))
        file.document.updateChangeCount(.changeDone)
        await withCheckedContinuation { continuation in
            file.document.autosave(withImplicitCancellability: false) { _ in continuation.resume() }
        }
        #expect(try Data(contentsOf: file.url) == Data("# Title\n\nNew First.\n".utf8))
    }

    @Test func ownSavesDoNotReloadThePage() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        var announced: [String] = []
        file.page.textView.announce = { announced.append($0) }
        let view = file.page.textView
        view.select(source: 9..<9)
        view.activateAtCaret()
        view.insertText("Mine ", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(50))
        #expect(file.document.hasUnsavedEdits)
        await withCheckedContinuation { continuation in
            file.document.autosave(withImplicitCancellability: false) { _ in continuation.resume() }
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!file.document.hasUnsavedEdits)
        await file.notice()
        #expect(announced.isEmpty)
        #expect(file.document.undoManager?.canUndo == true)
        #expect(file.document.model.source == "# Title\n\nMine First.\n")
    }

    @Test func aFileThatIsNoLongerTextKeepsThePage() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        defer { file.close() }
        try file.write(Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13]))
        await file.notice()
        #expect(file.document.model.source == "# Title\n\nFirst.\n")
    }

    @Test func theSystemNoticesAnOutsideWrite() async throws {
        let file = try OpenFile("# Title\n\nFirst.\n")
        NSDocumentController.shared.addDocument(file.document)
        defer {
            NSDocumentController.shared.removeDocument(file.document)
            file.close()
        }
        try await Task.sleep(for: .milliseconds(300))
        try Data("# Title\n\nFirst, from outside.\n".utf8).write(to: file.url, options: .atomic)
        for _ in 0..<200 where file.document.model.source != "# Title\n\nFirst, from outside.\n" {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(file.document.model.source == "# Title\n\nFirst, from outside.\n")
    }
}
