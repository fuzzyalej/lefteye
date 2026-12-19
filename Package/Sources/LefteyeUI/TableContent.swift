import AppKit
import LefteyeCore

final class TableContent: BlockContent {
    struct Look {
        let table: Theme.Table
        let strongLine: NSColor
        let line: NSColor
        let headerFill: NSColor
        let stripe: NSColor
    }

    struct Cell {
        let text: TypesetText
        let rendered: RenderedBlock?
        let source: TableSource.Cell?
    }

    struct Row {
        let cells: [Cell]
        let source: TableSource.Row
    }

    struct Layout {
        let width: CGFloat
        let contentWidth: CGFloat
        let columns: [Range<CGFloat>]
        let rows: [Range<CGFloat>]
        let firstLines: [CGFloat]
        let height: CGFloat
        var scrollOffset: CGFloat = 0

        var isWide: Bool { contentWidth > width + 0.5 }
    }

    let rows: [Row]
    let look: Look
    let isRightToLeft: Bool
    let usesDefinitions: Bool
    private let source: TableSource
    private var cached: Layout?
    private var shrinksToFit = false

    private var table: Theme.Table { look.table }
    private var columnCount: Int { rows[0].cells.count }

    init(_ source: TableSource, rows: [Row], look: Look, isRightToLeft: Bool, usesDefinitions: Bool) {
        self.source = source
        self.rows = rows
        self.look = look
        self.isRightToLeft = isRightToLeft
        self.usesDefinitions = usesDefinitions
    }

    func alignment(ofColumn column: Int) -> TableSource.Alignment {
        source.alignment(ofColumn: column)
    }

    var imageSources: [String] {
        rows.flatMap(\.cells).flatMap { cell in
            cell.text.text.images(in: NSRange(location: 0, length: cell.text.text.length)).map(\.image.source)
        }
    }

    func forgetImageSizes() {
        cached = nil
        for cell in rows.flatMap(\.cells) { cell.text.forgetLines() }
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let layout = layout(forWidth: width)
        let scale = paperScale(layout)
        guard scale < 1 else { return layout.height }
        return (2 * table.lineOuter + (layout.height - 2 * table.lineOuter) * scale).rounded(.up)
    }

    func prepareForPaper(pageHeight: CGFloat) {
        shrinksToFit = true
    }

    func paperScale(_ layout: Layout) -> CGFloat {
        shrinksToFit && layout.isWide ? (layout.width - 2 * table.lineOuter) / layout.contentWidth : 1
    }

    func layout(forWidth width: CGFloat) -> Layout {
        if let cached, cached.width == width { return cached }
        let layout = makeLayout(width)
        cached = layout
        return layout
    }

    private func makeLayout(_ width: CGFloat) -> Layout {
        let inner = max(1, width - 2 * table.lineOuter)
        let widths = columnWidths(inner)
        var left: CGFloat = 0
        let columns = widths.map { width in
            defer { left += width }
            return left..<(left + width)
        }
        var top = table.lineTop
        var firstLines: [CGFloat] = []
        let tops = rows.enumerated().map { index, row in
            if index == 1 { top += table.lineHeader }
            if index > 1 { top += table.lineRow }
            let texts = row.cells.enumerated().map { column, cell in
                let width = widths[column] - padding(column).total
                return (first: cell.text.firstLineHeight(forWidth: width), height: cell.text.height(forWidth: width))
            }
            let first = texts.map(\.first).max() ?? table.lineHeight
            firstLines.append(first)
            let height = texts.map { ($0.height + (first - $0.first) / 2).roundedToHalf(.up) }.max() ?? table.lineHeight
            defer { top += height + 2 * table.cellPadY }
            return top..<(top + height + 2 * table.cellPadY)
        }
        top += rows.count == 1 ? table.lineHeader : table.lineBottom
        return Layout(
            width: width, contentWidth: max(inner, left), columns: columns, rows: tops, firstLines: firstLines,
            height: (top + 2 * table.lineOuter).rounded(.up))
    }

    private func columnWidths(_ available: CGFloat) -> [CGFloat] {
        let limits = ColumnWidths.Limits(
            shortColumn: table.shortColumn, scrollingColumn: table.scrollingColumn, longWordShare: table.longWordShare)
        let lines = (0..<columnCount).map { column in rows.map { $0.cells[column].text.fullWidth }.max() ?? 0 }
        let full = lines.enumerated().reduce(0) { $0 + $1.element + padding($1.offset).total }
        let columns = lines.enumerated().map { column, line in
            let word = full <= available ? line : rows.map { $0.cells[column].text.minimumWidth(imageWidth: table.shortColumn) }.max() ?? 0
            return ColumnWidths.Column(padding: padding(column).total, longestWord: min(line, word), longestLine: line)
        }
        return ColumnWidths(columns, available: available, limits: limits).widths
    }

    private func padding(_ column: Int) -> (start: CGFloat, end: CGFloat, total: CGFloat) {
        let start = column == 0 ? table.edgePad : table.lineColumn + table.cellPadX
        let end = column == columnCount - 1 ? table.edgePad : table.cellPadX
        return (start, end, start + end)
    }
}

