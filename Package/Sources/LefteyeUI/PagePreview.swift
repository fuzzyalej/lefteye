import AppKit
import LefteyeCore

@MainActor
public struct PreviewText: Equatable, Sendable {
    public static let longestText = 64 * 1024
    public static let longestFile = 4 * longestText
    static let shortenedNote = "\n\n---\n\n*Quick Look shows the start of this file. Open it in Lefteye to read all of it.*\n"

    public let source: String
    public let isShortened: Bool

    public init(source: String, isShortened: Bool = false, longest: Int = longestText) {
        guard source.utf16.count > longest else {
            self.source = isShortened ? Self.closed(source) + Self.shortenedNote : source
            self.isShortened = isShortened
            return
        }
        self.source = Self.closed(String(source[..<Self.cut(source, near: longest)])) + Self.shortenedNote
        self.isShortened = true
    }

    public init(contentsOf url: URL, longestFile: Int = longestFile, longestText: Int = longestText) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: longestFile + 1) ?? Data()
        let isCut = data.count > longestFile
        let text = SourceText(data: isCut ? Self.head(of: data, longest: longestFile) : data).text
        self.init(source: text, isShortened: isCut, longest: longestText)
    }

    private static func cut(_ source: String, near longest: Int) -> String.Index {
        let limit = source.rangeOfComposedCharacterSequence(at: source.utf16.index(source.startIndex, offsetBy: longest)).lowerBound
        let lineEnd = source[limit...].firstIndex(of: "\n").map { source.index(after: $0) }
        let candidate = String(source[..<(lineEnd ?? limit)])
        let blocks = PageModel(source: candidate).blocks
        let smallest = longest / 2
        if let last = blocks.indices.dropFirst().last(where: { blocks[$0].block.containers.isEmpty }),
            blocks[last].block.range.lowerBound >= smallest
        {
            return source.utf16.index(source.startIndex, offsetBy: blocks[last].block.range.lowerBound)
        }
        if let lineStart = source[..<limit].lastIndex(of: "\n") { return source.index(after: lineStart) }
        return limit
    }

    private static func closed(_ source: String) -> String {
        guard let last = PageModel(source: source).blocks.last, case .code = last.block.kind else { return source }
        let start = last.source.drop { " >\t".contains($0) }
        guard let mark = start.first, mark == "`" || mark == "~" else { return source }
        let fence = start.prefix { $0 == mark }
        guard fence.count >= 3 else { return source }
        let rest = start.dropFirst(fence.count).split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
        guard !rest.contains(where: { $0.drop { " >\t".contains($0) }.hasPrefix(fence) }) else { return source }
        return source + (source.hasSuffix("\n") ? "" : "\n") + fence + "\n"
    }

    static func head(of data: Data, longest: Int) -> Data {
        let bytes = [UInt8](data.prefix(longest))
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            let isLittleEndian = bytes[0] == 0xFF
            var end = bytes.count - bytes.count % 2
            while end >= 4 {
                let unit = isLittleEndian ? UInt16(bytes[end - 1]) << 8 | UInt16(bytes[end - 2]) : UInt16(bytes[end - 2]) << 8 | UInt16(bytes[end - 1])
                guard (0xD800...0xDBFF).contains(unit) else { break }
                end -= 2
            }
            return Data(bytes[..<end])
        }
        guard let newline = bytes.lastIndex(of: UInt8(ascii: "\n")) else { return Data(bytes[..<Self.lastWholeCharacter(in: bytes)]) }
        return Data(bytes[...newline])
    }

    private static func lastWholeCharacter(in bytes: [UInt8]) -> Int {
        var end = bytes.count
        var continuation = 0
        while end > 0, continuation < 4, bytes[end - 1] & 0xC0 == 0x80 {
            end -= 1
            continuation += 1
        }
        guard end > 0, bytes[end - 1] >= 0xC0 else { return bytes.count }
        let lead = bytes[end - 1]
        let length = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2
        return continuation + 1 >= length ? bytes.count : end - 1
    }
}

struct OfflineImageLoader: ImageLoader {
    func data(from url: URL) async throws -> Data {
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor
public final class PagePreviewView: NSView {
    public let text: PreviewText
    let pageView: PagePrintView
    private let scrollView = NSScrollView()
    private var fittedWidth: CGFloat = 0

    public convenience init(contentsOf url: URL, theme: Theme) throws {
        self.init(text: try PreviewText(contentsOf: url), theme: theme)
    }

    public convenience init(text: PreviewText, theme: Theme) {
        self.init(text: text, theme: theme, images: ImageStore(folder: nil, loader: OfflineImageLoader()))
    }

    init(text: PreviewText, theme: Theme, images: ImageStore) {
        self.text = text
        var options = PageOptions()
        options.theme = theme
        images.dimming = options.dimming
        pageView = PagePrintView(source: text.source, theme: theme, images: images, medium: .screen)
        super.init(frame: NSRect(origin: .zero, size: pageView.standardSize))
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.backgroundColor = pageView.page.color(.page)
        scrollView.documentView = pageView
        addSubview(scrollView)
        fitPage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var standardSize: NSSize { pageView.standardSize }

    public var pageHeight: CGFloat { pageView.frame.height }

    public override func layout() {
        super.layout()
        fitPage()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        pageView.needsDisplay = true
    }

    private func fitPage() {
        let width = scrollView.contentSize.width
        guard width > 0, width != fittedWidth else { return }
        fittedWidth = width
        pageView.fit(to: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    public func image(appearance: NSAppearance, pixelsPerPoint: CGFloat = 2) -> NSBitmapImageRep? {
        fitPage()
        var image: NSBitmapImageRep?
        let previous = pageView.appearance
        pageView.appearance = appearance
        defer { pageView.appearance = previous }
        appearance.performAsCurrentDrawingAppearance { image = pageView.captured(pixelsPerPoint: pixelsPerPoint) }
        return image
    }
}

extension PagePrintView {
    var standardSize: NSSize {
        let layout = page.theme.layout
        let width = layout.columnWidth + 2 * layout.gutter
        return NSSize(width: width, height: width)
    }
}
