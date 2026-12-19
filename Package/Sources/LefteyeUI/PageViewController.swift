import AppKit
import LefteyeCore

public final class PageViewController: NSViewController {
    let model: PageModel
    let page: AttributedPage
    let baseURL: URL?
    let textView: PageTextView
    let scrollView = NSScrollView()
    let finder: PageFinder
    private let titleLine = NSBox()
    var baseTheme: Theme
    var zoom = Zoom.standard
    var appliedOptions = PageOptions()

    public var theme: Theme {
        get { baseTheme }
        set {
            baseTheme = newValue
            page.images.dimming = options.dimming
            restyle()
        }
    }

    public convenience init(model: PageModel, theme: Theme, baseURL: URL?, imageLoader: (any ImageLoader)? = nil) {
        let images = imageLoader.map { ImageStore(folder: baseURL, loader: $0) } ?? ImageStore(folder: baseURL)
        self.init(model: model, theme: theme, baseURL: baseURL, images: images)
    }

    init(model: PageModel, theme: Theme, baseURL: URL?, images: ImageStore) {
        self.model = model
        self.baseURL = baseURL
        baseTheme = theme
        page = AttributedPage(model: model, theme: theme, images: images)
        textView = PageTextView(page: page, model: model)
        textView.baseURL = baseURL
        finder = PageFinder(textView: textView, container: scrollView)
        textView.finder = finder
        super.init(nibName: nil, bundle: nil)
        images.onChange = { [weak self] change in self?.show(change) }
        page.isComposing = { [weak textView] in textView?.hasMarkedText() ?? false }
        textView.startLoading()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: standardSize))
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.backgroundColor = page.color(.page)
        textView.frame = NSRect(origin: .zero, size: scrollView.contentSize)
        textView.minSize = NSSize(width: 0, height: scrollView.contentSize.height)
        scrollView.documentView = textView
        view.addSubview(scrollView)
        addTitleLine()
        textView.useEditing(options)
        page.images.dimming = options.dimming
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView)
        Task { textView.settleHeight() }
    }

    var standardSize: NSSize {
        let layout = page.theme.layout
        let scroller =
            NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let width = layout.columnWidth + 2 * layout.gutter + scroller
        return NSSize(width: width, height: width)
    }

    func close() {
        textView.close()
        page.images.close()
    }

    func apply(_ changes: [PageChange], around sourceRange: Range<Int>? = nil) {
        textView.show(changes, around: sourceRange)
    }

    private func show(_ change: ImageChange) {
        guard change.changesSize else { return textView.redraw(image: change.source) }
        keepingTopExactlyInPlace { page.refreshSize(ofImage: change.source) }
        textView.redrawBackground()
    }

    private func addTitleLine() {
        titleLine.boxType = .custom
        titleLine.borderWidth = 0
        titleLine.autoresizingMask = [.width, .minYMargin]
        titleLine.isHidden = true
        styleTitleLine()
        view.addSubview(titleLine)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(pageDidScroll), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    private func styleTitleLine() {
        titleLine.fillColor = page.color(.windowLine)
        let height = page.theme.window.lineWidth
        titleLine.frame = NSRect(x: 0, y: view.bounds.maxY - height, width: view.bounds.width, height: height)
    }

    @objc private func pageDidScroll(_ notification: Notification) {
        titleLine.isHidden = scrollView.contentView.bounds.minY <= 0
    }
}

extension PageViewController: FindCommands {
    @objc public func toggleSearchingMarkdownSource(_ sender: Any?) {
        finder.searchesSource.toggle()
    }
}