extension TableContent {
    func drawBackground(on canvas: Canvas) {
        let layout = layout(forWidth: canvas.width)
        if table.lineOuter > 0 {
            let lines = Panel.Lines(top: table.lineOuter, end: table.lineOuter, bottom: table.lineOuter, start: table.lineOuter)
            Panel(start: 0, top: 0, bottom: 0, radius: table.radius, lines: lines, lineColor: look.line).draw(on: canvas)
        }
        if !layout.isWide {
            drawInnerBackground(on: inner(canvas, layout), layout)
        } else if paperScale(layout) < 1 {
            drawShrunk(on: canvas, layout) { drawInnerBackground(on: $0, layout) }
        }
    }

    func draw(on canvas: Canvas) {
        let layout = layout(forWidth: canvas.width)
        if !layout.isWide {
            drawInner(on: inner(canvas, layout), layout)
        } else if paperScale(layout) < 1 {
            drawShrunk(on: canvas, layout) { drawInner(on: $0, layout) }
        }
    }

    private func drawShrunk(on canvas: Canvas, _ layout: Layout, _ body: (Canvas) -> Void) {
        let outer = table.lineOuter
        let scale = paperScale(layout)
        let frame = CGRect(
            x: canvas.origin.x + outer, y: canvas.origin.y + outer, width: canvas.width - 2 * outer, height: canvas.height - 2 * outer)
        let context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: frame)
        context.translateBy(x: frame.minX, y: frame.minY)
        context.scaleBy(x: scale, y: scale)
        body(Canvas(context: context, origin: .zero, columnWidth: layout.contentWidth, height: layout.height - 2 * outer))
    }

    private func inner(_ canvas: Canvas, _ layout: Layout) -> Canvas {
        let outer = table.lineOuter
        return canvas.inset(left: outer, top: outer, width: layout.contentWidth, height: layout.height - 2 * outer)
    }

    func drawInnerBackground(on canvas: Canvas, _ layout: Layout) {
        let context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        if table.radius > 0 {
            let radius = min(max(0, table.radius - table.lineOuter), canvas.width / 2, canvas.height / 2)
            let frame = CGRect(x: canvas.origin.x, y: canvas.origin.y, width: canvas.width, height: canvas.height)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
        }
        for index in visibleRows(on: canvas, layout) {
            let row = layout.rows[index]
            if index == 0, table.headerFill {
                canvas.fillLine(x: 0, y: row.lowerBound, width: canvas.width, height: row.upperBound - row.lowerBound, look.headerFill)
            }
            if table.stripes, index % 2 == 1 {
                Panel(
                    start: 0, top: row.lowerBound, bottom: canvas.height - row.upperBound, radius: table.headerFill ? 0 : table.radius,
                    fill: look.stripe
                ).draw(on: canvas)
            }
            drawLines(around: index, on: canvas, layout)
            eachCell(row: index, layout, canvas.width) { canvas.drawBackground(of: $0.text, at: $1, in: $2) }
        }
    }

    func drawInner(on canvas: Canvas, _ layout: Layout) {
        for index in visibleRows(on: canvas, layout) {
            eachCell(row: index, layout, canvas.width) { canvas.draw($0.text, at: $1, in: $2) }
        }
    }

    private func drawLines(around index: Int, on canvas: Canvas, _ layout: Layout) {
        let row = layout.rows[index]
        let height = row.upperBound - row.lowerBound
        for column in layout.columns.dropFirst() {
            let x = isRightToLeft ? canvas.width - column.lowerBound - table.lineColumn : column.lowerBound
            canvas.fillLine(x: x, y: row.lowerBound, width: table.lineColumn, height: height, look.line)
        }
        if index == 0 {
            canvas.fillLine(x: 0, y: 0, width: canvas.width, height: table.lineTop, look.strongLine)
            canvas.fillLine(x: 0, y: row.upperBound, width: canvas.width, height: table.lineHeader, look.strongLine)
            return
        }
        if index > 1 {
            canvas.fillLine(x: 0, y: row.lowerBound - table.lineRow, width: canvas.width, height: table.lineRow, look.line)
        }
        if index == layout.rows.count - 1 {
            canvas.fillLine(x: 0, y: row.upperBound, width: canvas.width, height: table.lineBottom, look.strongLine)
        }
    }

    private func visibleRows(on canvas: Canvas, _ layout: Layout) -> Range<Int> {
        let visible = canvas.visibleHeights
        let reach = table.lineHeader + table.lineBottom + table.lineRow
        let first = layout.rows.partitioningIndex { $0.upperBound + reach >= visible.lowerBound }
        let end = layout.rows.partitioningIndex { $0.lowerBound - reach > visible.upperBound }
        return first..<max(first, end)
    }

    private func eachCell(row: Int, _ layout: Layout, _ width: CGFloat, _ body: (Cell, CGPoint, TypesetText.Frame) -> Void) {
        for column in rows[row].cells.indices where !rows[row].cells[column].text.isEmpty {
            let (origin, frame) = frame(row: row, column: column, layout, width)
            body(rows[row].cells[column], origin, frame)
        }
    }

    private func frame(row: Int, column: Int, _ layout: Layout, _ width: CGFloat) -> (CGPoint, TypesetText.Frame) {
        let padding = padding(column)
        let range = layout.columns[column]
        let textWidth = range.upperBound - range.lowerBound - padding.total
        let start = range.lowerBound + padding.start
        let x = isRightToLeft ? width - start - textWidth : start
        let alignment: TypesetText.Alignment =
            switch source.alignment(ofColumn: column) {
            case .start: .start
            case .center: .center
            case .left: isRightToLeft ? .end : .start
            case .right: isRightToLeft ? .start : .end
            }
        let first = rows[row].cells[column].text.firstLineHeight(forWidth: textWidth)
        let drop = ((layout.firstLines[row] - first) / 2).roundedToHalf()
        return (
            CGPoint(x: x, y: layout.rows[row].lowerBound + table.cellPadY + drop),
            TypesetText.Frame(width: textWidth, alignment: alignment, isMirrored: isRightToLeft)
        )
    }
}

