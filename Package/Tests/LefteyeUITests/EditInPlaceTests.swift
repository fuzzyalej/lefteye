import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct EditInPlaceTests {
    @Test func clickingAHeadingOrItemKeepsItsTextAndHangsItsSymbols() {
        let page = EditingPage("Intro\n\n## Second heading\n\n- an item in a list\n\nend")
        defer { page.finish() }
        for (text, symbol) in [("Second heading", "## "), ("an item", "- ")] {
            let before = page.open.frame(of: text)
            page.click(page.point(at: page.location(of: text) + 3))
            #expect(page.model.blocks[page.model.activeIndex!].text.hasPrefix(symbol), "\(text)")
            let after = page.open.frame(of: text)
            #expect(abs(before.minX - after.minX) < 1, "\(text) moved from \(before.minX) to \(after.minX)")
            #expect(abs(before.minY - after.minY) < 1, "\(text)")
            #expect(page.open.frame(of: symbol).maxX <= after.minX + 1, "\(symbol) hangs before \(text)")
            if symbol == "## " { #expect(page.open.frame(of: symbol).minX < page.open.column.lowerBound - 1) }
            page.expectInStep(text)
        }
    }

    @Test(arguments: ["### A third-level heading", "#### Fourth-level heading", "# First-level heading"])
    func narrowWindowsKeepHangingSymbolsInView(heading: String) {
        let text = String(heading.drop { $0 == "#" || $0 == " " })
        let marks = String(heading.prefix { $0 == "#" })
        let page = EditingPage("Intro\n\n\(heading)\n\nend", width: 360)
        defer { page.finish() }
        page.caret(atSource: page.offset(of: text) + 2)
        page.open.layOut()
        #expect(page.open.frame(of: marks).minX >= 0, "\(marks) starts at \(page.open.frame(of: marks).minX)")
        #expect(page.open.frame(of: text).minX >= page.open.column.lowerBound - 0.5)
        page.expectInStep()

        let wide = EditingPage("Intro\n\n\(heading)\n\nend")
        defer { wide.finish() }
        wide.caret(atSource: wide.offset(of: text) + 2)
        let hanging = wide.open.frame(of: text).minX
        wide.open.window.setContentSize(NSSize(width: 360, height: 900))
        wide.open.window.layoutIfNeeded()
        wide.open.layOut()
        #expect(wide.open.frame(of: marks).minX >= 0)
        wide.expectInStep("narrowed")
        wide.open.window.setContentSize(NSSize(width: wide.open.controller.standardSize.width, height: 900))
        wide.open.window.layoutIfNeeded()
        wide.open.layOut()
        #expect(abs(wide.open.frame(of: text).minX - hanging) < 0.5)
        wide.expectInStep("widened")
    }

    @Test func aWrappedLineThatStartsWithCodeKeepsTheSelectionUnderTheText() throws {
        let paragraphs = (1...3).map { length in
            (1...3).map { "\(String(repeating: "x", count: length + $0 % 5)) `\(Array(repeating: "MMMM", count: 12 + $0).joined(separator: " "))`" }
                .joined(separator: " ")
        }
        let page = EditingPage(paragraphs.joined(separator: "\n\n"), width: 700)
        defer { page.finish() }
        page.open.layOut()
        var checked = 0
        for paragraph in paragraphs {
            page.caret(atSource: page.offset(of: paragraph))
            page.open.layOut()
            let active = page.page.range(ofBlock: try #require(page.model.activeIndex))
            let starts = wrappedCodeStarts(in: page).filter { NSLocationInRange($0, active) }
            let image = page.open.capture()
            for location in starts.prefix(3) {
                let frame = page.frame(ofCharacterAt: location)
                let ink = try #require(image.firstInk(in: frame.insetBy(dx: -6, dy: 2)), "no ink at \(location)")
                #expect(abs(ink - frame.minX) < 2, "text starts at \(ink), selection at \(frame.minX)")
                checked += 1
            }
        }
        #expect(checked >= 6)
    }

    @Test func aWrappedLineThatStartsWithCodeKeepsItsPaddingWhenNotEditing() throws {
        let paragraphs = (1...8).map { length in
            (1...14).map { "\(String(repeating: "x", count: length + $0 % 5)) `MMMMMMMM`" }.joined(separator: " ")
        }
        let page = EditingPage(paragraphs.joined(separator: "\n\n"), width: 700)
        defer { page.finish() }
        page.open.layOut()
        let starts = wrappedCodeStarts(in: page)
        try #require(starts.count >= 6)
        let padding = page.page.theme.inlineCode.padX
        let image = page.open.capture()
        var shifts: [CGFloat] = []
        for location in starts.prefix(6) {
            let frame = page.frame(ofCharacterAt: location)
            let ink = try #require(image.firstInk(in: frame.insetBy(dx: -6, dy: 2)), "no ink at \(location)")
            shifts.append(ink - frame.minX)
        }
        #expect(shifts.allSatisfy { $0 > -1 && $0 < padding + 2 }, "\(shifts)")
        #expect(shifts.contains { $0 > padding - 1 }, "\(shifts)")
    }

    private func wrappedCodeStarts(in page: EditingPage) -> [Int] {
        let text = page.storage
        var starts: [Int] = []
        for fragment in page.open.fragments {
            let base = page.open.location(of: fragment)
            for line in fragment.textLineFragments.dropFirst() where line.characterRange.length > 0 {
                let location = base + line.characterRange.location
                guard location < text.length, text.attribute(.inlineCode, at: location, effectiveRange: nil) != nil,
                    (text.string as NSString).character(at: location) == 0x4D
                else { continue }
                starts.append(location)
            }
        }
        return starts
    }

    @Test func changingTheTextSizeKeepsTheSelectionAndTheActiveBlock() {
        let page = EditingPage("one\n\ntwo **bold** words\n\nthree")
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "bold"))
        let start = page.textView.selectedRange().location
        page.textView.setSelectedRange(NSRange(location: start, length: 4))
        let selection = page.textView.sourceSelection
        let active = page.model.activeIndex
        #expect(active == 1)
        page.open.controller.makeTextBigger(nil)
        #expect(page.textView.sourceSelection == selection)
        #expect(page.model.activeIndex == active)
        page.expectInStep("bigger")
        page.open.controller.makeTextStandardSize(nil)
        #expect(page.textView.sourceSelection == selection)
        #expect(page.model.activeIndex == active)
        page.expectInStep("standard")
    }

    @Test func commandClickOpensALinkAndAPlainClickEdits() {
        let page = EditingPage("See [the docs](https://example.com/docs) here.\n\nnext")
        defer { page.finish() }
        var opened: [URL] = []
        page.textView.openURL = { opened.append($0) }
        let point = page.point(at: page.location(of: "docs"))
        page.textView.mouseDown(with: page.mouseEvent(at: point, modifierFlags: .command))
        #expect(opened == [URL(string: "https://example.com/docs")!])
        #expect(page.model.activeIndex == nil)
        let textView = page.textView
        textView.trackMouse = { event in
            let location = textView.characterIndexForInsertion(at: textView.convert(event.locationInWindow, from: nil))
            textView.setSelectedRange(NSRange(location: location, length: 0))
        }
        textView.mouseDown(with: page.mouseEvent(at: point))
        #expect(opened.count == 1)
        #expect(page.model.activeIndex == 0)
        page.expectInStep()
        textView.baseURL = URL(fileURLWithPath: "/tmp/notes/", isDirectory: true)
        #expect(textView.linkURL("sub/a%20b.md#top") == URL(fileURLWithPath: "/tmp/notes/sub/a b.md"))
    }

    @Test func clickingARemoteImageLoadsItWithoutEditing() async throws {
        let source = "https://a.b/picture.png"
        let loader = RecordingImageLoader([:])
        let page = EditingPage("text\n\n![A picture](\(source))\n\nend", loader: loader)
        defer { page.finish() }
        let fragment = page.open.fragments[1]
        let origin = page.textView.textContainerOrigin
        let point = CGPoint(x: page.open.column.lowerBound + 20, y: origin.y + fragment.layoutFragmentFrame.minY + fragment.topMargin + 12)
        try #require(page.textView.imageClick(at: point) != nil)
        page.textView.trackMouse = { _ in Issue.record("The click reached the text view") }
        page.textView.mouseDown(with: page.mouseEvent(at: point))
        await page.open.images.settle()
        #expect(loader.requests == [source])
        #expect(page.model.activeIndex == nil)
    }

    @Test(arguments: [
        ("before\n\n| name | value |\n|---|---|\n| alpha | 1 |\n| beta | 2 |\n\nafter", "beta"),
        ("---\ntitle: Hello there\nauthor: Someone\n---\n\nbody", "Someone"),
    ])
    func clickingAnObjectPutsTheCaretInItsSource(source: String, target: String) throws {
        let page = EditingPage(source)
        defer { page.finish() }
        let wanted = page.offset(of: target)..<(page.offset(of: target) + target.utf16.count)
        let fragment = try #require(page.open.fragments.first { $0.placedObject != nil })
        let origin = page.textView.textContainerOrigin
        let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
        var hit: (CGPoint, Int)?
        for y in stride(from: frame.minY, to: frame.maxY, by: 2) where hit == nil {
            for x in stride(from: frame.minX, to: frame.maxX, by: 4) {
                if let offset = page.textView.sourceOffset(at: CGPoint(x: x, y: y)), wanted.contains(offset) {
                    hit = (CGPoint(x: x, y: y), offset)
                    break
                }
            }
        }
        let (point, offset) = try #require(hit)
        page.click(point)
        #expect(page.model.cursor == offset)
        #expect(page.model.activeIndex != nil)
        #expect(page.textView.sourceSelection == offset..<offset)
        page.expectInStep()
    }

    @Test func anEmptyLastItemCanBeClickedAndTyped() throws {
        let page = EditingPage("- one\n- ")
        defer { page.finish() }
        let frame = try #require(page.textView.emptyEnd?.frame)
        page.click(CGPoint(x: frame.minX + 10, y: frame.midY))
        #expect(page.model.cursor == page.source.utf16.count)
        page.type("x")
        #expect(page.source == "- one\n- x")
        page.expectInStep()
    }

    @Test func selectAllThenDeleteEmptiesTheFile() {
        let source = "# Title\n\n- a\n- b\n\n> quote\n\n```\ncode\n```\n\n| a |\n|---|\n| 1 |\n"
        let page = EditingPage(source)
        defer { page.finish() }
        page.textView.selectAll(nil)
        page.textView.deleteBackward(nil)
        #expect(page.source == "")
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == source)
        page.expectInStep("undone")
    }

    @Test func deletingAcrossBlocksActivatesTheEditedBlock() {
        let page = EditingPage("first **one** more\n\nsecond *two* more\n\nthird")
        defer { page.finish() }
        #expect(page.model.activeIndex == nil)
        let start = page.location(of: "one") + 1
        let end = page.location(of: "two") + 1
        page.textView.setSelectedRange(NSRange(location: start, length: end - start))
        page.textView.deleteBackward(nil)
        #expect(page.model.activeIndex == 0)
        #expect(page.source == "first **o***wo* more\n\nthird")
        #expect(page.storage.string == "first **o***wo* more\nthird")
        page.expectInStep()
    }

    @Test func finishingACompositionRestylesTheComposedText() {
        let page = EditingPage("a **bold** c\n\nend")
        defer { page.finish() }
        page.caret(atSource: page.offset(of: "old"))
        page.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(page.textView.hasMarkedText())
        page.textView.unmarkText()
        #expect(!page.textView.hasMarkedText())
        #expect(page.source == "a **b´old** c\n\nend")
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == "a **bold** c\n\nend")
    }

    @Test func reparseWaitsForTheLastKeystrokeAndForComposition() async throws {
        let page = EditingPage("one\n\ntwo")
        defer { page.finish() }
        page.textView.editing.reparseDelay = .milliseconds(50)
        page.caret(atSource: 3)
        page.type("x")
        #expect(page.textView.editing.unparsed != nil)
        try await waitUntil { page.textView.editing.unparsed == nil }
        page.textView.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.textView.editing.unparsed != nil)
        page.type("é")
        try await waitUntil { page.textView.editing.unparsed == nil }
        #expect(page.source == "onexé\n\ntwo")
        page.expectInStep()
    }

    @Test func droppingTextMovesItAsOneUndoStep() {
        let source = "alpha beta\n\ngamma"
        let page = EditingPage(source)
        defer { page.finish() }
        let beta = page.location(of: "beta")
        page.textView.setSelectedRange(NSRange(location: beta, length: 4))
        page.textView.drop("beta", at: page.location(of: "gamma"), moving: NSRange(location: beta, length: 4))
        #expect(page.source == "alpha \n\nbetagamma")
        #expect(page.textView.sourceSelection == page.offset(of: "betagamma")..<(page.offset(of: "betagamma") + 4))
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == source)
        #expect(!page.undo.canUndo)
        page.expectInStep("undone")
    }

    @Test func smartQuotesAndDashesStayOff() {
        let page = EditingPage("say\n\nend")
        defer { page.finish() }
        #expect(!page.textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(!page.textView.isAutomaticDashSubstitutionEnabled)
        page.caret(atSource: 3)
        for piece in [" \"hi\"", " --", " it's"] { page.type(piece) }
        #expect(page.source == "say \"hi\" -- it's\n\nend")
    }

    @Test func forgettingDistantLayoutKeepsTheViewAndTheText() throws {
        let source = (1...2_400).map { "Paragraph \($0) has enough words to wrap once in the column, more or less." }.joined(separator: "\n\n")
        let page = EditingPage(source, height: 600)
        defer { page.finish() }
        let view = page.textView
        #expect(!view.canSettleHeight)
        let clip = page.open.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: view.frame(ofLocation: page.location(of: "Paragraph 1200 ")).minY - 200))
        page.open.scrollView.reflectScrolledClipView(clip)
        page.open.layOut()
        page.open.layoutManager.textViewportLayoutController.layoutViewport()
        let anchor = page.location(of: "Paragraph 1201 ")
        let before = page.screenTop(ofBlockAt: anchor)
        let below = page.location(of: "Paragraph 2100 ")
        #expect(page.layoutState(at: below) == .layoutAvailable)
        view.distantLayout.laidOut = 0..<page.storage.length
        view.forgetDistantLayout()
        #expect(page.layoutState(at: below) != .layoutAvailable)
        #expect(page.layoutState(at: anchor) == .layoutAvailable)
        let laidOut = try #require(view.distantLayout.laidOut)
        #expect(laidOut.contains(anchor))
        #expect(laidOut.count < 3 * PageTextView.laidOutReach)
        #expect(abs(page.screenTop(ofBlockAt: anchor) - before) < 1)
        page.caret(atSource: page.offset(of: "Paragraph 1201 ") + 4)
        page.type("x")
        #expect(page.source.contains("Paraxgraph 1201 "))
        page.expectInStep()
        page.open.layOut()
        clip.scroll(to: NSPoint(x: 0, y: view.frame(ofLocation: page.location(of: "Paragraph 1200 ")).minY - 200))
        page.open.scrollView.reflectScrolledClipView(clip)
        page.open.layoutManager.textViewportLayoutController.layoutViewport()
        #expect(page.layoutState(at: below) == .layoutAvailable)
        view.distantLayout.laidOut = 0..<page.storage.length
        view.distantLayout.isTooFar = true
        let top = page.screenTop(ofBlockAt: anchor)
        page.type("y")
        #expect(!view.distantLayout.isTooFar)
        #expect(page.layoutState(at: below) != .layoutAvailable)
        #expect(abs(page.screenTop(ofBlockAt: anchor) - top) < 1, "moved from \(top) to \(page.screenTop(ofBlockAt: anchor))")
        #expect(page.source.contains("Paraxygraph 1201 "))
        page.expectInStep("after forgetting before an edit")
    }
}

