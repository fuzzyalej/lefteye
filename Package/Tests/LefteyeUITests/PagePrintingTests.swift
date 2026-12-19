import AppKit
import LefteyeCore
import PDFKit
import Testing

@testable import LefteyeUI

@MainActor @Suite struct PagePrintingTests {
    private static let sample = """
        ---
        title: Annual report
        author: Ada Lovelace
        ---

        # Annual report

        Some **bold** words and a [link](https://example.com).

        - First item
        - Second item

        | Planet | Moons |
        | --- | ---: |
        | Mars | 2 |
        | Pluto | 5 |

        ```swift
        let answer = 42
        ```

        ![Blue square](square.png)


        """

    private static var longText: String {
        (1...60).map { "Paragraph \($0) is long enough to wrap onto a second line of the printed page, so it takes room." }
            .joined(separator: "\n\n")
    }

    @Test func printsTheRenderedPageWithEveryKindOfBlock() throws {
        let folder = try ImageFolder()
        try folder.write("square.png", width: 120, height: 80)
        let document = try Self.document(Self.sample + Self.longText, in: folder)
        let printed = try Self.print(document, to: folder)
        #expect(printed.pdf.pageCount > 2)
        let text = try #require(printed.pdf.string)
        for expected in ["Annual report", "Ada Lovelace", "bold words", "First item", "Pluto", "let answer = 42", "Blue square", "Paragraph 60"] {
            #expect(text.contains(expected), "missing \(expected)")
        }
        for symbol in ["**", "```", "| ---", "](", "title:"] {
            #expect(!text.contains(symbol), "shows \(symbol)")
        }
        #expect(printed.view.page.images.pictureCount > 0)
    }

    @Test func printsTheWholeOfALargeFileWhileItLoads() throws {
        let folder = try ImageFolder()
        let line = "A line of a long file that opens in parts, so printing must lay out all of it."
        let source = Array(repeating: line, count: 4_000).joined(separator: "\n\n") + "\n\nThe last line of the file."
        let document = try Self.document(source, in: folder)
        document.makeWindowControllers()
        defer { document.close() }
        #expect(document.model.isLoading)
        let printed = try Self.print(document, to: folder)
        #expect(printed.pdf.pageCount > 20)
        let last = try #require(printed.pdf.page(at: printed.pdf.pageCount - 1)?.string)
        #expect(last.contains("The last line of the file."))
    }

    @Test func printsDarkTextOnWhitePaperInADarkTheme() throws {
        let application = NSApplication.shared
        let appearance = application.appearance
        application.appearance = NSAppearance(named: .darkAqua)
        defer { application.appearance = appearance }
        let folder = try ImageFolder()
        let document = try Self.document("Plain text in a dark window.\n\n" + Self.longText, in: folder)
        document.makeWindowControllers()
        defer { document.close() }
        let page = try #require(document.windowControllers.first?.contentViewController as? PageViewController)
        page.theme = try #require(Theme.named("lamp"))
        let printed = try Self.print(document, to: folder)
        let firstPage = try #require(printed.pdf.page(at: 0))
        let image = try #require(Self.image(of: firstPage))
        #expect(Self.darkestLevel(in: image, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 90, y: 792)) == 1)
        #expect(Self.darkestLevel(in: image, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 612, y: 792)) < 0.3)
    }

    @Test func wideTablesShrinkToFitThePaper() throws {
        let folder = try ImageFolder()
        let header = (1...12).map { "Heading\($0)" }.joined(separator: " | ")
        let rule = Array(repeating: "---", count: 12).joined(separator: " | ")
        let row = (1...12).map { "Longwordnumber\($0)" }.joined(separator: " | ")
        let document = try Self.document("| \(header) |\n| \(rule) |\n| \(row) |\n", in: folder)
        let printed = try Self.print(document, to: folder)
        let text = try #require(printed.pdf.string)
        #expect(text.contains("Longwordnumber12"))
    }

    @Test func aShrunkTableKeepsItsBorderAroundTheRows() throws {
        let header = (1...12).map { "Heading\($0)" }.joined(separator: " | ")
        let rule = Array(repeating: "---", count: 12).joined(separator: " | ")
        let rows = (1...6).map { row in "| " + (1...12).map { "Longword\(row)x\($0)" }.joined(separator: " | ") + " |" }
        let source = "| \(header) |\n| \(rule) |\n" + rows.joined(separator: "\n") + "\n\nAfter the table.\n"
        let theme = try #require(Theme.named("manual"))
        let view = PagePrintView(source: source, theme: theme, images: ImageStore(folder: nil), printInfo: Self.letter())
        let placed = try #require(view.placedObjects().first)
        let table = try #require(placed.content as? TableContent)
        let layout = table.layout(forWidth: placed.frame.width)
        let outer = table.look.table.lineOuter
        let scale = (placed.frame.width - 2 * outer) / layout.contentWidth
        #expect(layout.isWide)
        #expect(scale < 1)
        #expect(placed.frame.height == (2 * outer + (layout.height - 2 * outer) * scale).rounded(.up))
        #expect(placed.frame.height < layout.height * 0.9)
    }