extension PageViewController: NSMenuItemValidation {
    @objc public func makeTextBigger(_ sender: Any?) { use(zoom.bigger) }
    @objc public func makeTextSmaller(_ sender: Any?) { use(zoom.smaller) }
    @objc public func makeTextStandardSize(_ sender: Any?) { use(appliedOptions.textSize.zoom) }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(makeTextBigger): return !textView.hasMarkedText() && zoom != zoom.bigger
        case #selector(makeTextSmaller): return !textView.hasMarkedText() && zoom != zoom.smaller
        case #selector(makeTextStandardSize): return !textView.hasMarkedText() && zoom != appliedOptions.textSize.zoom
        case #selector(toggleSearchingMarkdownSource(_:)):
            menuItem.state = finder.searchesSource ? .on : .off
            return true
        default: return true
        }
    }

    private func use(_ zoom: Zoom) {
        guard zoom != self.zoom, !textView.hasMarkedText() else { return }
        self.zoom = zoom
        restyle()
    }

    func restyle() {
        textView.prepareForRestyle()
        let selection = textView.sourceSelection
        keepingTopLineInPlace {
            textView.forgetAllDistantLayout()
            page.use(effectiveTheme)
            textView.useTheme()
            textView.select(source: selection)
            textView.settleHeight()
        }
        guard isViewLoaded else { return }
        scrollView.backgroundColor = page.color(.page)
        styleTitleLine()
    }

    private func keepingTopLineInPlace(_ change: () -> Void) {
        guard isViewLoaded, let layoutManager = textView.textLayoutManager else { return change() }
        guard textView.canSettleHeight else { return textView.keepingTopLine(change) }
        let top = scrollView.contentView.bounds.minY - textView.textContainerOrigin.y
        guard top > 0, let anchor = TopAnchor(at: top, in: layoutManager, storage: page.storage, laysOutEverything: true) else { return change() }
        change()
        guard let y = anchor.position(in: layoutManager, storage: page.storage) else { return }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: (y + textView.textContainerOrigin.y).rounded()))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func keepingTopExactlyInPlace(_ change: () -> Void) {
        guard let layoutManager = textView.textLayoutManager, textView.canSettleHeight else { return keepingTopInPlace(change) }
        let top = scrollView.contentView.bounds.minY - textView.textContainerOrigin.y
        guard top > 0, let fragment = fragment(around: top, in: layoutManager) else { return change() }
        let location = fragment.rangeInElement.location
        let end = fragment.rangeInElement.endLocation
        let offset = top - fragment.layoutFragmentFrame.minY
        change()
        layoutManager.ensureLayout(for: NSTextRange(location: page.storage.documentRange.location, end: end) ?? page.storage.documentRange)
        guard let moved = layoutManager.textLayoutFragment(for: location)?.layoutFragmentFrame else { return }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: (moved.minY + offset + textView.textContainerOrigin.y).rounded()))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func fragment(around y: CGFloat, in layoutManager: NSTextLayoutManager) -> NSTextLayoutFragment? {
        let middle = (layoutManager.textContainer?.size.width ?? 0) / 2
        layoutManager.ensureLayout(for: CGRect(x: 0, y: 0, width: middle * 2, height: y + 1))
        return layoutManager.textLayoutFragment(for: CGPoint(x: middle, y: y))
    }

    private func keepingTopInPlace(_ change: () -> Void) {
        guard let layoutManager = textView.textLayoutManager else { return change() }
        let origin = textView.textContainerOrigin
        let visible = scrollView.contentView.bounds.minY
        let top = CGPoint(x: origin.x, y: max(0, visible - origin.y))
        guard visible > origin.y, let fragment = layoutManager.textLayoutFragment(for: top) else { return change() }
        let location = fragment.rangeInElement.location
        let share = (top.y - fragment.layoutFragmentFrame.minY) / max(1, fragment.layoutFragmentFrame.height)
        change()
        layoutManager.textViewportLayoutController.relocateViewport(to: location)
        layoutManager.ensureLayout(for: NSTextRange(location: location))
        guard let moved = layoutManager.textLayoutFragment(for: location)?.layoutFragmentFrame else { return }
        let y = moved.minY + share * moved.height + textView.textContainerOrigin.y
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y.rounded()))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

struct Zoom: Hashable, Sendable {
    static let scales: [CGFloat] = [0.75, 0.85, 1, 1.15, 1.3, 1.5, 1.75, 2, 2.5, 3]
    static let standard = Zoom(index: 2)

    let index: Int

    var scale: CGFloat { Self.scales[index] }
    var bigger: Zoom { Zoom(index: min(index + 1, Self.scales.count - 1)) }
    var smaller: Zoom { Zoom(index: max(index - 1, 0)) }
}
