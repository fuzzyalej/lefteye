import AppKit
import LefteyeCore
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import LefteyeUI

@MainActor @Suite struct ImageTests {
    private static let column = Theme.plain.layout.columnWidth
    private static let badge = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"90\" height=\"20\"><rect width=\"90\" height=\"20\" fill=\"#ff0000\"/></svg>"

    @Test(arguments: [(2000, 1000, 680, 340), (300, 100, 300, 100)])
    func imagesShrinkToTheColumnButNeverGrow(width: Int, height: Int, shownWidth: CGFloat, shownHeight: CGFloat) throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: width, height: height)
        let page = OpenPage("![alt](a.png)\n\nend", folder: folder.url)
        let image = try #require(page.fragments[0].placedObject?.content as? ImageContent)
        #expect(image.pictureFrame(forWidth: Self.column)?.size == CGSize(width: shownWidth, height: shownHeight))
        let caption = page.theme.image.altGap + page.theme.image.altLineHeight
        #expect(page.fragments[0].layoutFragmentFrame.height == shownHeight + caption)
    }

    @Test func fileNameDensityAndOrientationSetTheNaturalSize() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a@2x.png", width: 200, height: 100)
        try folder.write("screenshot.png", width: 200, height: 100, pointsPerInch: 144)
        try folder.write("print.png", width: 200, height: 100, pointsPerInch: 300)
        try folder.write("turned.jpg", width: 200, height: 100, orientation: 6)
        let store = ImageStore(folder: folder.url, loader: NoLoader())
        #expect(store.size(of: "a@2x.png") == CGSize(width: 100, height: 50))
        #expect(store.size(of: "screenshot.png") == CGSize(width: 100, height: 50))
        #expect(store.size(of: "print.png") == CGSize(width: 200, height: 100))
        #expect(store.size(of: "turned.jpg") == CGSize(width: 100, height: 200))
    }

    @Test func pathsResolveRelativeToTheFile() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("sub dir/my photo.png", width: 10, height: 10)
        try folder.write("100%.png", width: 10, height: 10)
        let absolute = folder.url.appendingPathComponent("sub dir/my photo.png")
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent("linked").path, withDestinationPath: "/net/host.example")
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent("alias.png").path, withDestinationPath: "sub dir/my photo.png")
        let store = ImageStore(folder: folder.url.appendingPathComponent("sub dir"), loader: NoLoader())
        for source in ["my%20photo.png", "my photo.png", "./my%20photo.png", "../100%.png", "../100%25.png", "my%20photo.png?raw=true", absolute.path, absolute.absoluteString, "../alias.png"] {
            #expect(store.size(of: source) != nil, "\(source)")
        }
        for source in [
            "nope.png", "", "..", "/dev/zero", "ftp://a.b/c.png", "javascript:1", "file:///nope.png", "/net/host.example/x.png",
            "/Network/Servers/host/x.png", "file:///net/host.example/x.png", "../linked/x.png",
        ] {
            #expect(store.state(of: source) == .missing, "\(source)")
        }
        #expect(ImageStore(folder: nil, loader: NoLoader()).state(of: "my photo.png") == .missing)
    }

    @Test func everyFormatIsShown() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        for (name, type) in [("a.png", UTType.png), ("a.jpg", .jpeg), ("a.gif", .gif), ("a.heic", .heic), ("a.tiff", .tiff)] {
            try folder.write(name, width: 40, height: 20, type: type)
        }
        try Data(Self.badge.utf8).write(to: folder.url.appendingPathComponent("a.svg"))
        try folder.writePDF("a.pdf", width: 40, height: 20)
        let webP = "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"
        let png = try Data(contentsOf: folder.url.appendingPathComponent("a.png")).base64EncodedString()
        let store = ImageStore(folder: folder.url, loader: NoLoader())
        for source in [
            "a.png", "a.jpg", "a.gif", "a.heic", "a.tiff", "a.svg", "a.pdf", "data:image/webp;base64,\(webP)", "data:image/png;base64,\(png)",
            "data:image/svg+xml;utf8," + Self.badge.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!,
        ] {
            let size = try #require(store.size(of: source), "\(source.prefix(40))")
            #expect(store.picture(for: source, size: size, scale: 2) == nil)
            await store.settle()
            #expect(store.picture(for: source, size: size, scale: 2) != nil, "\(source.prefix(40))")
        }
    }

    @Test func sizeOfSVGComesFromItsAttributes() {
        func size(_ attributes: String) -> CGSize? {
            ImageStore(folder: nil, loader: NoLoader()).size(of: "data:image/svg+xml,<?xml version='1.0'?><svg xmlns='http://www.w3.org/2000/svg' \(attributes)/>")
        }
        #expect(size("width='90' height='20px'") == CGSize(width: 90, height: 20))
        #expect(size("viewBox='0 0 880 330'") == CGSize(width: 880, height: 330))
        #expect(size("width='440' viewBox='0,0,880,330'") == CGSize(width: 440, height: 165))
        #expect(size("width='100%' viewBox='0 0 880 330'") == CGSize(width: 880, height: 330))
        #expect(size("") == CGSize(width: 300, height: 150))
    }

    @Test func aMissingFileIsFoundWhenItAppears() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        let store = ImageStore(folder: folder.url, loader: NoLoader())
        #expect(store.state(of: "late.png") == .missing)
        try folder.write("late.png", width: 20, height: 10)
        #expect(store.state(of: "late.png") == .missing)
        try await Task.sleep(for: .seconds(2.2))
        #expect(store.size(of: "late.png") == CGSize(width: 20, height: 10))
    }

    @Test func aMissingImageShowsItsTextAndPath() throws {
        let page = OpenPage("![A chart](gone/my%20chart.png)\n\nend")
        let image = try #require(page.fragments[0].placedObject?.content as? ImageContent)
        #expect(image.message?.map(\.text.string) == ["A chart", "gone/my chart.png"])
        let fill = page.theme.colors.light[.inlineFill]
        let frame = page.fragments[0].layoutFragmentFrame
        let y = frame.midY + page.textView.textContainerOrigin.y
        #expect(page.capture().shows(fill, at: CGPoint(x: page.column.upperBound - 20, y: y)))
    }

    @Test(arguments: [
        "![](p0@2x.png)\n\n![](p1@2x.png)\n\n![](p2@2x.png)",
        "[![](p0@2x.png)](x)\n\n[![](p1@2x.png)](x)\n\n[![](p2@2x.png)](x)",
        "<p align=\"center\"><img src=\"p0@2x.png\"><br>\n<img src=\"p1@2x.png\"><br>\n<img src=\"p2@2x.png\"></p>",
    ])
    func picturesThatTogetherExceedTheBudgetSettleSmaller(source: String) async throws {
        let watchdog = Watchdog(seconds: 300, "redrawing pictures over the budget")
        defer { watchdog.stop() }
        let folder = try ImageFolder()
        defer { folder.remove() }
        let png = try ImageFolder.image(width: 1200, height: 400)
        for index in 0..<3 { try png.write(to: folder.url.appendingPathComponent("p\(index)@2x.png")) }
        let budget = 4 * 1024 * 1024
        let page = OpenPage(source, folder: folder.url, imageBudget: budget)
        #expect(await page.redrawsUntilQuiet(rounds: 20))
        #expect(page.images.pictureBytes <= budget)
        let decodes = page.images.decodeCount
        await Task.yield()
        let picture = try #require(page.images.picture(for: "p0@2x.png", size: CGSize(width: 600, height: 200), scale: 2))
        #expect(picture.image.width < 1200)
        #expect(!page.images.isBusy)
        #expect(await page.redrawsUntilQuiet(rounds: 3))
        #expect(page.images.decodeCount == decodes)
    }

    @Test func aDamagedImageBecomesAQuietBox() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: 400, height: 300)
        let file = folder.url.appendingPathComponent("a.png")
        try Data(contentsOf: file).prefix(60).write(to: file)
        let page = OpenPage("![alt](a.png)\n\nend", folder: folder.url)
        _ = page.capture()
        await page.images.settle()
        let image = try #require(page.fragments[0].placedObject?.content as? ImageContent)
        _ = page.capture()
        if page.images.size(of: "a.png") == nil { #expect(image.message != nil) }
        try Data("not an image".utf8).write(to: file)
        #expect(ImageStore(folder: folder.url, loader: NoLoader()).state(of: "a.png") == .missing)
    }

    @Test func nothingIsRequestedBeforeAClick() async throws {
        let loader = RecordingImageLoader(["https://a.b/c.png": try ImageFolder.image(width: 400, height: 200)])
        let page = OpenPage("![Chart](https://a.b/c.png)\n\n![Other](https://d.e/f.png)\n\n| a |\n|---|\n| ![](http://g.h/i.png) |", loader: loader)
        _ = page.capture()
        page.controller.makeTextBigger(nil)
        page.controller.makeTextStandardSize(nil)
        page.textView.selectAll(nil)
        page.window.setContentSize(NSSize(width: 500, height: 700))
        page.window.setContentSize(NSSize(width: 808, height: 900))
        page.controller.apply(page.model.apply([SourceEdit(range: 0..<0, replacement: "x\n\n")], cursor: nil).changes, around: 0..<3)
        _ = page.capture()
        await page.images.settle()
        #expect(loader.requests == [])
        let image = try #require(page.fragments[1].placedObject?.content as? ImageContent)
        #expect(image.message?.map(\.text.string) == ["Chart", "a.b · Click to load"])
        page.click(page.fragments[1])
        await page.images.settle()
        #expect(loader.requests == ["https://a.b/c.png"])
        #expect(image.pictureFrame(forWidth: Self.column)?.size == CGSize(width: 400, height: 200))
        page.layOut()
        #expect(page.fragments[1].layoutFragmentFrame.height > 200)
        page.click(page.fragments[1])
        #expect(loader.requests.count == 1)
    }

    @Test func aFailedImageCanBeTriedAgain() async throws {
        let loader = RecordingImageLoader([:])
        let page = OpenPage("![Chart](https://a.b/c.png)", loader: loader)
        page.click(page.fragments[0])
        let image = try #require(page.fragments[0].placedObject?.content as? ImageContent)
        await page.images.settle()
        #expect(image.message?.last?.text.string == "a.b · Couldn’t load. Click to try again")
        page.click(page.fragments[0])
        await page.images.settle()
        #expect(loader.requests.count == 2)
    }

    @Test func downloadedFilesAreNamedByACounter() async throws {
        let png = try ImageFolder.image(width: 300, height: 150)
        let sources = [
            "https://e.example/a%2Fb.png", "https://e.example/\(String(repeating: "x", count: 300)).png", "https://e.example/logo@2x.png",
            "https://e.example/icon@3x.png?v=1", "https://e.example/..%2F..%2Fc.png", "https://e.example/d.p%2Fng", "https://e.example/",
        ]
        let loader = RecordingImageLoader(Dictionary(uniqueKeysWithValues: sources.map { ($0, png) }))
        let store = ImageStore(folder: nil, loader: loader)
        for source in sources { _ = store.state(of: source) }
        store.load(sources)
        await store.settle()
        let pixels = ImageHeader.Format.pixels(CGSize(width: 300, height: 150))
        let natural = ImageHeader(size: CGSize(width: 300, height: 150), format: pixels)
        #expect(
            sources.map { store.state(of: $0) } == [
                .ready(natural), .ready(natural), .ready(ImageHeader(size: CGSize(width: 150, height: 75), format: pixels)),
                .ready(ImageHeader(size: CGSize(width: 100, height: 50), format: pixels)), .ready(natural), .ready(natural), .ready(natural),
            ])
    }

    @Test func clickingABadgeLoadsAllImagesOfTheDocument() async throws {
        let badge = Data(Self.badge.utf8)
        let sources = ["https://a.b/1.svg", "https://a.b/2.svg", "https://a.b/3.svg", "https://a.b/4.svg"]
        let loader = RecordingImageLoader(Dictionary(uniqueKeysWithValues: sources.map { ($0, badge) }))
        let page = OpenPage(
            "[![one](\(sources[0]))](x) ![two](\(sources[1])) words\n\n![](\(sources[2]))\n\n| a |\n|---|\n| ![](\(sources[3])) |", loader: loader)
        let line = page.fragments[0].textLineFragments[0].typographicBounds.height
        #expect(line == page.theme.body.lineHeight)
        #expect(page.fragments[0].textLineFragments.count == 1)
        page.click(page.fragments[0], x: 6)
        await page.images.settle()
        #expect(Set(loader.requests) == Set(sources))
        page.layOut()
        #expect(page.fragments[0].textLineFragments[0].typographicBounds.height == line)
        let image = page.capture()
        let point = CGPoint(x: page.column.lowerBound + 45, y: page.textView.textContainerOrigin.y + line / 2)
        await page.images.settle()
        #expect(page.capture().shows(ThemeColor.red, at: point) || image.shows(ThemeColor.red, at: point))
    }

    @Test func imagesInALineAreAtMostOneAndAHalfLinesHigh() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("big.png", width: 600, height: 300)
        try folder.write("small.png", width: 20, height: 10)
        let page = OpenPage("a ![](big.png) b ![](small.png)\n\n[![](big.png)](x)\n\nplain", folder: folder.url)
        let lineHeight = page.theme.body.lineHeight
        let images = page.fragments[0].lines(of: page.fragments[0].decoration!).flatMap(\.images)
        #expect(images.map(\.frame.size) == [CGSize(width: lineHeight * 3, height: lineHeight * 1.5), CGSize(width: 20, height: 10)])
        #expect(abs(page.fragments[0].textLineFragments[0].typographicBounds.height - lineHeight * 1.5) <= 0.5)
        let alone = page.fragments[1].lines(of: page.fragments[1].decoration!).flatMap(\.images)
        #expect(alone.map(\.frame.size) == [CGSize(width: 600, height: 300)])
    }

    @Test func imagesSitWhereTextKitLeavesSpace() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: 50, height: 20)
        let page = OpenPage("one ![](a.png)![](a.png) `code` two ![gone](b.png) end", folder: folder.url)
        let fragment = page.fragments[0]
        let images = fragment.lines(of: fragment.decoration!).flatMap(\.images)
        let text = page.storage.string as NSString
        var location = 0
        for image in images {
            let range = text.range(of: "\u{FFFC}", range: NSRange(location: location, length: text.length - location))
            location = NSMaxRange(range)
            let expected = page.frame(ofCharacterAt: range.location)
            #expect(abs(image.frame.minX - expected.minX) < 0.6 && abs(image.frame.width - expected.width) < 0.6)
        }
        #expect(images.count == 3)
    }

    @Test func textDoesNotJumpWhenAnImageIsDecoded() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.png", width: 900, height: 600)
        let page = OpenPage("![alt](a.png)\n\nend", folder: folder.url)
        let before = page.frame(of: "end")
        _ = page.capture()
        await page.images.settle()
        _ = page.capture()
        #expect(page.frame(of: "end") == before)
    }

    @Test func textBelowTheTopStaysInPlaceWhenAnImageAboveLoads() async throws {
        let loader = RecordingImageLoader(["https://a.b/c.png": try ImageFolder.image(width: 600, height: 600)])
        let rest = (0..<80).map { "paragraph \($0)" }.joined(separator: "\n\n")
        let page = OpenPage("![a](https://a.b/c.png)\n\n" + rest, height: 400, loader: loader)
        page.textView.scroll(NSPoint(x: 0, y: 1200))
        page.layOut()
        let before = page.frame(of: "paragraph 40").minY - page.scrollView.contentView.bounds.minY
        page.images.load(["https://a.b/c.png"])
        await page.images.settle()
        page.layOut()
        let after = page.frame(of: "paragraph 40").minY - page.scrollView.contentView.bounds.minY
        #expect(abs(before - after) < 1.5)
        #expect(page.scrollView.contentView.bounds.minY > 1500)
    }

    @Test(arguments: ["Inline ![a](blue.png) here.\n\n![Block](blue.png)", "# Big ![a](blue.png)\n\n![b](blue.png) text\n\n| c |\n|---|\n| ![d](blue.png) |"])
    func oneImageAtSeveralSizesSettles(source: String) async throws {
        let watchdog = Watchdog(seconds: 300, "decoding one image at two sizes")
        defer { watchdog.stop() }
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("blue.png", width: 400, height: 200)
        let page = OpenPage(source, folder: folder.url)
        var rounds = 0
        repeat {
            _ = page.capture()
            await page.images.settle()
            rounds += 1
        } while page.images.isBusy && rounds < 12
        _ = page.capture()
        #expect(!page.images.isBusy)
        #expect(rounds <= 3)
        let pictures = page.images.pictureCount
        _ = page.capture()
        await page.images.settle()
        #expect(page.images.pictureCount == pictures)
    }

    @Test func darkModePutsABackdropBehindTransparentImages() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        let lines = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"200\" height=\"100\"><path d=\"M0 50H200\" stroke=\"#000\"/></svg>"
        try Data(lines.utf8).write(to: folder.url.appendingPathComponent("lines.svg"))
        try folder.write("solid.png", width: 200, height: 100)
        let page = OpenPage("![a](lines.svg)\n\n![b](solid.png)", folder: folder.url)
        page.window.appearance = NSAppearance(named: .darkAqua)
        await page.controller.showImages()
        let image = page.capture()
        let backdrop = page.theme.colors.dark[.imageBackdrop]
        let origin = page.textView.textContainerOrigin
        func point(in fragment: BlockFragment) -> CGPoint {
            let frame = fragment.objectFrame!
            return CGPoint(x: page.column.lowerBound + 40, y: origin.y + fragment.layoutFragmentFrame.minY + frame.minY + 20)
        }
        #expect(image.shows(backdrop, at: point(in: page.fragments[0])))
        #expect(!image.shows(backdrop, at: point(in: page.fragments[1])))
        page.window.appearance = NSAppearance(named: .aqua)
        #expect(!page.capture().shows(backdrop, at: point(in: page.fragments[0])) || page.theme.colors.light[.page] == backdrop)
    }

    @Test func hugeImagesAreDecodedAtDisplaySize() async throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("a.jpg", width: 12_000, height: 9_000, type: .jpeg)
        let store = ImageStore(folder: folder.url, loader: NoLoader())
        let size = try #require(store.size(of: "a.jpg"))
        #expect(size.width == 12_000)
        _ = store.picture(for: "a.jpg", size: CGSize(width: 680, height: 510), scale: 2)
        await store.settle()
        #expect(store.picture(for: "a.jpg", size: CGSize(width: 680, height: 510), scale: 2)?.image.width == 1360)
    }

    @Test func closingAPageRemovesItsDownloadsAndReleasesItsImages() async throws {
        let loader = RecordingImageLoader(["https://image.test/a.png": try ImageFolder.image(width: 40, height: 30)])
        weak var store: ImageStore?
        weak var controller: PageViewController?
        var images: ImageStore? = ImageStore(folder: nil, loader: loader)
        let downloads = try #require(images?.downloads)
        var windowController: PageWindowController?
        autoreleasepool {
            guard let images else { return }
            store = images
            images.loadsWebImages = true
            let page = PageViewController(
                model: PageModel(source: "![a](https://image.test/a.png)\n\ntext"), theme: .plain, baseURL: nil, images: images)
            controller = page
            windowController = PageWindowController(page: page)
            windowController?.window?.layoutIfNeeded()
            _ = page.view.captured(pixelsPerPoint: 1)
        }
        await images?.settle()
        #expect(loader.requests == ["https://image.test/a.png"])
        #expect(FileManager.default.fileExists(atPath: downloads.path))
        images = nil
        autoreleasepool {
            windowController?.window?.close()
            windowController = nil
        }
        #expect(!FileManager.default.fileExists(atPath: downloads.path))
        for _ in 0..<100 where store != nil || controller != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(controller == nil)
        #expect(store == nil)
    }

    @Test func pagesShareOneWebSession() {
        let first = ImageStore(folder: nil)
        let second = ImageStore(folder: nil)
        #expect((first.loader as? WebImageLoader) === WebImageLoader.shared)
        #expect((second.loader as? WebImageLoader) === WebImageLoader.shared)
    }

    @Test func theWebLoaderSendsNothingPersonal() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let loader = WebImageLoader(configuration: configuration)
        let data = try await loader.data(from: try #require(URL(string: "http://image.test/a.svg")))
        #expect(data == StubProtocol.body)
        let request = try #require(StubProtocol.requests.withLock { $0.first })
        #expect(request.url?.scheme == "https")
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil && request.value(forHTTPHeaderField: "Referer") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0")
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == "")
        await #expect(throws: (any Error).self) { try await loader.data(from: URL(string: "https://image.test/404")!) }
        let small = WebImageLoader(configuration: configuration, largestFile: 3)
        await #expect(throws: URLError.self) { try await small.data(from: URL(string: "https://image.test/b.svg")!) }
        #expect(WebImageLoader.request(for: URL(string: "http://a.test:8080/x.png")!).url?.absoluteString == "https://a.test:8080/x.png")
        #expect(WebImageLoader.request(for: URL(string: "http://a.test:80/x.png")!).url?.absoluteString == "https://a.test:443/x.png")
    }
}

