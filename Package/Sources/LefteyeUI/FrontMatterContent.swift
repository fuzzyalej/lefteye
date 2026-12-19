import AppKit

final class FrontMatterContent: BlockContent {
    struct Item {
        let label: TypesetText
        let value: TypesetText
        let whole: TypesetText
        let labelSource: MappedText
        let valueSource: MappedText
    }

    private struct Piece {
        let text: TypesetText
        let origin: CGPoint
        let frame: TypesetText.Frame
        let source: (Int) -> Int

        func moved(x: CGFloat, y: CGFloat) -> Piece {
            Piece(text: text, origin: CGPoint(x: origin.x + x, y: origin.y + y), frame: frame, source: source)
        }
    }

    private struct Layout {
        let width: CGFloat
        let pieces: [Piece]
        let height: CGFloat
    }

    let items: [Item]
    private let style: Theme.FrontMatter
    private let narrowWidth: CGFloat
    private let panel: Panel
    private var cached: Layout?

    var imageSources: [String] { [] }

    init(_ items: [Item], style: Theme.FrontMatter, narrowWidth: CGFloat, panel: Panel) {
        self.items = items
        self.style = style
        self.narrowWidth = narrowWidth
        self.panel = panel
    }

    func height(forWidth width: CGFloat) -> CGFloat { layout(width).height }
    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick? { nil }
    func forgetImageSizes() {}

    func drawBackground(on canvas: Canvas) { panel.draw(on: canvas) }

    func draw(on canvas: Canvas) {
        for piece in layout(canvas.width).pieces { canvas.draw(piece.text, at: piece.origin, in: piece.frame) }
    }

    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int {
        let pieces = layout(width).pieces
        func distance(to piece: Piece) -> CGFloat {
            let height = piece.text.height(forWidth: piece.frame.width)
            let textWidth = piece.text.lines(forWidth: piece.frame.width).map(\.width).max() ?? 0
            let x = max(piece.origin.x - point.x, point.x - piece.origin.x - textWidth, 0)
            let y = max(piece.origin.y - point.y, point.y - piece.origin.y - height, 0)
            return x + y * (width + 1)
        }
        guard let piece = pieces.min(by: { distance(to: $0) < distance(to: $1) }) else { return 0 }
        let local = CGPoint(x: point.x - piece.origin.x, y: point.y - piece.origin.y)
        return piece.source(piece.text.index(at: local, in: piece.frame))
    }

    private func layout(_ width: CGFloat) -> Layout {
        if let cached, cached.width == width { return cached }
        let top = style.lineOuter + style.lineTop + style.padY
        let left = style.lineOuter + style.padX
        let inner = max(1, width - 2 * left)
        let (pieces, bottom) =
            switch style.layout {
            case .row: flow(inner, left, top) { item, width in [wholePiece(item, width)] }
            case .stack: flow(inner, left, top) { item, width in stackedPieces(item, width) }
            case .grid: grid(inner, left, top)
            }
        let height = (bottom + style.padBottom + style.lineBottom + style.lineOuter).rounded(.up)
        let layout = Layout(width: width, pieces: pieces, height: height)
        cached = layout
        return layout
    }

    private func flow(_ width: CGFloat, _ left: CGFloat, _ top: CGFloat, _ pieces: (Item, CGFloat) -> [Piece]) -> ([Piece], CGFloat) {
        var placed: [Piece] = []
        var x: CGFloat = 0
        var y = top
        var rowHeight: CGFloat = 0
        for item in items {
            let pieces = pieces(item, width)
            let itemWidth = min(width, pieces.map(\.text.fullWidth).max() ?? 0)
            if x > 0, x + itemWidth > width {
                x = 0
                y += rowHeight + style.rowGap
                rowHeight = 0
            }
            placed += pieces.map { $0.moved(x: left + x, y: y) }
            rowHeight = max(rowHeight, pieces.map { $0.origin.y + $0.text.height(forWidth: $0.frame.width) }.max() ?? 0)
            x += itemWidth + style.columnGap
        }
        return (placed, y + rowHeight)
    }

    private func grid(_ width: CGFloat, _ left: CGFloat, _ top: CGFloat) -> ([Piece], CGFloat) {
        let widestLabel = items.map(\.label.fullWidth).max() ?? 0
        let neededWidth = widestLabel <= style.labelWidth ? style.labelWidth : (widestLabel + style.labelGap).rounded(.up)
        var count = width < narrowWidth ? 1 : max(1, style.columns)
        func cellWidth() -> CGFloat { (width - CGFloat(count - 1) * style.columnGap) / CGFloat(count) }
        let labelWidth = min(neededWidth, (width / 2).rounded())
        while count > 1, cellWidth() < 2 * labelWidth { count -= 1 }
        let cell = cellWidth()
        let valueWidth = max(1, cell - labelWidth)
        var placed: [Piece] = []
        var y = top
        for start in stride(from: 0, to: items.count, by: count) {
            var rowHeight = style.lineHeight
            for (column, item) in items[start..<min(items.count, start + count)].enumerated() {
                let x = left + CGFloat(column) * (cell + style.columnGap)
                let labelFrame = TypesetText.Frame(width: max(1, widestLabel <= style.labelWidth ? labelWidth : labelWidth - style.labelGap))
                let valueFrame = TypesetText.Frame(width: valueWidth)
                placed.append(piece(item.label, labelFrame, item.labelSource).moved(x: x, y: y))
                placed.append(piece(item.value, valueFrame, item.valueSource).moved(x: x + labelWidth, y: y))
                rowHeight = max(rowHeight, item.label.height(forWidth: labelFrame.width), item.value.height(forWidth: valueWidth))
            }
            y += rowHeight + style.rowGap
        }
        return (placed, y - style.rowGap)
    }

    private func wholePiece(_ item: Item, _ width: CGFloat) -> Piece {
        let labelLength = item.labelSource.offsets.count
        return Piece(text: item.whole, origin: .zero, frame: TypesetText.Frame(width: width)) { index in
            index < labelLength ? item.labelSource.sourceOffset(at: index) : item.valueSource.sourceOffset(at: index - labelLength)
        }
    }

    private func stackedPieces(_ item: Item, _ width: CGFloat) -> [Piece] {
        let frame = TypesetText.Frame(width: width)
        let labelHeight = item.label.height(forWidth: width)
        return [piece(item.label, frame, item.labelSource), piece(item.value, frame, item.valueSource).moved(x: 0, y: labelHeight)]
    }

    private func piece(_ text: TypesetText, _ frame: TypesetText.Frame, _ source: MappedText) -> Piece {
        Piece(text: text, origin: .zero, frame: frame) { source.sourceOffset(at: $0) }
    }
}
