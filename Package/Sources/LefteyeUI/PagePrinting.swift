import AppKit
import LefteyeCore

@MainActor
struct PageMedium {
    let textSize: TextSize
    let pixelsPerPoint: CGFloat
    let appearance: NSAppearance?
    let isPaper: Bool

    static let paper = PageMedium(textSize: TextSize.all[0], pixelsPerPoint: 4, appearance: NSAppearance(named: .aqua), isPaper: true)
    static let screen = PageMedium(textSize: .medium, pixelsPerPoint: 1, appearance: nil, isPaper: false)

    func margins(width: CGFloat, theme: Theme) -> PageMargins {
        isPaper ? PageMargins(paperWidth: width, theme: theme) : PageMargins(width: width, theme: theme)
    }

    func insets(_ theme: Theme) -> (top: CGFloat, bottom: CGFloat) {
        isPaper ? (0, 0) : (theme.layout.topInset, theme.layout.bottomInset)
    }

    func perform<Result>(_ body: () -> Result) -> Result {
        guard let appearance else { return body() }
        var result: Result?
        appearance.performAsCurrentDrawingAppearance { result = body() }
        return result ?? body()
    }
}

final class PagePrintView: NSView {
    static let shortestSplitParagraph = 3

    let page: AttributedPage
    let medium: PageMedium
    private let model: PageModel
    private let layoutManager = NSTextLayoutManager()
    private let fragments = FragmentProvider()
    private var margins: PageMargins
    private var paperSize = CGSize.zero
    private(set) var pageTops: [CGFloat] = [0]

    convenience init(source: String, theme: Theme, images: ImageStore, printInfo: NSPrintInfo) {
        self.init(source: source, theme: theme, images: images, medium: .paper)
        fit(to: printInfo)
    }

