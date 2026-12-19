import AppKit

struct Canvas {
    let context: CGContext
    let origin: CGPoint
    let columnWidth: CGFloat
    let height: CGFloat

    func rect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: origin.x + x, y: origin.y + y, width: width, height: height)
    }

    func x(start: CGFloat, width: CGFloat, isMirrored: Bool) -> CGFloat {
        isMirrored ? columnWidth - start - width : start
    }
}

protocol Ornament {
    func draw(on canvas: Canvas)
}

struct Panel: Ornament {
    struct Lines: Equatable {
        var top: CGFloat = 0
        var end: CGFloat = 0
        var bottom: CGFloat = 0
        var start: CGFloat = 0

        var isFrame: Bool { top > 0 && top == end && end == bottom && bottom == start }
        var isEmpty: Bool { self == Lines() }
    }

    var start: CGFloat
    var end: CGFloat = 0
    var isMirrored = false
    var width: CGFloat?
    var height: CGFloat?
    var top: CGFloat?
    var bottom: CGFloat?
    var radius: CGFloat = 0
    var roundsEnd = true
    var fill: NSColor?
    var lines = Lines()
    var lineColor: NSColor?

    func clipped(isFirst: Bool, isLast: Bool) -> Panel? {
        if height != nil, top == nil ? !isLast : !isFirst { return nil }
        var panel = self
        if !isFirst { panel.top = nil }
        if !isLast { panel.bottom = nil }
        return panel
    }

    func draw(on canvas: Canvas) {
        let rect = frame(on: canvas)
        guard rect.width > 0, rect.height > 0 else { return }
        if let fill {
            fill.setFill()
            canvas.context.addPath(outline(rect))
            canvas.context.fillPath()
        }
        if let lineColor, !lines.isEmpty { drawLines(lineColor, in: rect, canvas.context) }
    }

    private func frame(on canvas: Canvas) -> CGRect {
        let width = width ?? canvas.columnWidth - start - end
        let x = canvas.x(start: start, width: width, isMirrored: isMirrored)
        let start = top ?? (height.map { canvas.height - (bottom ?? 0) - $0 } ?? 0)
        let end = height.map { start + $0 } ?? canvas.height - (bottom ?? 0)
        let upper = canvas.context.snapped(canvas.origin.y + start)
        let lower = canvas.context.snapped(canvas.origin.y + end)
        return CGRect(x: canvas.origin.x + x, y: upper, width: width, height: lower - upper)
    }

    private func outline(_ rect: CGRect) -> CGPath {
        guard radius > 0 else { return CGPath(rect: rect, transform: nil) }
        let isWhole = height != nil || (top != nil && bottom != nil)
        guard !isWhole || !roundsEnd else {
            let radius = min(radius, rect.width / 2, rect.height / 2)
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        let radius = min(radius, rect.width / 2)
        let upper = top == nil ? 0 : radius
        let lower = bottom == nil ? 0 : radius
        let left = roundsEnd || !isMirrored ? CGFloat(1) : 0
        let right = roundsEnd || isMirrored ? CGFloat(1) : 0
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - lower * left))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.midX, y: rect.minY), radius: upper * left)
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.midY), radius: upper * right)
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: lower * right)
        path.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.midY), radius: lower * left)
        path.closeSubpath()
        return path
    }

    private func drawLines(_ color: NSColor, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        if lines.isFrame {
            var frame = rect
            if top == nil { frame = frame.extended(upBy: radius + lines.top) }
            if bottom == nil { frame = frame.extended(downBy: radius + lines.bottom) }
            let inset = lines.top / 2
            let corner = max(0, radius - inset)
            color.setStroke()
            context.setLineWidth(lines.top)
            context.addPath(
                CGPath(roundedRect: frame.insetBy(dx: inset, dy: inset), cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.strokePath()
            return
        }
        color.setFill()
        if top != nil { context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: lines.top)) }
        if bottom != nil {
            context.fill(CGRect(x: rect.minX, y: rect.maxY - lines.bottom, width: rect.width, height: lines.bottom))
        }
        let sides = isMirrored ? (left: lines.end, right: lines.start) : (left: lines.start, right: lines.end)
        context.fill(CGRect(x: rect.minX, y: rect.minY, width: sides.left, height: rect.height))
        context.fill(CGRect(x: rect.maxX - sides.right, y: rect.minY, width: sides.right, height: rect.height))
    }
}

extension CGRect {
    fileprivate func extended(upBy distance: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY - distance, width: width, height: height + distance)
    }

    fileprivate func extended(downBy distance: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY, width: width, height: height + distance)
    }
}

struct Label: Ornament {
    enum Anchor {
        case start(CGFloat)
        case end(CGFloat)
        case trailing(CGFloat)
    }

    let text: NSAttributedString
    let anchor: Anchor
    let baseline: CGFloat
    var maximumEnd: CGFloat?
    var isMirrored = false

    func draw(on canvas: Canvas) {
        var width = text.size().width
        let start =
            switch anchor {
            case .start(let start): start
            case .end(let end): end - width
            case .trailing(let inset): canvas.columnWidth - inset - width
            }
        let available = maximumEnd.map { max(0, canvas.columnWidth - $0 - start) }
        width = min(width, available ?? width)
        let x = canvas.x(start: start, width: width, isMirrored: isMirrored)
        let origin = CGPoint(x: canvas.origin.x + x, y: canvas.context.snapped(canvas.origin.y + baseline))
        text.draw(atBaseline: origin, maximumWidth: available)
    }
}

extension NSAttributedString {
    func draw(atBaseline origin: CGPoint, maximumWidth: CGFloat?) {
        guard let maximumWidth, size().width > maximumWidth, length > 0,
            let font = attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        else {
            draw(with: CGRect(origin: origin, size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 0)), options: [], context: nil)
            return
        }
        let truncated = NSMutableAttributedString(attributedString: self)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        truncated.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: length))
        let rect = CGRect(x: origin.x, y: origin.y - font.ascender, width: maximumWidth, height: size().height)
        truncated.draw(with: rect, options: .usesLineFragmentOrigin, context: nil)
    }
}

struct Icon: Ornament {
    let symbol: String
    let size: CGFloat
    let pointSize: CGFloat
    let weight: NSFont.Weight
    let color: NSColor
    let start: CGFloat
    let top: CGFloat
    let isMirrored: Bool

    func draw(on canvas: Canvas) {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else {
            return
        }
        let x = canvas.x(start: start + (size - image.size.width) / 2, width: image.size.width, isMirrored: isMirrored)
        let target = canvas.rect(x: x, y: top + (size - image.size.height) / 2, width: image.size.width, height: image.size.height)
        canvas.context.saveGState()
        canvas.context.beginTransparencyLayer(in: target, auxiliaryInfo: nil)
        image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        color.setFill()
        target.fill(using: .sourceIn)
        canvas.context.endTransparencyLayer()
        canvas.context.restoreGState()
    }
}