extension TableContent {
    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int {
        sourceOffset(at: point, width: width, scrolledTo: nil)
    }

    func sourceOffset(at point: CGPoint, width: CGFloat, scrolledTo offset: CGFloat?) -> Int {
        let layout = layout(forWidth: width, scrolledTo: offset)
        let (row, column) = position(at: point, layout)
        let cell = rows[row].cells[column]
        guard let text = cell.source else { return source.sourceOffset(ofEndOf: rows[row].source) }
        guard let rendered = cell.rendered else { return source.sourceOffset(of: 0, in: text) }
        let inner = innerPoint(point, layout)
        let (origin, frame) = frame(row: row, column: column, layout, layout.contentWidth)
        let index = cell.text.index(at: CGPoint(x: inner.x - origin.x, y: inner.y - origin.y), in: frame)
        return source.sourceOffset(of: rendered.map.source(forDisplay: index), in: text)
    }

    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick? {
        imageClick(at: point, width: width, scrolledTo: nil)
    }

    func imageClick(at point: CGPoint, width: CGFloat, scrolledTo offset: CGFloat?) -> ImageClick? {
        let layout = layout(forWidth: width, scrolledTo: offset)
        let (row, column) = position(at: point, layout)
        let inner = innerPoint(point, layout)
        let (origin, frame) = frame(row: row, column: column, layout, layout.contentWidth)
        let local = CGPoint(x: inner.x - origin.x, y: inner.y - origin.y)
        let images = rows[row].cells[column].text.drawnLines(in: frame).flatMap(\.images)
        return images.contains { $0.frame.contains(local) && $0.image.isClickable } ? .all : nil
    }

    func baseline(row: Int, column: Int, width: CGFloat) -> CGFloat {
        let frame = cellFrame(row: row, column: column, width: width)
        let text = rows[row].cells[column].text
        let first = text.lines(forWidth: frame.width).first?.height ?? text.lineHeight
        return frame.minY + text.baseline + (first - text.lineHeight) / 2
    }

    func cellFrame(row: Int, column: Int, width: CGFloat, scrolledTo offset: CGFloat? = nil) -> CGRect {
        let layout = layout(forWidth: width, scrolledTo: offset)
        let (origin, frame) = frame(row: row, column: column, layout, layout.contentWidth)
        let height = layout.rows[row].upperBound - layout.rows[row].lowerBound - 2 * table.cellPadY
        return CGRect(
            x: origin.x + table.lineOuter - scrollOffset(layout), y: origin.y + table.lineOuter, width: frame.width, height: height)
    }

    private func layout(forWidth width: CGFloat, scrolledTo offset: CGFloat?) -> Layout {
        var layout = layout(forWidth: width)
        layout.scrollOffset = layout.isWide ? offset ?? startOffset(layout) : 0
        return layout
    }

    private func scrollOffset(_ layout: Layout) -> CGFloat {
        layout.scrollOffset
    }

    func startOffset(_ layout: Layout) -> CGFloat {
        isRightToLeft ? layout.contentWidth - (layout.width - 2 * table.lineOuter) : 0
    }

    private func innerPoint(_ point: CGPoint, _ layout: Layout) -> CGPoint {
        CGPoint(x: point.x - table.lineOuter + scrollOffset(layout), y: point.y - table.lineOuter)
    }

    private func position(at point: CGPoint, _ layout: Layout) -> (row: Int, column: Int) {
        let point = innerPoint(point, layout)
        let x = isRightToLeft ? layout.contentWidth - point.x : point.x
        let row = layout.rows.partitioningIndex { $0.upperBound > point.y }
        let column = layout.columns.partitioningIndex { $0.upperBound > x }
        return (min(row, rows.count - 1), min(column, columnCount - 1))
    }
}

extension RandomAccessCollection where Index == Int {
    func partitioningIndex(where isAfter: (Element) -> Bool) -> Int {
        var low = startIndex
        var high = endIndex
        while low < high {
            let middle = (low + high) / 2
            if isAfter(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