@MainActor @Suite struct DocumentEditingTests {
    private let type = "net.daringfireball.markdown"

    private func file(_ data: Data) throws -> (folder: URL, file: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lefteye-document-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("note.md")
        try data.write(to: url)
        return (folder, url)
    }

    @Test func textTheEncodingCantHoldCanBeSavedAsUTF8() throws {
        let (folder, url) = try file(Data([0x63, 0x61, 0x66, 0xE9, 0x0D, 0x0A, 0x6E, 0x65, 0x78, 0x74, 0x0D, 0x0A]))
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = try MarkdownDocument(contentsOf: url, ofType: type)
        document.makeWindowControllers()
        defer { document.close() }
        #expect(document.model.source == "café\nnext\n")
        let view = try #require(document.windowControllers.first?.contentViewController as? PageViewController).textView
        view.select(source: 4..<4)
        view.activateAtCaret()
        view.insertText("😀", replacementRange: NSRange(location: NSNotFound, length: 0))
        var thrown: (any Error)?
        do { _ = try document.data(ofType: type) } catch { thrown = error }
        let error = try #require(thrown as? NotRepresentableText)
        #expect(error.recoveryOptions.count == 2)
        #expect(error.attemptRecovery(optionIndex: 1) == false)
        #expect(throws: NotRepresentableText.self) { try document.data(ofType: type) }
        #expect(error.attemptRecovery(optionIndex: 0))
        #expect(try document.data(ofType: type) == Data("café😀\r\nnext\r\n".utf8))
    }

