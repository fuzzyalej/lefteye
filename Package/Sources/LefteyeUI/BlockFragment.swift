import AppKit

final class BlockFragment: NSTextLayoutFragment {
    let decoration: ParagraphDecoration?
    private let object: BlockAttachment?
    private let hasInlineImages: Bool
    private var knownTypesetter: ParagraphTypesetter?

    private var paragraph: NSAttributedString? { (textElement as? NSTextParagraph)?.attributedString }

    private var typesetter: ParagraphTypesetter? {
        guard let text = paragraph, let container = textLayoutManager?.textContainer else { return nil }
        let insets = hasInlineImages ? text.images(in: NSRange(location: 0, length: text.length)).first?.image.key.insets ?? 0 : 0
        let width = container.columnWidth - insets
        if let known = knownTypesetter, !hasInlineImages || known.imageWidth == width { return known }
        let typesetter = ParagraphTypesetter(text, imageWidth: width)
        knownTypesetter = typesetter
        return typesetter
    }

    override init(textElement: NSTextElement, range rangeInElement: NSTextRange?) {
        let text = (textElement as? NSTextParagraph)?.attributedString
        decoration = text.flatMap { $0.length > 0 ? $0.attribute(.decoration, at: 0, effectiveRange: nil) as? ParagraphDecoration : nil }
        object = text.flatMap { text in
            guard text.length > 0 else { return nil }
            return (text.attribute(.attachment, at: 0, effectiveRange: nil) ?? text.attribute(.object, at: 0, effectiveRange: nil)) as? BlockAttachment
        }
        hasInlineImages = object == nil && text?.hasImages == true
        super.init(textElement: textElement, range: rangeInElement)
    }

    required init?(coder: NSCoder) {
        decoration = nil
        object = nil
        hasInlineImages = false
        super.init(coder: coder)
    }

    override var topMargin: CGFloat { decoration?.topMargin ?? 0 }
    override var bottomMargin: CGFloat { decoration?.bottomMargin ?? 0 }
    override var leadingPadding: CGFloat { decoration?.leadingPadding ?? 0 }

    override var renderingSurfaceBounds: CGRect {
        let bounds = super.renderingSurfaceBounds
        guard let decoration, let container = textLayoutManager?.textContainer else { return bounds }
        let frame = layoutFragmentFrame
        let drawn = bounds.insetBy(dx: -decoration.overhang, dy: -decoration.baseline)
        let object = objectFrame.map { drawn.union($0) } ?? drawn
        guard !decoration.foreground.isEmpty else { return object }
        return object.union(CGRect(x: -frame.minX, y: 0, width: container.size.width, height: frame.height))
    }

    var ownHeight: CGFloat {
        guard let text = paragraph, text.length > 0,
            text.attribute(.precedesEmptyEnd, at: text.length - 1, effectiveRange: nil) != nil,
            let last = textLineFragments.last(where: { $0.characterRange.length > 0 })
        else { return layoutFragmentFrame.height }
        return last.typographicBounds.maxY + bottomMargin
    }

    private(set) lazy var hasBackground: Bool = {
        guard let decoration else { return false }
        if !decoration.background.isEmpty || object != nil || hasInlineImages { return true }
        guard let text = paragraph else { return false }
        var found = false
        text.enumerateAttribute(.inlineCode, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            guard value != nil else { return }
            found = true
            stop.pointee = true
        }
        return found
    }()

    func drawBackground(at point: CGPoint, in context: CGContext) {
        guard let decoration, let canvas = canvas(at: point, in: context) else { return }
        for ornament in decoration.background { ornament.draw(on: canvas) }
        if let object, let frame = objectFrame {
            object.content.drawBackground(on: Canvas(frame.offsetBy(dx: point.x, dy: point.y), in: context))
        } else {
            for line in lines(of: decoration) { line.drawBackground(at: point, in: context) }
        }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let decoration, let canvas = canvas(at: point, in: context) else {
            super.draw(at: point, in: context)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        if !decoration.hidesText {
            for line in lines(of: decoration) { line.draw(at: point, in: context) }
        }
        if let object, let frame = objectFrame {
            object.content.draw(on: Canvas(frame.offsetBy(dx: point.x, dy: point.y), in: context))
        }
        for ornament in decoration.foreground { ornament.draw(on: canvas) }
    }

    var objectFrame: CGRect? {
        guard let object, let container = textLayoutManager?.textContainer, let line = textLineFragments.first else { return nil }
        let left = container.lineFragmentPadding + object.left - layoutFragmentFrame.minX
        let width = object.width(in: container)
        return CGRect(x: left, y: line.typographicBounds.minY, width: width, height: object.content.height(forWidth: width))
    }

    var placedObject: (content: any BlockContent, frame: CGRect)? {
        guard let object, let frame = objectFrame else { return nil }
        return (object.content, frame)
    }

    func shows(image source: String) -> Bool {
        if let object { return object.content.imageSources.contains(source) }
        guard hasInlineImages, let text = paragraph else { return false }
        return text.images(in: NSRange(location: 0, length: text.length)).contains { $0.image.source == source }
    }

    func imageClick(at point: CGPoint) -> ImageClick? {
        if let (content, frame) = placedObject {
            return content.imageClick(at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY), width: frame.width)
        }
        guard hasInlineImages, let decoration else { return nil }
        let images = lines(of: decoration).flatMap(\.images)
        return images.contains { $0.frame.contains(point) && $0.image.isClickable } ? .all : nil
    }

    func isCheckbox(at point: CGPoint) -> Bool {
        guard let decoration, let container = textLayoutManager?.textContainer else { return false }
        let padding = container.lineFragmentPadding
        let columnWidth = container.size.width - 2 * padding
        return decoration.foreground.contains { ornament in
            guard let checkbox = ornament as? any CheckboxOrnament else { return false }
            let frame = checkbox.hitFrame(columnWidth: columnWidth)
            return frame.offsetBy(dx: padding - layoutFragmentFrame.minX, dy: 0).contains(point)
        }
    }

    private func canvas(at point: CGPoint, in context: CGContext) -> Canvas? {
        guard let container = textLayoutManager?.textContainer else { return nil }
        let frame = layoutFragmentFrame
        let padding = container.lineFragmentPadding
        return Canvas(
            context: context, origin: CGPoint(x: point.x - frame.minX + padding, y: point.y),
            columnWidth: container.size.width - 2 * padding, height: ownHeight)
    }

    func lines(of decoration: ParagraphDecoration) -> [DrawnTextLine] {
        guard let typesetter else { return [] }
        let rightEdge = decoration.padsWrappedCode
            ? textLayoutManager?.textContainer.map { $0.size.width - $0.lineFragmentPadding - decoration.rightInset - layoutFragmentFrame.minX } : nil
        return textLineFragments.filter { $0.characterRange.length > 0 && $0.characterRange.location < typesetter.text.length }
            .map { line in
                let growth = hasInlineImages ? max(0, line.typographicBounds.height - decoration.lineHeight) : 0
                let baseline = decoration.baseline + (growth / 2).roundedToHalf()
                return DrawnTextLine(line, baseline: baseline, typesetter: typesetter, padsCodeBefore: rightEdge)
            }
    }
}

extension Canvas {
    fileprivate init(_ frame: CGRect, in context: CGContext) {
        self.init(context: context, origin: frame.origin, columnWidth: frame.width, height: frame.height)
    }
}
