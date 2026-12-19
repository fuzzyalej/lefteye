import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct PageOptionsTests {
    private static let lamp = Theme.named("lamp")!
    private static let longLine = String(repeating: "let value = compute(first, second, third) ", count: 6)

    @Test func theDefaultsMatchTheSpec() {
        let options = PageOptions()
        #expect(options.theme.id == Theme.plain.id)
        #expect(options.textSize == .medium)
        #expect(options.textSize.scale == 1)
        #expect(options.pageWidth == .medium)
        #expect(options.imageDimming == .inLamp)
        #expect(options.wrapsCode)
        #expect(!options.loadsWebImages)
        #expect(options.checksSpelling)
        #expect(!options.usesSmartPunctuation)
    }

    @Test func pageWidthsComeFromTheThemeFile() {
        #expect(PageWidth.narrow.scale == 0.85)
        #expect(PageWidth.medium.scale == 1)
        #expect(PageWidth.wide.scale == 1.2)
    }

    @Test(arguments: PageWidth.allCases) func pageWidthScalesTheColumn(width: PageWidth) {
        let page = OpenPage("Words", width: 1_600)
        page.controller.options = options(page) { $0.pageWidth = width }
        let column = (Theme.plain.layout.columnWidth * width.scale).rounded()
        #expect(page.controller.page.columnWidth == column)
        #expect(page.theme.layout.gutter == Theme.plain.layout.gutter)
        #expect(page.controller.standardSize.width >= column + 2 * page.theme.layout.gutter)
    }

    @Test func pageWidthAndTextSizeCombine() throws {
        let page = OpenPage("Words", width: 2_000)
        let size = try #require(TextSize(step: 4))
        page.controller.options = options(page) {
            $0.pageWidth = .wide
            $0.textSize = size
        }
        #expect(page.controller.page.columnWidth == (Theme.plain.layout.columnWidth * size.scale * PageWidth.wide.scale).rounded())
        page.controller.makeTextBigger(nil)
        page.controller.makeTextStandardSize(nil)
        #expect(page.controller.page.columnWidth == (Theme.plain.layout.columnWidth * size.scale * PageWidth.wide.scale).rounded())
    }

    @Test func aWiderPageGrowsANarrowWindow() {
        let page = OpenPage("Words")
        let before = page.window.contentLayoutRect.width
        page.controller.options = options(page) { $0.pageWidth = .wide }
        #expect(page.window.contentLayoutRect.width > before)
        #expect(page.controller.page.columnWidth == (Theme.plain.layout.columnWidth * PageWidth.wide.scale).rounded())
    }

    @Test func textSizeUsesTheZoomSteps() throws {
        #expect(TextSize.all.map(\.scale) == Zoom.scales)
        #expect(TextSize(step: TextSize.all.count) == nil)
        #expect(TextSize.nearest(toScale: 1.14) == TextSize(step: 3))
        let page = OpenPage("Words")
        let size = try #require(TextSize(step: 3))
        page.controller.options = options(page) { $0.textSize = size }
        #expect(page.theme.body.size == Theme.plain.scaled(by: size.scale).body.size)
        let actualSize = NSMenuItem(title: "", action: #selector(PageViewController.makeTextStandardSize), keyEquivalent: "")
        #expect(!page.controller.validateMenuItem(actualSize))
        page.controller.makeTextBigger(nil)
        #expect(page.controller.validateMenuItem(actualSize))
        page.controller.makeTextStandardSize(nil)
        #expect(page.theme.body.size == Theme.plain.scaled(by: size.scale).body.size)
    }

    @Test func settingTheThemeKeepsTheOtherOptions() {
        let page = OpenPage("Words", width: 1_600)
        page.controller.options = options(page) { $0.pageWidth = .narrow }
        page.controller.theme = Self.lamp
        #expect(page.controller.options.theme.id == Self.lamp.id)
        #expect(page.controller.options.pageWidth == .narrow)
        #expect(page.controller.page.columnWidth == (Self.lamp.layout.columnWidth * PageWidth.narrow.scale).rounded())
    }

    @Test(arguments: ImageDimming.allCases, ["plain", "lamp"]) func dimmingFollowsItsChoice(choice: ImageDimming, themeID: String) async throws {
        let theme = try #require(Theme.named(themeID))
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("solid.png", width: 300, height: 150)
        let page = OpenPage("![a](solid.png)", theme: theme, folder: folder.url)
        page.controller.options = options(page) { $0.imageDimming = choice }
        let dims = choice == .inAllThemes || (choice == .inLamp && themeID == "lamp")
        #expect(choice.dims(theme) == dims)
        page.window.appearance = NSAppearance(named: .darkAqua)
        await page.controller.showImages()
        let dark = blue(in: page)
        page.window.appearance = NSAppearance(named: .aqua)
        await page.controller.showImages()
        let light = blue(in: page)
        let undimmed = 0.9 * 255
        #expect(abs(light - undimmed) <= 3, "light mode is never dimmed")
        let expected = dims ? undimmed * (1 - theme.image.dimming) : undimmed
        #expect(abs(dark - expected) <= 3, "\(choice) in \(themeID): \(dark) instead of \(expected)")
    }

    @Test func changingTheDimmingRedrawsAnOpenPage() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("solid.png", width: 300, height: 150)
        let page = OpenPage("![a](solid.png)", folder: folder.url)
        page.window.appearance = NSAppearance(named: .darkAqua)
        await page.controller.showImages()
        let before = blue(in: page)
        page.controller.options = options(page) { $0.imageDimming = .inAllThemes }
        await page.controller.showImages()
        #expect(blue(in: page) < before - 20)
    }

    @Test func alwaysLoadsWebImagesWithoutAClick() async throws {
        let loader = RecordingImageLoader(["https://a.b/c.png": try ImageFolder.image(width: 400, height: 200)])
        let page = OpenPage("![Chart](https://a.b/c.png)", loader: loader)
        _ = page.capture()
        await page.images.settle()
        #expect(loader.requests == [])
        page.controller.options = options(page) { $0.loadsWebImages = true }
        await page.images.settle()
        #expect(loader.requests == ["https://a.b/c.png"])
        #expect(page.images.state(of: "https://a.b/c.png").isReady)
    }

    @Test func alwaysLoadsImagesThatAppearLater() async throws {
        let loader = RecordingImageLoader(["https://a.b/new.png": try ImageFolder.image(width: 400, height: 200)])
        let page = OpenPage("Words", loader: loader)
        page.controller.options = options(page) { $0.loadsWebImages = true }
        let source = "Words\n\n![New](https://a.b/new.png)"
        let change = page.model.apply([SourceEdit(range: 5..<5, replacement: "\n\n![New](https://a.b/new.png)")], cursor: nil)
        page.controller.apply(change.changes, around: 0..<source.utf16.count)
        _ = page.capture()
        await page.images.settle()
        #expect(loader.requests == ["https://a.b/new.png"])
        #expect(page.images.state(of: "https://a.b/new.png").isReady)
    }

    @Test func onClickStillWaitsForAClick() async throws {
        let loader = RecordingImageLoader([:])
        let page = OpenPage("![Chart](https://a.b/c.png)", loader: loader)
        page.controller.options = options(page) { $0.loadsWebImages = false }
        _ = page.capture()
        await page.images.settle()
        #expect(loader.requests == [])
    }

    @Test func editingOptionsReachTheTextView() {
        let page = OpenPage("Words")
        #expect(page.textView.isContinuousSpellCheckingEnabled)
        #expect(!page.textView.usesSmartPunctuation)
        page.controller.options = options(page) {
            $0.checksSpelling = false
            $0.usesSmartPunctuation = true
        }
        #expect(!page.textView.isContinuousSpellCheckingEnabled)
        #expect(page.textView.usesSmartPunctuation)
        #expect(!page.textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(!page.textView.isAutomaticDashSubstitutionEnabled)
    }

    @Test func smartQuotesChangeOnlyTextTypedAfterwards() {
        let page = editablePage("She said \"hi\" -- then left")
        type(" \"yes\"", at: "hi\"", in: page)
        #expect(page.storage.string == "She said \"hi\" \"yes\" -- then left")
        page.controller.options = options(page) { $0.usesSmartPunctuation = true }
        #expect(page.storage.string == "She said \"hi\" \"yes\" -- then left")
        type(" \"no\" it's", at: "yes\"", in: page)
        #expect(page.storage.string == "She said \"hi\" \"yes\" \u{201C}no\u{201D} it\u{2019}s -- then left")
        type(" so -- what", at: "left", in: page)
        #expect(page.storage.string.hasSuffix("-- then left so \u{2014} what"))
        page.controller.options = options(page) { $0.usesSmartPunctuation = false }
        type(" \"x\"", at: "what", in: page)
        #expect(page.storage.string.hasSuffix("\u{2014} what \"x\""))
    }

    @Test func smartPunctuationLeavesCodeAndRulesAlone() {
        let page = editablePage("Text\n\n```\nlet a = 1\n```")
        page.controller.options = options(page) { $0.usesSmartPunctuation = true }
        page.activate("let a")
        type(" + \"b\" -- c", at: "= 1", in: page)
        #expect(page.storage.string.contains("let a = 1 + \"b\" -- c"))
        let punctuation = SmartPunctuation(locale: Locale(identifier: "en_US"))
        #expect(punctuation.replacement(typing: "-", at: 2, in: "--") == nil)
        #expect(punctuation.replacement(typing: " ", at: 2, in: "--") == nil)
        #expect(punctuation.replacement(typing: " ", at: 6, in: "- a\n--") == nil)
        #expect(punctuation.replacement(typing: "b", at: 4, in: "a --") == SmartPunctuation.Replacement(start: 2, text: "\u{2014}b"))
        #expect(punctuation.replacement(typing: "\"", at: 0, in: "") == SmartPunctuation.Replacement(start: 0, text: "\u{201C}"))
        #expect(punctuation.replacement(typing: "\"", at: 2, in: "(a") == SmartPunctuation.Replacement(start: 2, text: "\u{201D}"))
        #expect(punctuation.replacement(typing: "'", at: 1, in: "(") == SmartPunctuation.Replacement(start: 1, text: "\u{2018}"))
        let german = SmartPunctuation(locale: Locale(identifier: "de_DE"))
        #expect(german.replacement(typing: "\"", at: 0, in: "")?.text == "\u{201E}")
    }

    @Test func spellingMarksSkipCode() {
        let page = OpenPage("Wrds here\n\n```\nlett x\n```\n\nTwo `cde` wrds")
        let text = page.storage.string as NSString
        let prose = text.range(of: "Wrds")
        let code = text.range(of: "lett")
        let inline = text.range(of: "cde")
        let later = text.range(of: "wrds")
        for range in [prose, code, inline, later] {
            page.textView.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: range)
        }
        var markedRanges: [NSRange] = []
        let contents = page.controller.page.storage
        page.layoutManager.enumerateRenderingAttributes(from: contents.documentRange.location, reverse: false) { _, attributes, range in
            if attributes[.spellingState] != nil {
                let start = contents.offset(from: contents.documentRange.location, to: range.location)
                markedRanges.append(NSRange(location: start, length: contents.offset(from: range.location, to: range.endLocation)))
            }
            return true
        }
        let marked = { (range: NSRange) in markedRanges.contains { NSIntersectionRange($0, range).length > 0 } }
        #expect(marked(prose))
        #expect(!marked(code))
        #expect(!marked(inline))
        #expect(marked(later))
    }

    @Test func turningOffWrappingKeepsCodeLinesWhole() throws {
        let source = "Before\n\n```\nshort\n\(Self.longLine)\n```\n\nAfter"
        let wrapped = OpenPage(source)
        let page = OpenPage(source)
        page.controller.options = options(page) { $0.wrapsCode = false }
        page.settleViewport()
        let code = try #require(page.fragments.first { $0.placedObject?.content is UnwrappedCode })
        let content = try #require(code.placedObject?.content as? UnwrappedCode)
        #expect(content.lines.count == 2)
        #expect(content.height(forWidth: 100) == 2 * page.theme.code.lineHeight)
        #expect(content.contentWidth > page.controller.page.columnWidth)
        let codeHeight = { (page: OpenPage) in
            page.fragments.filter { $0.decoration.map { !$0.background.isEmpty } ?? false }.map(\.layoutFragmentFrame.height).reduce(0, +)
        }
        #expect(codeHeight(page) < codeHeight(wrapped))
        #expect(page.lines.contains("After"))
    }

    @Test func aLongCodeBlockScrollsSidewaysAndThePageDoesNot() throws {
        let page = OpenPage("```\nshort\n\(Self.longLine)\n```\n\nAfter")
        page.controller.options = options(page) { $0.wrapsCode = false }
        page.settleViewport()
        let views = page.textView.wideCodeViews
        try #require(views.count == 1)
        let view = views[0]
        let canvas = try #require(view.documentView)
        #expect(canvas.frame.width > view.frame.width)
        #expect(view.hasHorizontalScroller)
        #expect(view.frame.maxX <= page.textView.textContainerOrigin.x + page.theme.layout.gutter + page.controller.page.columnWidth + 0.5)
        #expect(!page.scrollView.hasHorizontalScroller)
        #expect(page.textView.frame.width <= page.scrollView.contentSize.width)
        #expect(page.layoutManager.usageBoundsForTextContainer.width <= page.textView.textContainer!.size.width + 0.5)
        view.contentView.scroll(to: CGPoint(x: 120, y: 0))
        view.reflectScrolledClipView(view.contentView)
        #expect(page.scrollView.contentView.bounds.minX == 0)
        let content = view.content
        #expect(content.scrollOffset == 120)
        let atStart = content.sourceOffset(at: CGPoint(x: 0, y: content.lineHeight * 1.5), width: view.frame.width)
        #expect(atStart > "```\nshort\n".utf16.count + 5)
    }

    @Test func shortCodeNeedsNoSidewaysScroll() {
        let page = OpenPage("```\nshort\n```")
        page.controller.options = options(page) { $0.wrapsCode = false }
        page.settleViewport()
        #expect(page.textView.wideCodeViews.isEmpty)
        #expect(page.fragments.contains { $0.placedObject?.content is UnwrappedCode })
    }

    @Test func codeBeingEditedStillWraps() {
        let page = OpenPage("```\n\(Self.longLine)\n```\n\nAfter")
        page.controller.options = options(page) { $0.wrapsCode = false }
        page.activate("let value")
        #expect(page.fragments.allSatisfy { !($0.placedObject?.content is UnwrappedCode) })
        #expect(page.textView.wideCodeViews.isEmpty)
    }

    @Test func turningWrappingBackOnRemovesTheScrollView() {
        let page = OpenPage("```\n\(Self.longLine)\n```")
        page.controller.options = options(page) { $0.wrapsCode = false }
        page.settleViewport()
        #expect(page.textView.wideCodeViews.count == 1)
        page.controller.options = options(page) { $0.wrapsCode = true }
        page.settleViewport()
        #expect(page.textView.wideCodeViews.isEmpty)
    }

    @Test(arguments: ["plain", "lamp", "draft"]) func themePreviewsAreRealPagesInTheCurrentMode(themeID: String) throws {
        let theme = try #require(Theme.named(themeID))
        for (name, colors) in [(NSAppearance.Name.aqua, theme.colors.light), (.darkAqua, theme.colors.dark)] {
            let image = try #require(ThemePreview.image(of: theme, appearance: NSAppearance(named: name)!))
            #expect(image.size == ThemePreview.size)
            let bitmap = try #require(image.representations.first as? NSBitmapImageRep)
            #expect(bitmap.shows(colors[.page], at: CGPoint(x: 2, y: ThemePreview.size.height - 2)))
            var ink = 0
            for x in stride(from: 0, to: Int(ThemePreview.size.width), by: 4) {
                for y in stride(from: 0, to: Int(ThemePreview.size.height), by: 4)
                where !bitmap.shows(colors[.page], at: CGPoint(x: x, y: y)) { ink += 1 }
            }
            #expect(ink > 100, "\(themeID) \(name.rawValue) draws text")
        }
    }

    @Test func newDocumentWindowsUseTheSharedOptions() {
        let saved = MarkdownDocument.pageOptions
        defer { MarkdownDocument.pageOptions = saved }
        var options = PageOptions()
        options.theme = Self.lamp
        options.pageWidth = .narrow
        options.wrapsCode = false
        MarkdownDocument.pageOptions = options
        let controller = PageViewController(model: PageModel(source: "Words"), theme: .plain, baseURL: nil)
        let windowController = PageWindowController(page: controller)
        #expect(controller.options == options)
        #expect(controller.page.theme.id == "lamp")
        #expect(controller.page.wrapsCode == false)
        withExtendedLifetime(windowController) {}
    }

    @Test func sharedOptionsReachEveryOpenWindow() {
        let saved = MarkdownDocument.pageOptions
        defer { MarkdownDocument.pageOptions = saved }
        let pages = (0..<2).map { _ in PageViewController(model: PageModel(source: "```\n\(Self.longLine)\n```"), theme: .plain, baseURL: nil) }
        let windows = pages.map { PageWindowController(page: $0) }
        var options = MarkdownDocument.pageOptions
        options.theme = Self.lamp
        options.wrapsCode = false
        options.pageWidth = .wide
        options.checksSpelling = false
        MarkdownDocument.pageOptions = options
        for page in pages {
            #expect(page.options == options)
            #expect(page.page.theme.id == "lamp")
            #expect(!page.page.wrapsCode)
            #expect(!page.textView.isContinuousSpellCheckingEnabled)
            #expect(page.page.columnWidth == (Self.lamp.layout.columnWidth * PageWidth.wide.scale).rounded())
        }
        withExtendedLifetime(windows) {}
    }

    private func options(_ page: OpenPage, _ change: (inout PageOptions) -> Void) -> PageOptions {
        var options = page.controller.options
        change(&options)
        return options
    }

    private func editablePage(_ source: String) -> OpenPage {
        let page = OpenPage(source)
        page.textView.isEditable = true
        page.window.makeFirstResponder(page.textView)
        return page
    }

    private func type(_ text: String, at word: String, in page: OpenPage) {
        let range = (page.storage.string as NSString).range(of: word)
        page.textView.setSelectedRange(NSRange(location: range.location + range.length, length: 0))
        for character in text {
            page.textView.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    private func blue(in page: OpenPage) -> CGFloat {
        let image = page.capture()
        let fragment = page.fragments[0]
        let frame = fragment.objectFrame!
        let point = CGPoint(
            x: page.column.lowerBound + 40, y: page.textView.textContainerOrigin.y + fragment.layoutFragmentFrame.minY + frame.minY + 40)
        let scale = CGFloat(image.pixelsWide) / image.size.width
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        image.getPixel(&pixel, atX: Int(point.x * scale), y: Int(point.y * scale))
        return CGFloat(pixel[2])
    }
}
