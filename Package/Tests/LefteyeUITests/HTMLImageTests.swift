import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct HTMLImageTests {
    private static func image(_ source: String, _ alt: String = "", width: HTMLLength? = nil, height: HTMLLength? = nil) -> HTMLImage {
        HTMLImage(source: source, alt: alt, width: width, height: height)
    }

    @Test func imagesAreReadFromHTML() {
        #expect(HTMLImages("<img src=\"logo.png\" alt=\"Logo\" width=\"120\">") == .single(Self.image("logo.png", "Logo", width: .points(120))))
        #expect(HTMLImages("<a href=\"x\"><img src='a.png' height=40px /></a>") == .single(Self.image("a.png", height: .points(40))))
        #expect(HTMLImages("<img src=a&amp;b.png width=50%>") == .single(Self.image("a&b.png", width: .share(0.5))))
        let centered = """
            <p align="center">
              <!-- logo -->
              <img src="logo.png" width="200"><br>
              <a href="b"><img src="b.svg" alt="Build"></a>&nbsp;<img src="c.svg">
            </p>
            """
        #expect(
            HTMLImages(centered)
                == .lines([[Self.image("logo.png", width: .points(200))], [Self.image("b.svg", "Build"), Self.image("c.svg")]], isCentered: true))
        #expect(HTMLImages("<DIV ALIGN=CENTER><img src=x></DIV>") == .lines([[Self.image("x")]], isCentered: true))
        #expect(HTMLImages("<img src=a> <img src=b>") == .lines([[Self.image("a"), Self.image("b")]], isCentered: false))
    }

    @Test(arguments: [
        "<p><img src=x></p>", "<p align=\"left\"><img src=x></p>", "<img src=\"\">", "<img alt=x>", "<p align=center>text <img src=x></p>",
        "<h1 align=center><img src=x></h1>", "<img src=a><table></table>", "<p align=center><img src=a>", "<a><a><img src=a></a></a>",
        "<p align=center></p>", "<details><img src=a></details>", "<img src=a></p>", "<p align=center><img src=a></p>after", "<br>",
        "<img src=a", "<!-- only a comment -->", "<!--", "<!-->", "<!--->", "<!-- a", "<!--x", "<!--\n", "<!-- ", "<!--ab",
    ])
    func otherHTMLStaysCode(html: String) {
        #expect(HTMLImages(html) == nil)
    }

    @Test(arguments: ["text\n\n<!--", "text\n\n<!--\n", "<!-->", "<!--->", "<!-- a", "<!--x", "a\n\n<!--ab", "<p align=center><!--"])
    func aShortCommentOpenerOpensAsCode(source: String) {
        let page = OpenPage(source)
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        #expect(page.fragments.allSatisfy { $0.placedObject == nil })
    }

    @Test func theFirstOfARepeatedAttributeWinsAndNumericEntitiesAreRead() {
        #expect(HTMLImages("<img src=\"a.png\" src=\"https://x.y/b.png\">") == .single(Self.image("a.png")))
        #expect(HTMLImages("<img src=a.png alt=one ALT=two width=10 width=20>") == .single(Self.image("a.png", "one", width: .points(10))))
        #expect(HTMLImages("<img src=\"a&#47;b.png\" alt=\"&#x41;&#X42;&#0067;\">") == .single(Self.image("a/b.png", "ABC")))
        #expect(HTMLImages("<img src=\"&#x1F600;.png\" alt=\"&#xD800;&#0;&#x110000;&#99999999999;\">") == .single(Self.image("😀.png", "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}")))
        #expect(HTMLImages("<img src=\"a&#;b&#x;c&#12&amp;.png\">") == .single(Self.image("a&#;b&#x;c&#12&.png")))
    }

    @Test func htmlSizesStayInASaneRange() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: 100, height: 50)
        let huge = "1" + String(repeating: "0", count: 400)
        let tags = [
            "<img src=\"a.png\" width=\"1\" height=\"99999999999\">", "<img src=\"a.png\" height=\"\(huge)\">",
            "<img src=\"a.png\" width=\"\(huge)\" height=\"\(huge)\">", "<img src=\"a.png\" width=\"100000000%\" height=\"10\">",
            "<img src=\"a.png\" width=\"0.0001\" height=\"0.0001\">", "<p align=center><img src=a.png height=99999999999></p>",
            "<p align=center><img src=a.png width=\"\(huge)%\"></p>",
        ]
        for tag in tags {
            let page = OpenPage(tag + "\n\nafter", folder: folder.url)
            let (content, _) = try #require(page.fragments[0].placedObject, "\(tag)")
            let height = content.height(forWidth: Self.column)
            #expect(height.isFinite && height <= 10 * Self.column, "\(tag)")
            if let image = content as? ImageContent {
                let frame = try #require(image.pictureFrame(forWidth: Self.column))
                #expect(frame.width >= 1 && frame.width <= Self.column && frame.height >= 1 && frame.height <= 10 * Self.column, "\(tag)")
            }
            #expect(page.fragments[0].layoutFragmentFrame.height <= 10 * Self.column + page.theme.body.lineHeight, "\(tag)")
        }
        let plain = OpenPage("<img src=\"a.png\" width=\"300\" height=\"900\">", folder: folder.url)
        let image = try #require(plain.fragments[0].placedObject?.content as? ImageContent)
        #expect(image.pictureFrame(forWidth: Self.column)?.size == CGSize(width: 300, height: 900))
    }

    @Test func distortedSizesDecodeWithinAMemoryBudget() async throws {
        let watchdog = Watchdog(seconds: 300, "decoding distorted SVG sizes")
        defer { watchdog.stop() }
        let folder = try ImageFolder()
        defer { folder.remove() }
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\"><circle cx=\"50\" cy=\"50\" r=\"50\" fill=\"#3380E6\"/></svg>"
        try Data(svg.utf8).write(to: folder.url.appendingPathComponent("a.svg"))
        let tags = [
            "<img src=\"a.svg\" width=\"10\" height=\"8000\">", "<img src=\"a.svg\" width=\"2\" height=\"30000\">",
            "<img src=\"a.svg\" width=\"100%\" height=\"20000\">",
        ]
        let page = OpenPage(tags.joined(separator: "\n\n"), folder: folder.url)
        let images = page.fragments.compactMap { $0.placedObject?.content as? ImageContent }
        try #require(images.count == 3)
        let start = Footprint.read()
        for image in images {
            let frame = try #require(image.pictureFrame(forWidth: Self.column))
            _ = page.images.picture(for: "a.svg", size: frame.size, scale: 2)
            await page.images.settle()
            let picture = try #require(page.images.picture(for: "a.svg", size: frame.size, scale: 2))
            #expect(picture.image.bytesPerRow * picture.image.height <= Self.mostPictureBytes)
        }
        let end = Footprint.read()
        #expect(end.peak <= max(start.peak, start.current + Self.memoryBudget), "peak \(end.peak >> 20) MB, start \(start.current >> 20) MB")
    }

    @Test func aCenteredParagraphOfImagesIsDrawnInCenteredLines() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("logo.png", width: 300, height: 100)
        try folder.write("badge.png", width: 90, height: 20)
        let html = "<p align=\"center\">\n  <img src=\"logo.png\" alt=\"Logo\"><br>\n  <a href=\"x\"><img src=\"badge.png\"></a>\n  <img src=\"badge.png\" width=\"45\">\n</p>"
        let page = OpenPage("before\n\n\(html)\n\nafter", folder: folder.url)
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        let fragment = try #require(page.fragments.first { $0.placedObject?.content is HTMLLinesContent })
        let (content, frame) = try #require(fragment.placedObject)
        let lines = try #require(content as? HTMLLinesContent)
        #expect(frame.height == 100 + page.theme.body.lineHeight)
        #expect(lines.lines.map(\.count) == [1, 2])
        let blockFragments = page.fragments.filter { page.location(of: $0) >= page.location(of: fragment) }.prefix(5)
        let total = blockFragments.reduce(0) { $0 + $1.layoutFragmentFrame.height }
        #expect(abs(total - (frame.height + fragment.topMargin)) < 0.5)
        let after = page.frame(of: "after")
        #expect(after.minY >= page.textView.textContainerOrigin.y + fragment.layoutFragmentFrame.minY + frame.maxY)
        let image = page.capture()
        let logoLeft = page.column.lowerBound + (page.controller.page.columnWidth - 300) / 2
        let top = page.textView.textContainerOrigin.y + fragment.layoutFragmentFrame.minY + frame.minY
        let blue = try JSONDecoder().decode([ThemeColor].self, from: Data("[\"#3380E6\"]".utf8))[0]
        await_(page)
        #expect(page.capture().shows(blue, at: CGPoint(x: logoLeft + 150, y: top + 50)) || image.shows(blue, at: CGPoint(x: logoLeft + 150, y: top + 50)))
        #expect(!page.capture().shows(blue, at: CGPoint(x: logoLeft - 10, y: top + 50)))
    }

    @Test func aSingleImageTagIsABlockImageWithItsSize() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("logo.png", width: 50, height: 25)
        let page = OpenPage("<img src=\"logo.png\" alt=\"Logo\" width=\"200\">\n\nafter", folder: folder.url)
        let image = try #require(page.fragments[0].placedObject?.content as? ImageContent)
        #expect(image.pictureFrame(forWidth: Self.column)?.size == CGSize(width: 200, height: 100))
        #expect(image.caption.text.string == "Logo")
        let huge = OpenPage("<img src=\"logo.png\" width=\"5000\">", folder: folder.url)
        let big = try #require(huge.fragments[0].placedObject?.content as? ImageContent)
        #expect(big.pictureFrame(forWidth: Self.column)?.width == Self.column)
    }

    @Test func otherHTMLIsStillACodeBlock() {
        let page = OpenPage("<details>\n<summary>More</summary>\n<img src=\"a.png\">\n</details>")
        #expect(page.fragments.allSatisfy { $0.placedObject == nil })
        #expect(page.lines.contains { $0.contains("<summary>More</summary>") })
    }

    @Test func remoteBadgesInHTMLLoadOnClick() async throws {
        let badge = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"90\" height=\"20\"/>".utf8)
        let sources = ["https://a.b/1.svg", "https://a.b/2.svg"]
        let loader = RecordingImageLoader(Dictionary(uniqueKeysWithValues: sources.map { ($0, badge) }))
        let page = OpenPage("<p align=\"center\"><img src=\"\(sources[0])\"> <img src=\"\(sources[1])\"></p>", loader: loader)
        _ = page.capture()
        #expect(loader.requests.isEmpty)
        let fragment = page.fragments[0]
        let (content, frame) = try #require(fragment.placedObject)
        let origin = page.textView.textContainerOrigin
        var clicked = false
        for x in stride(from: frame.minX, to: frame.maxX, by: 4) where !clicked {
            let point = CGPoint(x: origin.x + fragment.layoutFragmentFrame.minX + x, y: origin.y + fragment.layoutFragmentFrame.minY + frame.midY)
            if page.textView.imageClick(at: point) == .all {
                page.images.load(page.controller.page.imageSources)
                clicked = true
            }
        }
        _ = content
        #expect(clicked)
        await page.images.settle()
        #expect(Set(loader.requests) == Set(sources))
    }

    @Test func aResizedWindowResizesTheBlock() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("wide.png", width: 1000, height: 500)
        let page = OpenPage("<p align=\"center\"><img src=\"wide.png\"></p>\n\nafter", folder: folder.url)
        let before = page.frame(of: "after").minY
        page.window.setContentSize(NSSize(width: 500, height: 900))
        page.layOut()
        let after = page.frame(of: "after").minY
        let column = page.controller.page.columnWidth
        #expect(abs((before - after) - (680 - column) / 2) < 1.5)
    }

    @Test func aCenteredRowOfLongScreenshotsSettles() async throws {
        let watchdog = Watchdog(seconds: 300, "redrawing a centered row of long screenshots")
        defer { watchdog.stop() }
        let folder = try ImageFolder()
        defer { folder.remove() }
        let png = try ImageFolder.image(width: 1400, height: 20000)
        for index in 0..<3 { try png.write(to: folder.url.appendingPathComponent("l\(index).png")) }
        let html = "<p align=\"center\"><img src=\"l0.png\"><br>\n<img src=\"l1.png\"><br>\n<img src=\"l2.png\"></p>"
        let page = OpenPage(html, folder: folder.url)
        #expect(await page.redrawsUntilQuiet(rounds: 12))
    }

    private static let column = Theme.plain.layout.columnWidth
    private static let mostPictureBytes = 4 * 40_000_000
    private static let memoryBudget: UInt64 = 2 * 1024 * 1024 * 1024

    private func await_(_ page: OpenPage) {
        let deadline = Date().addingTimeInterval(5)
        while page.images.isBusy, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        _ = page.capture()
        while page.images.isBusy, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