    @Test func revertingShowsTheSavedText() throws {
        let original = "# Title\n\nbody text\n"
        let (folder, url) = try file(Data(original.utf8))
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = try MarkdownDocument(contentsOf: url, ofType: type)
        document.makeWindowControllers()
        defer { document.close() }
        let controller = try #require(document.windowControllers.first?.contentViewController as? PageViewController)
        let view = controller.textView
        view.select(source: 13..<13)
        view.activateAtCaret()
        view.insertText("changed ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(document.model.source == "# Title\n\nbodychanged  text\n")
        try document.revert(toContentsOf: url, ofType: type)
        #expect(document.model.source == original)
        #expect(controller.page.storage.textStorage?.string == document.model.blocks.map(\.text).joined(separator: "\n"))
        #expect(document.undoManager?.canUndo != true)
        #expect(!document.isDocumentEdited)
    }
}

extension EditingPage {
    func frame(ofCharacterAt location: Int) -> CGRect {
        let contents = page.storage
        let start = contents.location(contents.documentRange.location, offsetBy: location)!
        let end = contents.location(start, offsetBy: 1)!
        var frame = CGRect.null
        open.layoutManager.enumerateTextSegments(in: NSTextRange(location: start, end: end)!, type: .standard) { _, segment, _, _ in
            frame = frame.union(segment)
            return false
        }
        let origin = textView.textContainerOrigin
        return frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func layoutState(at location: Int) -> NSTextLayoutFragment.State? {
        let contents = page.storage
        guard let start = contents.location(contents.documentRange.location, offsetBy: location) else { return nil }
        var state: NSTextLayoutFragment.State?
        open.layoutManager.enumerateTextLayoutFragments(from: start, options: []) { fragment in
            state = fragment.state
            return false
        }
        return state
    }
}

extension NSBitmapImageRep {
    func firstInk(in rect: CGRect) -> CGFloat? {
        let scale = CGFloat(pixelsWide) / size.width
        for x in stride(from: rect.minX, to: rect.maxX, by: 0.5) {
            for y in stride(from: rect.minY, to: rect.maxY, by: 0.5) {
                guard let color = colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB) else { continue }
                if 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent < 0.45 { return x }
            }
        }
        return nil
    }
}

@MainActor
func waitUntil(_ condition: () -> Bool, seconds: Double = 60) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(condition())
}