extension ThemeColor {
    fileprivate static let red = try! JSONDecoder().decode([ThemeColor].self, from: Data("[\"#FF0000\"]".utf8))[0]
}

extension ImageStore {
    fileprivate func size(of source: String) -> CGSize? {
        if case .ready(let header) = state(of: source) { header.size } else { nil }
    }
}

extension OpenPage {
    fileprivate func click(_ fragment: BlockFragment, x: CGFloat = 20) {
        let origin = textView.textContainerOrigin
        let y = origin.y + fragment.layoutFragmentFrame.minY + fragment.topMargin + 12
        let point = textView.convert(CGPoint(x: column.lowerBound + x, y: y), to: nil)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
        if textView.imageClick(at: textView.convert(point, from: nil)) != nil { textView.mouseDown(with: event) }
    }

    fileprivate func frame(ofCharacterAt location: Int) -> CGRect {
        let contents = controller.page.storage
        let start = contents.location(contents.documentRange.location, offsetBy: location)!
        let end = contents.location(start, offsetBy: 1)!
        var frame = CGRect.null
        layoutManager.enumerateTextSegments(in: NSTextRange(location: start, end: end)!, type: .standard) { _, segment, _, _ in
            frame = frame.union(segment)
            return true
        }
        return frame.offsetBy(dx: -fragments[0].layoutFragmentFrame.minX, dy: 0)
    }
}

