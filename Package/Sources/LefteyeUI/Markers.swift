import AppKit

struct BulletMarker: Ornament {
    let shape: Theme.List.Bullet
    let size: CGFloat
    let lineWidth: CGFloat
    let color: NSColor
    let end: CGFloat
    let center: CGFloat
    let isMirrored: Bool

    func draw(on canvas: Canvas) {
        let context = canvas.context
        let x = canvas.x(start: end - size, width: size, isMirrored: isMirrored)
        let rect = canvas.rect(x: x, y: center - size / 2, width: size, height: size)
        color.setFill()
        color.setStroke()
        context.setLineWidth(lineWidth)
        switch shape {
        case .disc: context.fillEllipse(in: rect)
        case .ring: context.strokeEllipse(in: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
        case .square: context.fill(rect)
        case .dash: context.fill(rect.insetBy(dx: 0, dy: (size - lineWidth) / 2))
        case .plus:
            context.fill(rect.insetBy(dx: 0, dy: (size - lineWidth) / 2))
            context.fill(rect.insetBy(dx: (size - lineWidth) / 2, dy: 0))
        }
    }
}

struct CheckboxMarker: Ornament {
    let style: Theme.Checkbox
    let isDone: Bool
    let line: NSColor
    let fill: NSColor
    let mark: NSColor
    let end: CGFloat
    let center: CGFloat
    let isMirrored: Bool

    func draw(on canvas: Canvas) {
        let context = canvas.context
        let x = canvas.x(start: end - style.size, width: style.size, isMirrored: isMirrored)
        let rect = canvas.rect(x: x, y: center - style.size / 2, width: style.size, height: style.size)
        let inset = style.lineWidth / 2
        let box = rect.insetBy(dx: inset, dy: inset)
        let radius = style.shape == .circle ? box.width / 2 : min(max(0, style.radius - inset), box.width / 2)
        let outline = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        line.setStroke()
        fill.setFill()
        context.setLineWidth(style.lineWidth)
        context.addPath(outline)
        context.drawPath(using: isDone ? .fillStroke : .stroke)
        guard isDone else { return }
        mark.setStroke()
        context.setLineWidth(style.markWidth)
        for stroke in style.markLines {
            context.addLines(between: stroke.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        }
        context.strokePath()
    }
}

struct RuleMarker: Ornament {
    let style: Theme.Rule
    let color: NSColor
    let top: CGFloat
    let left: CGFloat
    let right: CGFloat

    func draw(on canvas: Canvas) {
        let available = canvas.columnWidth - left - right
        color.setFill()
        switch style.shape {
        case .line:
            let width = min(style.width ?? available, available)
            let rect = canvas.rect(x: left + offset(of: width, in: available), y: top, width: width, height: style.lineWidth)
            let radius = min(style.radius, rect.width / 2, rect.height / 2)
            canvas.context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            canvas.context.fillPath()
        case .dots:
            let step = style.dotSize + style.dotGap
            let start = left + offset(of: step * CGFloat(style.dotCount) - style.dotGap, in: available)
            for dot in 0..<style.dotCount {
                let x = start + step * CGFloat(dot)
                canvas.context.fillEllipse(in: canvas.rect(x: x, y: top, width: style.dotSize, height: style.dotSize))
            }
        }
    }

    private func offset(of width: CGFloat, in available: CGFloat) -> CGFloat {
        style.align == .center ? ((available - width) / 2).rounded() : 0
    }
}

extension Theme.List {
    func bullet(atLevel level: Int) -> Bullet {
        bullets[min(level, bullets.count - 1)]
    }

    func lineWidth(of bullet: Bullet) -> CGFloat {
        switch bullet {
        case .ring: ringWidth
        case .dash, .plus: dashWidth
        case .disc, .square: 0
        }
    }
}