    init(source: String, theme: Theme, images: ImageStore, medium: PageMedium) {
        let theme = theme.sized(text: medium.textSize.scale, width: .medium)
        let model = PageModel(source: source)
        self.model = model
        self.medium = medium
        page = medium.perform { AttributedPage(model: model, theme: theme, images: images) }
        margins = medium.margins(width: theme.layout.columnWidth, theme: theme)
        super.init(frame: .zero)
        appearance = medium.appearance
        layoutManager.usesFontLeading = false
        layoutManager.delegate = fragments
        let container = NSTextContainer(size: .zero)
        container.widthTracksTextView = false
        layoutManager.textContainer = container
        page.storage.addTextLayoutManager(layoutManager)
        page.storage.primaryTextLayoutManager = layoutManager
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func fit(to printInfo: NSPrintInfo) {
        let scale = printInfo.scalingFactor > 0 ? printInfo.scalingFactor : 1
        fit(
            to: CGSize(
                width: max(1, (printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin) / scale),
                height: max(1, (printInfo.paperSize.height - printInfo.topMargin - printInfo.bottomMargin) / scale)))
    }

    func fit(to size: CGSize) {
        guard size != paperSize else { return }
        let isRefit = paperSize != .zero
        paperSize = size
        margins = medium.margins(width: size.width, theme: page.theme)
        medium.perform {
            layoutManager.textContainer?.lineFragmentPadding = page.theme.layout.gutter
            layoutManager.textContainer?.size = CGSize(width: margins.containerWidth, height: 0)
            page.columnWidth = margins.columnWidth
            page.margin = margins.containerOrigin + page.theme.layout.gutter
            if isRefit { page.reload() }
            prepareContents(pageHeight: size.height)
            layoutManager.invalidateLayout(for: page.storage.documentRange)
            layoutManager.ensureLayout(for: page.storage.documentRange)
        }
        let insets = medium.insets(page.theme)
        let height = max(1, (insets.top + layoutManager.usageBoundsForTextContainer.maxY + insets.bottom).rounded(.up))
        setFrameSize(NSSize(width: size.width, height: height))
        guard medium.isPaper else { return }
        let breaks = allowedBreaks()
        pageTops = Self.splitPages(height: height, pageHeight: size.height, breaks: breaks.preferred, fallbacks: breaks.fallbacks)
    }

    private func prepareContents(pageHeight: CGFloat) {
        guard let text = page.storage.textStorage else { return }
        let whole = NSRange(location: 0, length: text.length)
        for key in [NSAttributedString.Key.attachment, .object] {
            text.enumerateAttribute(key, in: whole) { value, _, _ in
                if let block = value as? BlockAttachment { block.content.prepareForPaper(pageHeight: pageHeight) }
                if let image = value as? InlineImage { image.paperHeight = pageHeight }
            }
        }
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        if let printInfo = NSPrintOperation.current?.printInfo { fit(to: printInfo) }
        range.pointee = NSRange(location: 1, length: pageTops.count)
        return true
    }

    override func rectForPage(_ number: Int) -> NSRect {
        let index = min(max(0, number - 1), pageTops.count - 1)
        let top = pageTops[index]
        let bottom = index + 1 < pageTops.count ? pageTops[index + 1] : bounds.height
        return NSRect(x: 0, y: top, width: bounds.width, height: bottom - top)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let shown = fragments(in: dirtyRect)
        medium.perform {
            if !medium.isPaper {
                page.color(.page).setFill()
                dirtyRect.fill()
            }
            page.images.printing(atScale: medium.pixelsPerPoint) {
                for (fragment, origin) in shown { fragment.drawBackground(at: origin, in: context) }
                for (fragment, origin) in shown { fragment.draw(at: origin, in: context) }
            }
        }
    }

    private func fragments(in rect: NSRect) -> [(BlockFragment, CGPoint)] {
        let top = medium.insets(page.theme).top
        let rect = rect.offsetBy(dx: 0, dy: -top)
        let start = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: rect.minY))?.rangeInElement.location
        var first = start ?? page.storage.documentRange.location
        layoutManager.enumerateTextLayoutFragments(from: first, options: .reverse) { fragment in
            first = fragment.rangeInElement.location
            return fragment.layoutFragmentFrame.maxY > rect.minY
        }
        var found: [(BlockFragment, CGPoint)] = []
        layoutManager.enumerateTextLayoutFragments(from: first) { fragment in
            let frame = fragment.layoutFragmentFrame
            let origin = CGPoint(x: frame.minX + margins.containerOrigin, y: frame.minY)
            guard origin.y < rect.maxY else { return false }
            let drawn = fragment.renderingSurfaceBounds.offsetBy(dx: origin.x, dy: origin.y)
            if let fragment = fragment as? BlockFragment, drawn.intersects(rect) { found.append((fragment, CGPoint(x: origin.x, y: origin.y + top))) }
            return true
        }
        return found
    }

    func allowedBreaks() -> PageBreaks {
        var breaks = PageBreaks()
        var index = 0
        var followsHeading = false
        let blocks = model.blocks
        layoutManager.enumerateTextLayoutFragments(from: page.storage.documentRange.location, options: .ensuresLayout) { fragment in
            defer { index += 1 }
            let frame = fragment.layoutFragmentFrame
            let lineTops = fragment.textLineFragments.map { frame.minY + $0.typographicBounds.minY }
            breaks.fallbacks += [frame.minY] + lineTops
            if !followsHeading { breaks.preferred += [frame.minY] + lineTops.prefix(1).filter { $0 > frame.minY } }
            followsHeading = index < blocks.count && blocks[index].block.kind.isHeading
            guard !followsHeading else { return true }
            if let block = fragment as? BlockFragment, let (content, object) = block.placedObject {
                let rows = Self.rowTops(of: content, width: object.width)
                breaks.preferred += rows.map { frame.minY + object.minY + $0 }
                breaks.fallbacks += rows.map { frame.minY + object.minY + $0 }
            } else if lineTops.count >= Self.shortestSplitParagraph {
                breaks.preferred += lineTops[2..<(lineTops.count - 1)]
            } else {
                breaks.preferred += lineTops.dropFirst()
            }
            return true
        }
        return breaks
    }

    private static func rowTops(of content: any BlockContent, width: CGFloat) -> [CGFloat] {
        if let lines = content as? HTMLLinesContent { return Array(lines.rowTops(forWidth: width).dropFirst()) }
        guard let table = content as? TableContent else { return [] }
        let layout = table.layout(forWidth: width)
        let outer = table.look.table.lineOuter
        let scale = table.paperScale(layout)
        return layout.rows.dropFirst(2).map { outer + $0.lowerBound * scale }
    }

    static func splitPages(height: CGFloat, pageHeight: CGFloat, breaks: [CGFloat], fallbacks: [CGFloat] = []) -> [CGFloat] {
        guard pageHeight > 0 else { return [0] }
        let breaks = breaks.sorted()
        let fallbacks = fallbacks.sorted()
        func last(in sorted: [CGFloat], after top: CGFloat, upTo limit: CGFloat) -> CGFloat? {
            let index = sorted.partitioningIndex { $0 > limit }
            return index > 0 && sorted[index - 1] > top ? sorted[index - 1] : nil
        }
        var tops: [CGFloat] = [0]
        while let top = tops.last, height - top > pageHeight {
            let limit = top + pageHeight
            tops.append(last(in: breaks, after: top, upTo: limit) ?? last(in: fallbacks, after: top, upTo: limit) ?? limit)
        }
        return tops
    }
}

struct PageBreaks {
    var preferred: [CGFloat] = []
    var fallbacks: [CGFloat] = []
}

extension PageMargins {
    init(paperWidth width: CGFloat, theme: Theme) {
        let gutter = theme.layout.gutter
        let margin = min(theme.layout.narrowMargin, gutter)
        columnWidth = max(0, width - 2 * margin)
        containerWidth = columnWidth + 2 * gutter
        containerOrigin = margin - gutter
    }
}

extension Block.Kind {
    var isHeading: Bool {
        if case .heading = self { true } else { false }
    }
}

extension MarkdownDocument {
    public override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.dictionary().addEntries(from: Dictionary(uniqueKeysWithValues: printSettings.map { ($0.key.rawValue, $0.value) }))
        info.isVerticallyCentered = false
        let shown = windowControllers.lazy.compactMap { $0.contentViewController as? PageViewController }.first
        let view = PagePrintView(
            source: model.wholeSource, theme: shown?.theme ?? Self.pageOptions.theme,
            images: shown?.page.images ?? ImageStore(folder: fileURL?.deletingLastPathComponent()), printInfo: info)
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = displayName
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling])
        return operation
    }
}
