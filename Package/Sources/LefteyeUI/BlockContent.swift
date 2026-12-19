import AppKit

protocol BlockContent: AnyObject {
    var imageSources: [String] { get }

    func height(forWidth width: CGFloat) -> CGFloat
    func drawBackground(on canvas: Canvas)
    func draw(on canvas: Canvas)
    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int
    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick?
    func forgetImageSizes()
    func prepareForPaper(pageHeight: CGFloat)
}

extension BlockContent {
    func prepareForPaper(pageHeight: CGFloat) {}
}

enum ImageClick: Equatable {
    case one(String)
    case all
}

final class BlockAttachment: NSTextAttachment {
    let content: any BlockContent
    let left: CGFloat
    let right: CGFloat

    init(_ content: any BlockContent, left: CGFloat, right: CGFloat) {
        self.content = content
        self.left = left
        self.right = right
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func width(in container: NSTextContainer) -> CGFloat {
        max(1, container.columnWidth - left - right)
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?,
        proposedLineFragment: CGRect, position: CGPoint
    ) -> CGRect {
        let width = textContainer.map(width) ?? max(1, proposedLineFragment.width)
        return CGRect(x: 0, y: -1, width: width, height: max(2, content.height(forWidth: width)))
    }

    override func image(
        for bounds: CGRect, attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?
    ) -> NSImage? { nil }
}

extension Canvas {
    var width: CGFloat { columnWidth }

    var visibleHeights: ClosedRange<CGFloat> {
        let clip = context.boundingBoxOfClipPath
        guard !clip.isNull, !clip.isInfinite else { return 0...height }
        return (clip.minY - origin.y)...max(clip.minY - origin.y, clip.maxY - origin.y)
    }

    func inset(left: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> Canvas {
        Canvas(context: context, origin: CGPoint(x: origin.x + left, y: origin.y + top), columnWidth: width, height: height)
    }

    func fillLine(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, _ color: NSColor) {
        guard width > 0, height > 0 else { return }
        let top = context.snapped(origin.y + y)
        let bottom = max(context.snapped(origin.y + y + height), top + context.onePixel)
        color.setFill()
        context.fill(CGRect(x: origin.x + x, y: top, width: width, height: bottom - top))
    }

    func draw(_ text: TypesetText, at point: CGPoint, in frame: TypesetText.Frame) {
        let origin = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
        for line in text.drawnLines(in: frame) { line.draw(at: origin, in: context) }
    }

    func drawBackground(of text: TypesetText, at point: CGPoint, in frame: TypesetText.Frame) {
        let origin = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
        for line in text.drawnLines(in: frame) { line.drawBackground(at: origin, in: context) }
    }
}

extension CGContext {
    var onePixel: CGFloat {
        let pixels = abs(convertToDeviceSpace(CGSize(width: 1, height: 1)).height)
        return pixels > 0 ? 1 / pixels : 1
    }
}
