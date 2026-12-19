import AppKit
import LefteyeCore
import PDFKit
import Testing

@testable import LefteyeUI

@MainActor @Suite struct PagePreviewTests {
    private static let sample = """
        ---
        title: Annual report
        ---

        # Annual report

        Some **bold** words and a [link](https://example.com).

        - First item
        - [x] Done item

        | Planet | Moons |
        | --- | ---: |
        | Mars | 2 |

        ```swift
        let answer = 42
        ```

        ![Blue square](square.png)

        ![Distant moon](https://example.com/moon.png)

        Inline <img src="https://example.com/star.png" alt="Far star"> picture.

        The end.

        """

    @Test func drawsTheTypesetPageOfAFile() throws {
        let folder = try ImageFolder()
        let file = try Self.write(Self.sample, in: folder)
        let preview = try PagePreviewView(contentsOf: file, theme: .plain)
        preview.frame = NSRect(origin: .zero, size: preview.standardSize)
        preview.layoutSubtreeIfNeeded()
        #expect(!preview.text.isShortened)
        #expect(preview.pageHeight > preview.standardSize.height / 2)
        let text = try #require(Self.pdfText(of: preview))
        for expected in ["Annual report", "bold words", "First item", "Mars", "let answer = 42", "The end."] {
            #expect(text.contains(expected), "missing \(expected)")
        }
        for symbol in ["**", "```", "| ---", "](", "title:"] {
            #expect(!text.contains(symbol), "shows \(symbol)")
        }
        let image = try #require(preview.image(appearance: Self.light))
        #expect(image.pixelsWide > 0)
        #expect(Self.hasInk(image, unlike: Theme.plain.colors.light[.page]))
    }

    @Test func followsLightAndDarkMode() throws {
        let preview = PagePreviewView(text: PreviewText(source: "# Title\n\nSome words.\n"), theme: .plain)
        preview.frame = NSRect(origin: .zero, size: preview.standardSize)
        preview.layoutSubtreeIfNeeded()
        let corner = CGPoint(x: 2, y: 2)
        let light = try #require(preview.image(appearance: Self.light))
        let dark = try #require(preview.image(appearance: Self.dark))
        #expect(light.shows(Theme.plain.colors.light[.page], at: corner))
        #expect(dark.shows(Theme.plain.colors.dark[.page], at: corner))
    }

    @Test func usesTheGivenTheme() throws {
        let lamp = try #require(Theme.named("lamp"))
        let preview = PagePreviewView(text: PreviewText(source: "Some words.\n"), theme: lamp)
        preview.frame = NSRect(origin: .zero, size: preview.standardSize)
        preview.layoutSubtreeIfNeeded()
        let image = try #require(preview.image(appearance: Self.light))
        #expect(image.shows(lamp.colors.light[.page], at: CGPoint(x: 2, y: 2)))
    }

    @Test func neverLoadsWebImages() async throws {
        let loader = RecordingImageLoader([:])
        let images = ImageStore(folder: nil, loader: loader)
        let preview = PagePreviewView(text: PreviewText(source: Self.sample), theme: .plain, images: images)
        preview.frame = NSRect(origin: .zero, size: preview.standardSize)
        preview.layoutSubtreeIfNeeded()
        _ = preview.image(appearance: Self.light)
        await images.settle()
        #expect(loader.requests.isEmpty)
        let text = try #require(Self.pdfText(of: preview))
        #expect(text.contains("Distant moon"))
        #expect(text.contains("Far star"))
        for hidden in ["Click to load", "Loading", "moon.png"] {
            #expect(!text.contains(hidden), "shows \(hidden)")
        }
        let standard = PagePreviewView(text: PreviewText(source: Self.sample), theme: .plain)
        #expect(standard.pageView.page.images.loader is OfflineImageLoader)
        #expect(!standard.pageView.page.images.loadsWebImages)
    }

    @Test func localImagesShowTheirAltText() throws {
        let folder = try ImageFolder()
        try folder.write("square.png", width: 120, height: 80)
        let file = try Self.write(Self.sample, in: folder)
        let preview = try PagePreviewView(contentsOf: file, theme: .plain)
        preview.frame = NSRect(origin: .zero, size: preview.standardSize)
        preview.layoutSubtreeIfNeeded()
        _ = preview.image(appearance: Self.light)
        let text = try #require(Self.pdfText(of: preview))
        #expect(text.contains("Blue square"))
        #expect(preview.pageView.page.images.pictureCount == 0)
    }

