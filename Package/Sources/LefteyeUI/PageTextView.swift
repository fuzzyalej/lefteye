import AppKit
import LefteyeCore

final class PageTextView: NSTextView {
    private static let longestSettledText = 120_000
    private static let emptyEndKey = -1

    let page: AttributedPage
    let model: PageModel
    var editing = EditingState()
    var changeMarks = ChangeMarksState()
    var announce: @MainActor (String) -> Void = { _ in }
    var distantLayout = DistantLayout()
    var undoManagerForEdits: UndoManager?
    var baseURL: URL?
    var pasteboard = NSPasteboard.general
    var trackMouse: (@MainActor (NSEvent) -> Void)?
    var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    var openDocument: @MainActor (URL) -> Void = LinkTarget.openInLefteye
    private let fragments = FragmentProvider()
    private var drawnFrames: [Int: CGRect] = [:]
    private var wideTables: [Int: WideTableView] = [:]
    var usesSmartPunctuation = false
    weak var finder: PageFinder?
    private(set) lazy var accessibility = PageAccessibility(view: self)

    init(page: AttributedPage, model: PageModel) {
        self.page = page
        self.model = model
        let layoutManager = NSTextLayoutManager()
        layoutManager.usesFontLeading = false
        let container = NSTextContainer(size: .zero)
        container.widthTracksTextView = false
        layoutManager.textContainer = container
        layoutManager.delegate = fragments
        page.storage.addTextLayoutManager(layoutManager)
        page.storage.primaryTextLayoutManager = layoutManager
        super.init(frame: .zero, textContainer: container)
        isEditable = true
        isSelectable = true
        allowsUndo = false
        isRichText = true
        usesFontPanel = false
        importsGraphics = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        drawsBackground = true
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        page.visibleRange = { [weak self] in self?.viewportStorageRange }
        page.onUnstyledBlocks = { [weak self] in self?.startRestyling() }
        announce = { [weak self] in self?.postAnnouncement($0) }
        useTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var undoManager: UndoManager? { nil }

    var editUndoManager: UndoManager? { undoManagerForEdits ?? window?.undoManager }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        validateWritingItem(item) ?? validateFinderItem(item) ?? super.validateUserInterfaceItem(item)
    }

    func useTheme() {
        let layout = page.theme.layout
        textContainer?.lineFragmentPadding = layout.gutter
        textContainerInset = NSSize(width: 0, height: (layout.topInset + layout.bottomInset) / 2)
        backgroundColor = page.color(.page)
        selectedTextAttributes = [.backgroundColor: page.color(.selection)]
        insertionPointColor = page.color(.caret)
        typingAttributes = page.typingAttributes
        fitColumn()
        redrawBackground()
    }

    func redrawBackground() {
        drawnFrames = [:]
        needsDisplay = true
    }

    override var textContainerOrigin: NSPoint {
        let margins = PageMargins(width: bounds.width, theme: page.theme)
        return NSPoint(x: margins.containerOrigin, y: page.theme.layout.topInset)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitColumn()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        settleHeight()
    }

    var canSettleHeight: Bool { !model.isLoading && (page.storage.textStorage?.length ?? 0) <= Self.longestSettledText }

    func settleHeight() {
        guard canSettleHeight else { return }
        textLayoutManager?.ensureLayout(for: page.storage.documentRange)
        textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    private func fitColumn() {
        let margins = PageMargins(width: bounds.width, theme: page.theme)
        page.columnWidth = margins.columnWidth
        page.margin = margins.containerOrigin + page.theme.layout.gutter
        guard let container = textContainer, container.size.width != margins.containerWidth else { return }
        container.size = NSSize(width: margins.containerWidth, height: 0)
        redrawBackground()
    }
}

extension PageTextView {
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = textContainerOrigin
        eachVisibleFragment { fragment, _ in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            guard frame.minY <= rect.maxY, frame.maxY >= rect.minY else { return }
            fragment.drawBackground(at: frame.origin, in: context)
        }
        if let (block, frame) = emptyEnd, frame.intersects(rect) { block.draw(in: frame, context) }
        drawChangeMarks(in: rect, context)
        drawPlaceholder()
    }

