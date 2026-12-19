import AppKit

final class HTMLLinesContent: BlockContent {
    private struct Placed {
        let image: InlineImage
        let frame: CGRect
    }

    let lines: [[InlineImage]]
    private let gap: CGFloat
    private let lineHeight: CGFloat
    private let isCentered: Bool
    private let isMirrored: Bool
    private var cached: (width: CGFloat, placed: [Placed], rowTops: [CGFloat], height: CGFloat)?

    init(_ lines: [[InlineImage]], gap: CGFloat, lineHeight: CGFloat, isCentered: Bool, isMirrored: Bool) {
        self.lines = lines
        self.gap = gap
        self.lineHeight = lineHeight
        self.isCentered = isCentered
        self.isMirrored = isMirrored
    }

    var imageSources: [String] { lines.flatMap { $0.map(\.source) } }

    func forgetImageSizes() { cached = nil }

    func prepareForPaper(pageHeight: CGFloat) {
        for image in lines.joined() { image.paperHeight = pageHeight }
        cached = nil
    }

    func rowTops(forWidth width: CGFloat) -> [CGFloat] { layout(width).rowTops }

    func height(forWidth width: CGFloat) -> CGFloat { layout(width).height }

    func drawBackground(on canvas: Canvas) {
        for frame in visibleFrames(on: canvas) { frame.image.drawBackground(in: frame.frame, canvas.context) }
    }

    func draw(on canvas: Canvas) {
        for frame in visibleFrames(on: canvas) { frame.image.draw(in: frame.frame, canvas.context) }
    }

    private func visibleFrames(on canvas: Canvas) -> [Placed] {
        let clip = canvas.context.boundingBoxOfClipPath
        return layout(canvas.width).placed.compactMap { item in
            let frame = item.frame.offsetBy(dx: canvas.origin.x, dy: canvas.origin.y)
            guard clip.isNull || clip.isInfinite || frame.intersects(clip) else { return nil }
            return Placed(image: item.image, frame: frame)
        }
    }

    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int { 0 }

    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick? {
        layout(width).placed.contains { $0.frame.contains(point) && $0.image.isClickable } ? .all : nil
    }

    private func layout(_ width: CGFloat) -> (width: CGFloat, placed: [Placed], rowTops: [CGFloat], height: CGFloat) {
        if let cached, cached.width == width { return cached }
        var placed: [Placed] = []
        var rowTops: [CGFloat] = []
        var top: CGFloat = 0
        for line in lines {
            var rows: [[(InlineImage, CGSize)]] = [[]]
            var used: CGFloat = 0
            for image in line {
                let size = image.size(inWidth: width)
                if !rows[rows.count - 1].isEmpty, used + gap + size.width > width {
                    rows.append([])
                    used = 0
                }
                used += (rows[rows.count - 1].isEmpty ? 0 : gap) + size.width
                rows[rows.count - 1].append((image, size))
            }
            for row in rows {
                rowTops.append(top)
                let rowWidth = row.reduce(0) { $0 + $1.1.width } + gap * CGFloat(max(0, row.count - 1))
                let rowHeight = max(lineHeight, row.map(\.1.height).max() ?? 0)
                let free = width - rowWidth
                var x = isCentered ? (free / 2).rounded() : isMirrored ? free : 0
                for (image, size) in row {
                    let frame = CGRect(x: x, y: top + ((rowHeight - size.height) / 2).roundedToHalf(), width: size.width, height: size.height)
                    placed.append(Placed(image: image, frame: frame))
                    x += size.width + gap
                }
                top += rowHeight
            }
        }
        let result = (width, placed, rowTops, top.rounded(.up))
        cached = result
        return result
    }
}