    @Test func aWebImageThatIsNotLoadedPrintsItsAltText() throws {
        let folder = try ImageFolder()
        let source = "![Distant moon](https://example.com/moon.png)\n\n![](https://example.com/other.png)\n\nThe end.\n"
        let document = try Self.document(source, in: folder)
        let printed = try Self.print(document, to: folder)
        let text = try #require(printed.pdf.string)
        #expect(text.contains("Distant moon"))
        #expect(text.contains("The end."))
        for hidden in ["Click to load", "example.com", "other.png", "moon.png"] {
            #expect(!text.contains(hidden), "shows \(hidden)")
        }
        let heights = printed.view.placedObjects().map(\.frame.height)
        #expect(heights.count == 2)
        #expect(heights.last ?? 0 <= 2)
    }

    @Test func anImageTallerThanThePageShrinksOntoOnePage() throws {
        let folder = try ImageFolder()
        try folder.write("tall.png", width: 200, height: 3_000)
        let source = Self.longText + "\n\n![Tall tower](tall.png)\n\nAfter the tower.\n"
        let document = try Self.document(source, in: folder)
        let printed = try Self.print(document, to: folder)
        let view = printed.view
        let image = try #require(view.placedObjects().first)
        #expect(image.frame.height <= 648)
        let bottoms = view.pageTops.dropFirst() + [view.bounds.height]
        let pages = zip(view.pageTops, bottoms)
        #expect(pages.contains { $0.0 <= image.frame.minY && image.frame.maxY <= $0.1 })
        let text = try #require(printed.pdf.string)
        #expect(text.contains("Tall tower"))
        #expect(text.contains("After the tower."))
    }

    @Test func noPageLeavesOneLineOfAParagraphAlone() throws {
        let sentence = "This sentence fills about half of a printed line on the page. "
        let source = (1...40).map { String(repeating: sentence, count: 4 + $0 % 3) + "End \($0)." }.joined(separator: "\n\n")
        let view = PagePrintView(source: source, theme: .plain, images: ImageStore(folder: nil), printInfo: Self.letter())
        let paragraphs = view.paragraphLineTops().filter { $0.count >= 3 }
        #expect(paragraphs.count == 40)
        let lonely = Set(paragraphs.flatMap { [$0[1], $0[$0.count - 1]] })
        #expect(view.pageTops.count > 3)
        #expect(lonely.isDisjoint(with: view.pageTops))
        let naive = PagePrintView.splitPages(height: view.bounds.height, pageHeight: 648, breaks: paragraphs.flatMap { $0 })
        #expect(!lonely.isDisjoint(with: naive))
    }

    @Test func pagesFallBackToAnyLineBeforeCutting() {
        let tops = PagePrintView.splitPages(height: 250, pageHeight: 100, breaks: [0, 30], fallbacks: [0, 30, 50, 90, 150, 190])
        #expect(tops == [0, 30, 90, 190])
    }

    @Test func everyThemeUsesItsNarrowMarginOnPaper() throws {
        for id in ["plain", "lamp", "manual"] {
            let theme = try #require(Theme.named(id))
            let view = PagePrintView(source: "Text", theme: theme, images: ImageStore(folder: nil), printInfo: Self.letter())
            #expect(view.page.columnWidth == 468 - 2 * theme.layout.narrowMargin, "\(id)")
        }
    }

    @Test func thePrintPanelOffersPaperSettings() throws {
        let document = MarkdownDocument()
        try document.read(from: Data("# Hi".utf8), ofType: MarkdownDocument.markdownType)
        let operation = try document.printOperation(withSettings: [:])
        #expect(operation.printPanel.options.contains([.showsPaperSize, .showsOrientation, .showsScaling]))
        #expect(!operation.printInfo.isVerticallyCentered)
        #expect(operation.view is PagePrintView)
    }

    @Test func pagesBreakAtTheLastAllowedPlaceThatFits() {
        let tops = PagePrintView.splitPages(height: 250, pageHeight: 100, breaks: [0, 30, 60, 95, 130, 190, 220])
        #expect(tops == [0, 95, 190])
    }