    @Test func aLargeFilePreviewsItsStartQuickly() throws {
        let folder = try ImageFolder()
        let paragraph = "A paragraph of a very large file, with **bold** words and a [link](https://example.com) in it."
        let source = (1...60_000).map { "## Part \($0)\n\n\(paragraph)\n\n| A | B |\n| --- | --- |\n| \($0) | x |" }.joined(separator: "\n\n")
        let file = try Self.write(source, in: folder)
        #expect(source.utf8.count > 5_000_000)
        let clock = ContinuousClock()
        var preview: PagePreviewView?
        let elapsed = try clock.measure {
            let view = try PagePreviewView(contentsOf: file, theme: .plain)
            view.frame = NSRect(origin: .zero, size: view.standardSize)
            view.layoutSubtreeIfNeeded()
            _ = view.image(appearance: Self.light, pixelsPerPoint: 1)
            preview = view
        }
        let shown = try #require(preview)
        #expect(shown.text.isShortened)
        #expect(shown.text.source.utf16.count <= PreviewText.longestText + PreviewText.shortenedNote.utf16.count)
        #expect(shown.text.source.hasSuffix(PreviewText.shortenedNote))
        #expect(elapsed < Self.largeFileBudget, "took \(elapsed)")
    }

    @Test func aShortenedPreviewEndsAtABlockAndSaysSo() {
        let paragraph = String(repeating: "word ", count: 40)
        let source = (1...500).map { "Paragraph \($0) \(paragraph)" }.joined(separator: "\n\n")
        let text = PreviewText(source: source, longest: 4_000)
        #expect(text.isShortened)
        let body = text.source.dropLast(PreviewText.shortenedNote.count)
        #expect(body.hasSuffix("\n\n"))
        #expect(body.utf16.count >= 2_000)
        #expect(body.utf16.count <= 4_000)
        #expect(PreviewText(source: "Short.\n", longest: 4_000) == PreviewText(source: "Short.\n", isShortened: false))
    }

    @Test func aShortenedListKeepsMostOfTheList() {
        let source = "# Title\n\nIntro.\n\n" + (1...2_000).map { "- Item \($0)" }.joined(separator: "\n")
        let text = PreviewText(source: source, longest: 4_000)
        #expect(text.source.utf16.count > 3_000)
    }

    @Test func aShortenedCodeBlockIsClosedBeforeTheNote() {
        let source = "```\n" + (1...2_000).map { "line \($0)" }.joined(separator: "\n") + "\n```\n"
        let text = PreviewText(source: source, longest: 4_000)
        let blocks = PageModel(source: text.source).blocks
        #expect(blocks.count > 1)
        #expect(blocks.first.map { if case .code = $0.block.kind { true } else { false } } == true)
        #expect(blocks.last.map { if case .paragraph = $0.block.kind { true } else { false } } == true)
    }

    @Test func aCutFileEndsOnAWholeCharacter() {
        let utf8 = Data("ab\ncdé".utf8)
        #expect(PreviewText.head(of: utf8, longest: utf8.count - 1) == Data("ab\n".utf8))
        let line = Data("abé".utf8)
        #expect(PreviewText.head(of: line, longest: line.count - 1) == Data("ab".utf8))
        let emoji: [UInt8] = [0xFF, 0xFE, 0x61, 0x00, 0x3D, 0xD8, 0x00, 0xDE]
        #expect(PreviewText.head(of: Data(emoji), longest: emoji.count - 1) == Data(emoji.prefix(4)))
        #expect(PreviewText.head(of: Data(emoji), longest: emoji.count) == Data(emoji))
    }

    private static let largeFileBudget = Duration.seconds(2)
    private static let light = NSAppearance(named: .aqua)!
    private static let dark = NSAppearance(named: .darkAqua)!

    private static func write(_ source: String, in folder: ImageFolder) throws -> URL {
        let file = folder.url.appendingPathComponent("preview.md")
        try Data(source.utf8).write(to: file)
        return file
    }

    private static func pdfText(of preview: PagePreviewView) -> String? {
        let view = preview.pageView
        return PDFDocument(data: view.dataWithPDF(inside: view.bounds))?.string
    }

    private static func hasInk(_ image: NSBitmapImageRep, unlike page: ThemeColor) -> Bool {
        let size = image.size
        for y in stride(from: 0, to: size.height, by: 4) {
            for x in stride(from: 0, to: size.width, by: 4) where !image.shows(page, at: CGPoint(x: x, y: y)) { return true }
        }
        return false
    }
}
