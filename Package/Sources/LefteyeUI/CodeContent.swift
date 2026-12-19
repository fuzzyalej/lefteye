import AppKit

final class CodeContent: BlockContent {
    let lines: [TypesetText]
    private let sources: [MappedText]
    private let panel: Panel
    private let insets: (left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat)

    var imageSources: [String] { [] }

    init(
        _ lines: [TypesetText], sources: [MappedText], panel: Panel,
        insets: (left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat)
    ) {
        self.lines = lines
        self.sources = sources
        self.panel = panel
        self.insets = insets
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        insets.top + insets.bottom + lines.reduce(0) { $0 + $1.height(forWidth: inner(width)) }
    }

    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick? { nil }
    func forgetImageSizes() {}

    func drawBackground(on canvas: Canvas) { panel.draw(on: canvas) }

    func draw(on canvas: Canvas) {
        eachLine(canvas.width) { canvas.draw(lines[$0], at: $1, in: $2) }
    }

    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int {
        var offset = sources[0].sourceOffset(at: 0)
        eachLine(width) { index, origin, frame in
            guard index == 0 || origin.y <= point.y else { return }
            offset = sources[index].sourceOffset(at: lines[index].index(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y), in: frame))
        }
        return offset
    }

    private func inner(_ width: CGFloat) -> CGFloat { max(1, width - insets.left - insets.right) }

    private func eachLine(_ width: CGFloat, _ body: (Int, CGPoint, TypesetText.Frame) -> Void) {
        let frame = TypesetText.Frame(width: inner(width))
        var y = insets.top
        for (index, line) in lines.enumerated() {
            body(index, CGPoint(x: insets.left, y: y), frame)
            y += line.height(forWidth: frame.width)
        }
    }
}