final class RecordingImageLoader: ImageLoader {
    private let files: [String: Data]
    private let recorded = Mutex<[String]>([])

    var requests: [String] { recorded.withLock { $0 } }

    init(_ files: [String: Data]) { self.files = files }

    func data(from url: URL) async throws -> Data {
        recorded.withLock { $0.append(url.absoluteString) }
        guard let data = files[url.absoluteString] else { throw URLError(.fileDoesNotExist) }
        return data
    }
}

private final class StubProtocol: URLProtocol {
    static let body = Data("image".utf8)
    static let requests = Mutex<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        let status = request.url?.path == "/404" ? 404 : 200
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class ImageFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("lefteye-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { remove() }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    static func image(width: Int, height: Int, type: UTType = .png, pointsPerInch: Int? = nil, orientation: Int? = nil) throws -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        var properties: [CFString: Any] = [:]
        if let pointsPerInch {
            properties[kCGImagePropertyDPIWidth] = pointsPerInch
            properties[kCGImagePropertyDPIHeight] = pointsPerInch
        }
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    func write(
        _ name: String, width: Int, height: Int, type: UTType? = nil, pointsPerInch: Int? = nil, orientation: Int? = nil
    ) throws {
        let file = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let type = type ?? (name.hasSuffix(".jpg") ? .jpeg : .png)
        try Self.image(width: width, height: height, type: type, pointsPerInch: pointsPerInch, orientation: orientation).write(to: file)
    }

    func writePDF(_ name: String, width: Int, height: Int) throws {
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let context = CGContext(url.appendingPathComponent(name) as CFURL, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
    }
}