    override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        var frames: [Int: CGRect] = [:]
        let origin = textContainerOrigin
        eachVisibleFragment { fragment, location in
            guard fragment.hasBackground else { return }
            let frame = fragment.layoutFragmentFrame
            frames[location] = CGRect(x: 0, y: frame.minY + origin.y, width: bounds.width, height: frame.height)
        }
        placeWideTables()
        noteLaidOut(controller.viewportRange)
        placeWideCode()
        if let frame = emptyEnd?.frame { frames[Self.emptyEndKey] = frame }
        if !changeMarks.marks.isEmpty { setNeedsDisplay(changeMarkStrip) }
        for (location, frame) in frames where drawnFrames[location] != frame {
            setNeedsDisplay(frame)
            if let old = drawnFrames[location] { setNeedsDisplay(old) }
        }
        drawnFrames = frames
    }

    var emptyEnd: (block: EmptyBlock, frame: CGRect)? {
        guard let block = page.emptyEnd, let layoutManager = textLayoutManager else { return nil }
        var top: CGFloat = 0
        if page.storage.textStorage?.length ?? 0 > 0 {
            let end = page.storage.documentRange.endLocation
            guard layoutManager.textViewportLayoutController.viewportRange?.endLocation.compare(end) == .orderedSame else { return nil }
            var last: BlockFragment?
            layoutManager.enumerateTextLayoutFragments(from: end, options: .reverse) { fragment in
                last = fragment as? BlockFragment
                return false
            }
            guard let last else { return nil }
            top = last.layoutFragmentFrame.minY + last.ownHeight
        }
        let origin = textContainerOrigin
        let left = origin.x + page.theme.layout.gutter
        return (block, CGRect(x: left, y: origin.y + top, width: page.columnWidth, height: block.height))
    }

    func eachVisibleFragment(_ body: (BlockFragment, Int) -> Void) {
        guard let layoutManager = textLayoutManager, let viewport = layoutManager.textViewportLayoutController.viewportRange else { return }
        let start = page.storage.documentRange.location
        layoutManager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            if let fragment = fragment as? BlockFragment {
                body(fragment, page.storage.offset(from: start, to: fragment.rangeInElement.location))
            }
            return true
        }
    }
}

extension PageTextView {
    private func placeWideTables() {
        var wanted: [(location: Int, table: TableContent, frame: CGRect, layout: TableContent.Layout)] = []
        let origin = textContainerOrigin
        eachVisibleFragment { fragment, location in
            guard let (content, frame) = fragment.placedObject, let table = content as? TableContent else { return }
            let layout = table.layout(forWidth: frame.width)
            guard layout.isWide else { return }
            let position = fragment.layoutFragmentFrame.origin
            wanted.append((location, table, frame.offsetBy(dx: position.x + origin.x, dy: position.y + origin.y), layout))
        }
        var unused = wideTables
        var placed: [Int: WideTableView] = [:]
        for item in wanted {
            guard let view = unused[item.location], view.content === item.table else { continue }
            placed[item.location] = view
            unused[item.location] = nil
        }
        for item in wanted where placed[item.location] == nil {
            let moved = unused.first { $0.value.content === item.table }
            if let moved { unused[moved.key] = nil }
            placed[item.location] = moved?.value ?? WideTableView(item.table)
        }
        for view in unused.values { view.removeFromSuperview() }
        for item in wanted {
            guard let view = placed[item.location] else { continue }
            if view.superview !== self { addSubview(view) }
            let location = item.location
            let offset = page.tableOffset(ofBlockAt: location)
            view.onScroll = { [weak page] in page?.setTableOffset($0, ofBlockAt: location) }
            view.place(item.frame, item.layout, offset: offset)
        }
        wideTables = placed
    }

    var wideTableViews: [WideTableView] { Array(wideTables.values) }

