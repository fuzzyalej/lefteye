import AppKit

final class WideTableView: NSScrollView {
    let content: TableContent
    private var scrollsSideways = false
    var onScroll: (@MainActor (CGFloat) -> Void)?

    var scrollOffset: CGFloat { contentView.bounds.minX }

    init(_ content: TableContent) {
        self.content = content
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = true
        hasVerticalScroller = false
        scrollerStyle = .overlay
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .allowed
        automaticallyAdjustsContentInsets = false
        usesPredominantAxisScrolling = true
        documentView = WideTableCanvas(content)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(tableDidScroll), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func place(_ frame: CGRect, _ layout: TableContent.Layout, offset: CGFloat?) {
        let outer = content.look.table.lineOuter
        let inner = frame.insetBy(dx: outer, dy: outer)
        let size = CGSize(width: layout.contentWidth, height: inner.height)
        let wanted = offset ?? content.startOffset(layout)
        if self.frame != inner { self.frame = inner }
        if let canvas = documentView as? WideTableCanvas, canvas.frame.size != size || canvas.layoutWidth != layout.width {
            canvas.layoutWidth = layout.width
            canvas.setFrameSize(size)
            canvas.needsDisplay = true
        }
        let shown = min(max(0, wanted), max(0, size.width - inner.width))
        guard scrollOffset != wanted, scrollOffset != shown else { return }
        contentView.scroll(to: CGPoint(x: shown, y: 0))
        reflectScrolledClipView(contentView)
    }

    @objc private func tableDidScroll(_ notification: Notification) {
        guard documentView?.frame.width ?? 0 > 0 else { return }
        onScroll?(scrollOffset)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || event.phase == .mayBegin || (event.phase == [] && event.momentumPhase == []) {
            scrollsSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        } else if event.phase == .changed, event.scrollingDeltaX == 0 || event.scrollingDeltaY == 0 {
            scrollsSideways = scrollsSideways && event.scrollingDeltaY == 0 || event.scrollingDeltaX != 0
        }
        if scrollsSideways { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

private final class WideTableCanvas: NSView {
    private let content: TableContent
    var layoutWidth: CGFloat = 0

    init(_ content: TableContent) {
        self.content = content
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    private var textView: NSView? { enclosingScrollView?.superview }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let layout = content.layout(forWidth: layoutWidth)
        let canvas = Canvas(context: context, origin: .zero, columnWidth: bounds.width, height: bounds.height)
        content.drawInnerBackground(on: canvas, layout)
        content.drawInner(on: canvas, layout)
    }

    override func mouseDown(with event: NSEvent) { textView?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { textView?.rightMouseDown(with: event) }
}
