import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct EditingWithOptionsTests {
    static let longLine = "let route = [" + (1...40).map { "\"stop\($0)\"" }.joined(separator: ", ") + "]"
    static let source = """
        # Title of the plan

        First paragraph with a few words before the code.

        ```swift
        \(longLine)
        let short = 1
        ```

        Second paragraph after the code, with quick brown words to select.

        - item one
        - item two
        """

    struct Change: CustomTestStringConvertible, Sendable {
        let name: String
        let options: @Sendable @MainActor (inout PageOptions) -> Void
        let usesZoomCommand: Bool

        var testDescription: String { name }

        @MainActor func apply(to controller: PageViewController) {
            if usesZoomCommand {
                controller.makeTextBigger(nil)
                return
            }
            var changed = controller.options
            options(&changed)
            controller.options = changed
        }
    }

    nonisolated static let changes: [Change] = [
        Change(name: "theme", options: { $0.theme = Theme.all.first { $0.id == "lamp" }! }, usesZoomCommand: false),
        Change(name: "zoom", options: { $0.textSize = TextSize(step: Zoom.standard.index + 1)! }, usesZoomCommand: true),
        Change(name: "narrow page", options: { $0.pageWidth = .narrow }, usesZoomCommand: false),
        Change(name: "wide page", options: { $0.pageWidth = .wide }, usesZoomCommand: false),
        Change(name: "no code wrapping", options: { $0.wrapsCode = false }, usesZoomCommand: false),
        Change(
            name: "all at once",
            options: {
                $0.theme = Theme.all.first { $0.id == "console" }!
                $0.textSize = TextSize(step: Zoom.standard.index + 2)!
                $0.pageWidth = .wide
                $0.wrapsCode = false
            }, usesZoomCommand: false),
    ]

    nonisolated static let targets = ["quick brown", "Title of", "stop3", "item two", "a few words"]

    @Test(arguments: changes, targets) func changingAnOptionKeepsTheEditAndLooksFresh(change: Change, target: String) {
        let page = EditingPage(Self.source, width: 1400)
        defer { page.finish() }
        let selection = select(target, in: page)
        let active = page.model.activeIndex
        #expect(active != nil)
        change.apply(to: page.open.controller)
        page.open.settleViewport()
        #expect(page.source == Self.source, "\(change.name)")
        #expect(page.model.activeIndex == active, "\(change.name)")
        #expect(page.textView.sourceSelection == selection, "\(change.name)")
        #expect(selectedText(page) == target, "\(change.name)")
        page.expectInStep(change.name)
        expectLooksFresh(page, change: change, target: target)

        page.type("X")
        page.type("yz")
        let typed = (Self.source as NSString).replacingCharacters(in: NSRange(selection), with: "Xyz")
        #expect(page.source == typed, "\(change.name)")
        #expect(page.textView.sourceSelection == (selection.lowerBound + 3)..<(selection.lowerBound + 3), "\(change.name)")
        page.expectInStep("typed after \(change.name)")

        while page.undo.canUndo { page.undo.undo() }
        #expect(page.source == Self.source, "undo after \(change.name)")
        page.expectInStep("undo after \(change.name)")
    }

    @Test(arguments: changes) func changingBackRestoresTheFirstLook(change: Change) {
        let page = EditingPage(Self.source, width: 1400)
        defer { page.finish() }
        let selection = select("quick brown", in: page)
        let before = Look(page.page)
        let original = page.open.controller.options
        change.apply(to: page.open.controller)
        page.open.controller.options = original
        page.open.controller.makeTextStandardSize(nil)
        #expect(Look(page.page).firstDifference(from: before) == nil, "\(change.name)")
        #expect(page.textView.sourceSelection == selection, "\(change.name)")
    }

    @Test func anActiveCodeBlockStaysTextWhenWrappingIsOff() {
        let page = EditingPage(Self.source, width: 1400)
        defer { page.finish() }
        _ = select("stop3", in: page)
        var options = page.open.controller.options
        options.wrapsCode = false
        page.open.controller.options = options
        page.open.settleViewport()
        #expect(page.textView.wideCodeViews.isEmpty)
        #expect(!page.open.fragments.contains { $0.placedObject?.content is UnwrappedCode })
        page.textView.cancelOperation(nil)
        page.open.settleViewport()
        #expect(page.model.activeIndex == nil)
        #expect(page.textView.wideCodeViews.count == 1)
        #expect(page.open.fragments.contains { $0.placedObject?.content is UnwrappedCode })
        page.expectInStep("after Escape")
    }

    @Test func clickingUnwrappedCodeEditsAtTheClickedCharacter() throws {
        let page = EditingPage(Self.source, width: 1400)
        defer { page.finish() }
        var options = page.open.controller.options
        options.wrapsCode = false
        page.open.controller.options = options
        page.open.settleViewport()
        let fragment = try #require(page.open.fragments.first { $0.placedObject?.content is UnwrappedCode })
        let (content, frame) = try #require(fragment.placedObject)
        let code = try #require(content as? UnwrappedCode)
        let origin = page.textView.textContainerOrigin
        let point = CGPoint(
            x: fragment.layoutFragmentFrame.minX + frame.minX + origin.x + 1,
            y: fragment.layoutFragmentFrame.minY + frame.minY + origin.y + code.lineHeight * 1.5)
        page.click(point)
        let start = page.offset(of: "let short")
        #expect(page.model.activeIndex == page.model.position(forSource: start)?.block)
        #expect(page.textView.sourceSelection == start..<start)
        page.type("var ")
        #expect(page.source.contains("var let short = 1"))
        page.expectInStep("typed in clicked code")
    }

    @Test(arguments: [0, 700, 1_500] as [CGFloat]) func theTopLineStaysWhileABlockIsActive(top: CGFloat) {
        let page = EditingPage(Fixture.searchMove, height: 500)
        defer { page.finish() }
        let clip = page.open.scrollView.contentView
        page.open.settleViewport()
        clip.scroll(to: NSPoint(x: 0, y: top))
        page.open.scrollView.reflectScrolledClipView(clip)
        page.open.settleViewport()
        let middle = page.textView.characterIndexForInsertion(at: NSPoint(x: page.textView.bounds.midX, y: clip.bounds.midY))
        page.textView.setSelectedRange(NSRange(location: middle, length: 0))
        page.textView.activateAtCaret()
        page.open.settleViewport()
        let active = page.model.activeIndex
        let selection = page.textView.sourceSelection
        let before = topLine(page)
        page.open.controller.theme = Theme.all.first { $0.id == "chapter" }!
        page.open.settleViewport()
        let after = topLine(page)
        #expect(after.contains(before.lowerBound), "at \(top): \(before) became \(after)")
        #expect(page.model.activeIndex == active)
        #expect(page.textView.sourceSelection == selection)
        if top == 0 { #expect(clip.bounds.minY == 0) }
    }

    private func topLine(_ page: EditingPage) -> Range<Int> {
        let visible = page.open.scrollView.contentView.bounds.minY - page.textView.textContainerOrigin.y
        for fragment in page.open.fragments {
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY > visible else { continue }
            let start = page.open.location(of: fragment)
            for line in fragment.textLineFragments where line.typographicBounds.maxY + frame.minY > visible {
                return (start + line.characterRange.location)..<(start + line.characterRange.upperBound)
            }
            return start..<(start + 1)
        }
        return 0..<0
    }

    @Test func aChangeDuringCompositionKeepsTheComposedText() {
        let page = EditingPage(Self.source, width: 1400)
        defer { page.finish() }
        let start = page.offset(of: "quick")
        page.caret(atSource: start)
        page.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(page.textView.hasMarkedText())
        page.open.controller.theme = Theme.all.first { $0.id == "draft" }!
        #expect(!page.textView.hasMarkedText())
        #expect(page.source.contains("かquick"))
        page.expectInStep("composition")
        page.type("z")
        #expect(page.source.contains("かzquick"))
        page.expectInStep("typed after composition")
        page.caret(atSource: page.offset(of: "brown"))
        page.textView.setMarkedText("ね", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        page.textView.unmarkText()
        #expect(page.source.contains("ねbrown"))
        page.expectInStep("second composition")
    }

    @Test func smartPunctuationReachesTheModel() {
        let page = EditingPage("Say hi\n\n```\ncode\n```")
        defer { page.finish() }
        var options = page.open.controller.options
        options.usesSmartPunctuation = true
        page.open.controller.options = options
        page.caret(atSource: 3)
        #expect(page.model.activeIndex == 0)
        for character in " \"yes\" -- ok it's" { page.type(String(character)) }
        #expect(page.source == "Say \u{201C}yes\u{201D} \u{2014} ok it\u{2019}s hi\n\n```\ncode\n```")
        page.expectInStep("smart quotes")
        let code = page.offset(of: "code")
        page.caret(atSource: code)
        for character in "\"a\" -- b" { page.type(String(character)) }
        #expect(page.source.hasSuffix("```\n\"a\" -- bcode\n```"))
        page.expectInStep("code")
        while page.undo.canUndo { page.undo.undo() }
        #expect(page.source == "Say hi\n\n```\ncode\n```")
    }

    @Test func pastingKeepsStraightQuotes() {
        let page = EditingPage("Say hi")
        defer { page.finish() }
        var options = page.open.controller.options
        options.usesSmartPunctuation = true
        page.open.controller.options = options
        page.caret(atSource: 3)
        page.pasteboard.clearContents()
        page.pasteboard.setString("\"", forType: .string)
        page.textView.paste(nil)
        #expect(page.source == "Say\" hi")
        page.expectInStep("paste")
    }

    @Test func spellingFollowsTheSettingOnTheEditablePage() {
        let page = EditingPage("Wrds")
        defer { page.finish() }
        #expect(page.textView.isEditable)
        #expect(page.textView.isContinuousSpellCheckingEnabled)
        var options = page.open.controller.options
        options.checksSpelling = false
        page.open.controller.options = options
        #expect(!page.textView.isContinuousSpellCheckingEnabled)
        #expect(page.textView.isEditable)
    }

    private func select(_ target: String, in page: EditingPage) -> Range<Int> {
        let start = page.offset(of: target)
        page.caret(atSource: start)
        let selection = start..<(start + target.utf16.count)
        page.textView.select(source: selection)
        return selection
    }

    private func selectedText(_ page: EditingPage) -> String {
        (page.storage.string as NSString).substring(with: page.textView.selectedRange())
    }

    private func expectLooksFresh(_ page: EditingPage, change: Change, target: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let fresh = EditingPage(Self.source, width: 1400)
        defer { fresh.finish() }
        var options = fresh.open.controller.options
        change.options(&options)
        fresh.open.controller.options = options
        let selection = select(target, in: fresh)
        fresh.open.settleViewport()
        #expect(fresh.textView.sourceSelection == selection, sourceLocation: sourceLocation)
        #expect(fresh.page.theme.layout.columnWidth == page.page.theme.layout.columnWidth, "\(change.name)", sourceLocation: sourceLocation)
        #expect(fresh.page.columnWidth == page.page.columnWidth, "\(change.name)", sourceLocation: sourceLocation)
        #expect(fresh.page.margin == page.page.margin, "\(change.name)", sourceLocation: sourceLocation)
        #expect(Look(page.page).firstDifference(from: Look(fresh.page)) == nil, "\(change.name)", sourceLocation: sourceLocation)
        #expect(fresh.textView.selectedRange() == page.textView.selectedRange(), "\(change.name)", sourceLocation: sourceLocation)
        #expect(fresh.textView.wideCodeViews.count == page.textView.wideCodeViews.count, "\(change.name)", sourceLocation: sourceLocation)
    }
}
