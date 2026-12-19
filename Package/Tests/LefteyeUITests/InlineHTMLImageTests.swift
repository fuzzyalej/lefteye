import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct InlineHTMLImageTests {
    private static let web = "https://x.example/badge.png"

    private func image(at location: Int, in storage: NSTextStorage) -> InlineImage? {
        storage.attribute(.attachment, at: location, effectiveRange: nil) as? InlineImage
    }

    @Test func anImageTagInAParagraphIsDrawnInTheLine() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: 80, height: 40)
        let page = OpenPage("Text <img src=\"a.png\" alt=\"Logo\" width=\"40\"> more\n\nafter", folder: folder.url)
        #expect(page.storage.string == "Text \u{FFFC} more\nafter")
        let attachment = try #require(image(at: 5, in: page.storage))
        #expect(attachment.key.source == "a.png")
        #expect(attachment.key.alt == "Logo")
        #expect(attachment.key.size == HTMLImage(source: "a.png", alt: "Logo", width: .points(40), height: nil))
        #expect(!attachment.key.isAlone)
        let fragment = page.fragments[0]
        let drawn = fragment.lines(of: try #require(fragment.decoration)).flatMap(\.images)
        #expect(drawn.map(\.frame.size) == [CGSize(width: 40, height: 20)])
    }

    @Test func widthAndHeightSetTheSizeLikeABlockTag() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: 100, height: 50)
        let page = OpenPage(
            "a <img src=a.png height=10> b <img src=a.png width=30 height=12> c <img src=a.png> d", folder: folder.url)
        let fragment = page.fragments[0]
        let drawn = fragment.lines(of: try #require(fragment.decoration)).flatMap(\.images)
        let tallest = page.theme.body.lineHeight * page.theme.image.inlineHeightShare
        let natural = CGSize(width: 100, height: 50)
        let shrunk = natural.height > tallest ? CGSize(width: natural.width * tallest / natural.height, height: tallest) : natural
        #expect(drawn.map(\.frame.size) == [CGSize(width: 20, height: 10), CGSize(width: 30, height: 12), shrunk])
    }

    @Test func anActiveBlockShowsTheTag() {
        let page = EditingPage("Text <img src=\"a.png\" alt=\"Logo\"> more\n\nafter")
        defer { page.finish() }
        page.caret(atSource: 2)
        #expect(page.storage.string.hasPrefix("Text <img src=\"a.png\" alt=\"Logo\"> more"))
        #expect(!page.storage.string.contains("\u{FFFC}"))
        page.expectInStep()
    }

    @Test func otherInlineHTMLKeepsItsLook() {
        let page = OpenPage("a <b>c</b><br>d <kbd>e</kbd>")
        #expect(page.storage.string == "a <b>c</b>\u{2028}d <kbd>e</kbd>")
        #expect(!page.storage.string.contains("\u{FFFC}"))
    }

    @Test func aSelectionAcrossTheImageDeletesTheWholeTag() {
        let page = EditingPage("first\n\nab <img src=\"x.png\" alt=\"y\"> cd")
        defer { page.finish() }
        let image = page.location(of: "\u{FFFC}")
        page.textView.setSelectedRange(NSRange(location: image - 1, length: 3))
        page.textView.copy(nil)
        #expect(page.pasteboard.string(forType: .string) == " <img src=\"x.png\" alt=\"y\"> ")
        page.textView.deleteBackward(nil)
        #expect(page.source == "first\n\nabcd")
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == "first\n\nab <img src=\"x.png\" alt=\"y\"> cd")
        page.expectInStep("undone")
    }

    @Test func typingOverTheImageReplacesTheTag() {
        let page = EditingPage("first\n\nab <img src=\"x.png\"> cd")
        defer { page.finish() }
        page.textView.setSelectedRange(NSRange(location: page.location(of: "\u{FFFC}"), length: 1))
        page.type("Z")
        #expect(page.source == "first\n\nab Z cd")
        page.expectInStep()
    }

    @Test func aSelectionFromTheBlockAboveKeepsTheTagAfterIt() {
        let page = EditingPage("first\n\nab <img src=\"x.png\"> cd")
        defer { page.finish() }
        let start = page.location(of: "rst")
        page.textView.setSelectedRange(NSRange(location: start, length: page.location(of: "\u{FFFC}") - start))
        page.textView.deleteBackward(nil)
        #expect(page.source == "fi<img src=\"x.png\"> cd")
        page.expectInStep()
    }

    @Test func aWebImageWaitsForAClick() async throws {
        let loader = RecordingImageLoader([Self.web: try ImageFolder.image(width: 40, height: 20)])
        let page = OpenPage("Look <img src=\"\(Self.web)\" alt=\"Badge\"> here", loader: loader)
        _ = page.capture()
        page.controller.makeTextBigger(nil)
        page.controller.makeTextStandardSize(nil)
        page.textView.selectAll(nil)
        _ = page.capture()
        await page.images.settle()
        #expect(loader.requests == [])
        #expect(page.images.state(of: Self.web).isClickable)
        let location = (page.storage.string as NSString).range(of: "\u{FFFC}").location
        let frame = try #require(page.textView.segmentFrame(NSRange(location: location, length: 1)))
        let point = CGPoint(x: frame.midX, y: frame.midY)
        #expect(page.textView.imageClick(at: point) != nil)
        page.textView.mouseDown(with: NSEvent.mouseEvent(
            with: .leftMouseDown, location: page.textView.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        await page.images.settle()
        #expect(loader.requests == [Self.web])
        #expect(page.images.state(of: Self.web).isReady)
        #expect(page.model.activeIndex == nil)
    }

    @Test func aWebImageLoadsWhenTheSettingAllowsIt() async throws {
        let loader = RecordingImageLoader([Self.web: try ImageFolder.image(width: 40, height: 20)])
        let page = OpenPage("Look <img src=\"\(Self.web)\"> here", loader: loader)
        _ = page.capture()
        await page.images.settle()
        #expect(loader.requests == [])
        var options = page.controller.options
        options.loadsWebImages = true
        page.controller.options = options
        await page.images.settle()
        #expect(loader.requests == [Self.web])
    }

    @Test func voiceOverReadsTheAltText() async throws {
        let loader = RecordingImageLoader([:])
        let reader = VoiceOver("Look <img src=\"\(Self.web)\" alt=\"a badge\"> here.\n\nAnd <img src=\"\(Self.web)\"> again.\n", loader: loader)
        defer { reader.finish() }
        let images = reader.children(role: .image)
        try #require(images.count == 2)
        #expect(images.map { reader.label($0) } == ["a badge, not loaded, from x.example", "Image, not loaded, from x.example"])
        #expect(reader.attributes(of: "\u{FFFC} here")[.accessibilityAttachment] as? ImageElement === images[0] as? ImageElement)
        #expect(loader.requests.isEmpty)
        reader.press(images[0])
        await reader.open.images.settle()
        #expect(loader.requests == [Self.web])
        #expect(reader.open.model.activeIndex == nil)
    }
}
