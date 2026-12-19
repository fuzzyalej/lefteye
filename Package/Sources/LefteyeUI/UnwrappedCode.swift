import AppKit

final class UnwrappedCode: BlockContent {
    struct Line {
        let text: TypesetText
        let start: Int
    }

    let lines: [Line]
    let lineHeight: CGFloat
    var scrollOffset: CGFloat = 0
    private let sourceOffset: (Int) -> Int

    var imageSources: [String] { [] }

    private(set) lazy var contentWidth = (lines.map(\.text.fullWidth).max() ?? 0).rounded(.up)

    init(_ lines: [Line], lineHeight: CGFloat, sourceOffset: @escaping (Int) -> Int) {
        self.lines = lines
        self.lineHeight = lineHeight
        self.sourceOffset = sourceOffset
    }

    func isWide(_ width: CGFloat) -> Bool { contentWidth > width + 0.5 }

    func height(forWidth width: CGFloat) -> CGFloat { CGFloat(lines.count) * lineHeight }

    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick? { nil }
    func forgetImageSizes() {}
    func drawBackground(on canvas: Canvas) {}

    func draw(on canvas: Canvas) {
        guard !isWide(canvas.width) else { return }
        drawLines(on: canvas)
    }

    func drawLines(on canvas: Canvas) {
        let frame = TypesetText.Frame(width: max(contentWidth, canvas.width))
        let visible = canvas.visibleHeights
        for (index, line) in lines.enumerated() {
            let top = CGFloat(index) * lineHeight
            guard top + lineHeight >= visible.lowerBound, top <= visible.upperBound else { continue }
            canvas.draw(line.text, at: CGPoint(x: 0, y: top), in: frame)
        }
    }

    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int {
        guard !lines.isEmpty else { return sourceOffset(0) }
        let index = min(max(0, Int((point.y / lineHeight).rounded(.down))), lines.count - 1)
        let line = lines[index]
        let x = point.x + (isWide(width) ? scrollOffset : 0)
        let frame = TypesetText.Frame(width: max(contentWidth, width))
        return sourceOffset(line.start + line.text.index(at: CGPoint(x: x, y: 0), in: frame))
    }
}

final class WideCodeView: NSScrollView {
    let content: UnwrappedCode

    init(_ content: UnwrappedCode) {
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
        documentView = WideCodeCanvas(content)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(codeDidScroll), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var scrollOffset: CGFloat { contentView.bounds.minX }

    func place(_ frame: CGRect) {
        if self.frame != frame { self.frame = frame }
        let size = CGSize(width: content.contentWidth, height: frame.height)
        if let canvas = documentView, canvas.frame.size != size {
            canvas.setFrameSize(size)
            canvas.needsDisplay = true
        }
        let shown = min(max(0, content.scrollOffset), max(0, size.width - frame.width))
        guard scrollOffset != shown else { return }
        contentView.scroll(to: CGPoint(x: shown, y: 0))
        reflectScrolledClipView(contentView)
    }

    @objc private func codeDidScroll(_ notification: Notification) {
        guard documentView?.frame.width ?? 0 > 0 else { return }
        content.scrollOffset = scrollOffset
    }

    override func scrollWheel(with event: NSEvent) {
        if SidewaysScroll.isSideways(event, wasSideways: &scrollsSideways) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }

    private var scrollsSideways = false
}

private final class WideCodeCanvas: NSView {
    private let content: UnwrappedCode

    init(_ content: UnwrappedCode) {
        self.content = content
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    private var textView: NSView? { enclosingScrollView?.superview }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        content.drawLines(on: Canvas(context: context, origin: .zero, columnWidth: bounds.width, height: bounds.height))
    }

    override func mouseDown(with event: NSEvent) { textView?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { textView?.rightMouseDown(with: event) }
}

enum SidewaysScroll {
    static func isSideways(_ event: NSEvent, wasSideways: inout Bool) -> Bool {
        if event.phase == .began || event.phase == .mayBegin || (event.phase == [] && event.momentumPhase == []) {
            wasSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        } else if event.phase == .changed, event.scrollingDeltaX == 0 || event.scrollingDeltaY == 0 {
            wasSideways = wasSideways && event.scrollingDeltaY == 0 || event.scrollingDeltaX != 0
        }
        return wasSideways
    }
}

extension PageTextView {
    func placeWideCode() {
        var wanted: [(code: UnwrappedCode, frame: CGRect)] = []
        let origin = textContainerOrigin
        eachVisibleFragment { fragment, _ in
            guard let (content, frame) = fragment.placedObject, let code = content as? UnwrappedCode, code.isWide(frame.width) else { return }
            let position = fragment.layoutFragmentFrame.origin
            wanted.append((code, frame.offsetBy(dx: position.x + origin.x, dy: position.y + origin.y)))
        }
        let placed = subviews.compactMap { $0 as? WideCodeView }
        for view in placed where !wanted.contains(where: { $0.code === view.content }) { view.removeFromSuperview() }
        for item in wanted {
            let view = placed.first { $0.content === item.code } ?? WideCodeView(item.code)
            if view.superview !== self { addSubview(view) }
            view.place(item.frame)
        }
    }

    var wideCodeViews: [WideCodeView] {
        subviews.compactMap { $0 as? WideCodeView }.sorted { $0.frame.minY < $1.frame.minY }
    }
}