    @Test func pagesCutAtThePageHeightWithoutAnAllowedBreak() {
        #expect(PagePrintView.splitPages(height: 250, pageHeight: 100, breaks: [0]) == [0, 100, 200])
        #expect(PagePrintView.splitPages(height: 80, pageHeight: 100, breaks: []) == [0])
    }

    @Test func aHeadingStaysWithTheTextBelowIt() throws {
        let info = Self.letter()
        let filler = (1...30).map { "Line \($0) of filler text." }.joined(separator: "\n\n")
        let source = filler + "\n\n# Kept heading\n\nThe text that belongs to the heading.\n\n" + filler
        let view = PagePrintView(source: source, theme: .plain, images: ImageStore(folder: nil), printInfo: info)
        let headingTop = try #require(view.top(ofBlockStarting: "Kept heading"))
        let textTop = try #require(view.top(ofBlockStarting: "The text that belongs"))
        let breaks = view.allowedBreaks().preferred
        #expect(breaks.contains(headingTop))
        #expect(!breaks.contains(textTop))
        #expect(!view.pageTops.contains(textTop))
    }

    private static func letter() -> NSPrintInfo {
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        info.topMargin = 72
        info.bottomMargin = 72
        info.leftMargin = 72
        info.rightMargin = 72
        info.scalingFactor = 1
        return info
    }

    private static func document(_ source: String, in folder: ImageFolder) throws -> MarkdownDocument {
        let file = folder.url.appendingPathComponent("page.md")
        try Data(source.utf8).write(to: file)
        let document = try MarkdownDocument(contentsOf: file, ofType: MarkdownDocument.markdownType)
        document.printInfo = letter()
        return document
    }

    private static func print(_ document: MarkdownDocument, to folder: ImageFolder) throws -> (pdf: PDFDocument, view: PagePrintView) {
        let url = folder.url.appendingPathComponent("printed-\(UUID().uuidString).pdf")
        let operation = try document.printOperation(withSettings: [.jobSavingURL: url])
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.printInfo.jobDisposition = .save
        #expect(operation.run())
        let view = try #require(operation.view as? PagePrintView)
        return (try #require(PDFDocument(url: url)), view)
    }

    private static func image(of page: PDFPage) -> NSBitmapImageRep? {
        let bounds = page.bounds(for: .mediaBox)
        guard
            let image = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(bounds.width), pixelsHigh: Int(bounds.height), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB),
            let context = NSGraphicsContext(bitmapImageRep: image)?.cgContext
        else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: bounds.size))
        page.draw(with: .mediaBox, to: context)
        image.size = bounds.size
        return image
    }

    private static func darkestLevel(in image: NSBitmapImageRep, from start: CGPoint, to end: CGPoint) -> CGFloat {
        var darkest: CGFloat = 1
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        for y in stride(from: Int(start.y), to: min(Int(end.y), image.pixelsHigh), by: 2) {
            for x in stride(from: Int(start.x), to: min(Int(end.x), image.pixelsWide), by: 2) {
                image.getPixel(&pixel, atX: x, y: y)
                darkest = min(darkest, CGFloat(max(pixel[0], pixel[1], pixel[2])) / 255)
            }
        }
        return darkest
    }
}

extension PagePrintView {
    fileprivate func placedObjects() -> [(content: any BlockContent, frame: CGRect)] {
        var found: [(any BlockContent, CGRect)] = []
        page.storage.textLayoutManagers.first?.enumerateTextLayoutFragments(from: page.storage.documentRange.location) { fragment in
            if let block = fragment as? BlockFragment, let (content, frame) = block.placedObject {
                found.append((content, frame.offsetBy(dx: 0, dy: fragment.layoutFragmentFrame.minY)))
            }
            return true
        }
        return found
    }

    fileprivate func paragraphLineTops() -> [[CGFloat]] {
        var found: [[CGFloat]] = []
        page.storage.textLayoutManagers.first?.enumerateTextLayoutFragments(from: page.storage.documentRange.location) { fragment in
            let top = fragment.layoutFragmentFrame.minY
            found.append(fragment.textLineFragments.map { top + $0.typographicBounds.minY })
            return true
        }
        return found
    }

    fileprivate func top(ofBlockStarting prefix: String) -> CGFloat? {
        guard let text = page.storage.textStorage?.string as NSString?, let layoutManager = page.storage.textLayoutManagers.first else { return nil }
        let found = text.range(of: prefix)
        guard found.location != NSNotFound,
            let location = page.storage.location(page.storage.documentRange.location, offsetBy: found.location)
        else { return nil }
        return layoutManager.textLayoutFragment(for: location)?.layoutFragmentFrame.minY
    }
}