    private func scrollOffset(of fragment: BlockFragment) -> CGFloat? {
        guard let textLayoutManager, let storage = textLayoutManager.textContentManager else { return nil }
        let location = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
        return wideTables[location]?.scrollOffset
    }

    private func fragment(at point: CGPoint) -> (fragment: BlockFragment, point: CGPoint)? {
        let origin = textContainerOrigin
        let point = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: CGPoint(x: 0, y: point.y)) as? BlockFragment,
            fragment.layoutFragmentFrame.minY <= point.y, point.y < fragment.layoutFragmentFrame.maxY
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (fragment, CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
    }

    func sourceOffset(at point: CGPoint) -> Int? {
        guard let (fragment, local) = fragment(at: point), let (content, frame) = fragment.placedObject else { return nil }
        let location = page.storage.offset(from: page.storage.documentRange.location, to: fragment.rangeInElement.location)
        let inner = CGPoint(x: local.x - frame.minX, y: local.y - frame.minY)
        if let table = content as? TableContent {
            let offset = table.sourceOffset(at: inner, width: frame.width, scrolledTo: scrollOffset(of: fragment))
            return page.sourceOffset(ofBlockAt: location) + offset
        }
        return page.sourceOffset(at: inner, inObjectAt: location, content, width: frame.width)
    }

    func imageClick(at point: CGPoint) -> ImageClick? {
        guard let (fragment, local) = fragment(at: point) else { return nil }
        if let (content, frame) = fragment.placedObject, let table = content as? TableContent {
            let inner = CGPoint(x: local.x - frame.minX, y: local.y - frame.minY)
            return table.imageClick(at: inner, width: frame.width, scrolledTo: scrollOffset(of: fragment))
        }
        return fragment.imageClick(at: local)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if imageClick(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() }
    }

    func redraw(image source: String) {
        let origin = textContainerOrigin
        eachVisibleFragment { fragment, _ in
            guard fragment.shows(image: source) else { return }
            setNeedsDisplay(fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y))
        }
        for view in wideTables.values where view.content.imageSources.contains(source) { view.documentView?.needsDisplay = true }
    }
}

struct PageMargins: Equatable {
    let columnWidth: CGFloat
    let containerWidth: CGFloat
    let containerOrigin: CGFloat

    init(width: CGFloat, theme: Theme) {
        let gutter = theme.layout.gutter
        let full = theme.layout.columnWidth + 2 * gutter
        guard width < full else {
            columnWidth = theme.layout.columnWidth
            containerWidth = full
            containerOrigin = ((width - full) / 2).rounded(.down)
            return
        }
        let narrow = theme.layout.narrowWindow
        let narrowMargin = theme.layout.narrowMargin
        let share = min(max((width - narrow) / (full - narrow), 0), 1)
        let margin = (narrowMargin + share * (gutter - narrowMargin)).rounded()
        columnWidth = max(0, width - 2 * margin)
        containerWidth = columnWidth + 2 * gutter
        containerOrigin = margin - gutter
    }
}

final class FragmentProvider: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        BlockFragment(textElement: textElement, range: textElement.elementRange)
    }

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager, shouldBreakLineBefore location: any NSTextLocation, hyphenating: Bool
    ) -> Bool {
        guard let storage = textLayoutManager.textContentManager as? NSTextContentStorage, let text = storage.textStorage else {
            return true
        }
        let offset = storage.offset(from: storage.documentRange.location, to: location)
        guard offset > 0, offset < text.length,
            let code = text.attribute(.inlineCode, at: offset, effectiveRange: nil) as? InlineCodeStyle
        else { return true }
        let limit = code.style.unbrokenLength + 1
        let nearby = NSRange(location: max(0, offset - limit), length: min(text.length, offset + limit) - max(0, offset - limit))
        var run = NSRange()
        _ = text.attribute(.inlineCode, at: offset, longestEffectiveRange: &run, in: nearby)
        return run.location == offset || run.length >= limit
    }
}
