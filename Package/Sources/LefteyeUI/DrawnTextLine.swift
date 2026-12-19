import AppKit

struct DrawnTextLine {
    private let line: NSTextLineFragment?
    private let top: CGFloat
    private let height: CGFloat
    private let baseline: CGFloat
    private let text: NSAttributedString
    private let range: NSRange
    private let typesetter: ParagraphTypesetter
    private let typesetLine: TypesetLine
    private let glyphOrigin: CGFloat
    private let padsWrappedCode: Bool

    init(_ line: NSTextLineFragment, baseline: CGFloat, typesetter: ParagraphTypesetter, padsCodeBefore rightEdge: CGFloat?) {
        self.line = line
        self.typesetter = typesetter
        let bounds = line.typographicBounds
        top = bounds.minY
        height = bounds.height
        self.baseline = bounds.minY + baseline
        text = line.attributedString
        range = line.characterRange
        typesetLine = TypesetLine(typesetter, range)
        padsWrappedCode = rightEdge != nil
        let direction = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        let code = text.attribute(.inlineCode, at: range.location, effectiveRange: nil) as? InlineCodeStyle
        var inset: CGFloat = 0
        if let rightEdge, let code, range.location > 0, direction?.baseWritingDirection != .rightToLeft {
            let visible = NSRange(location: range.location, length: range.length).trimmingBlanks(in: text.string as NSString)
            let end = typesetLine.glyphs(in: visible).map(\.right).max() ?? 0
            inset = min(code.style.padX, max(0, rightEdge - bounds.minX - end))
        }
        glyphOrigin = bounds.minX + line.glyphOrigin.x + inset
    }

    init(
        _ range: NSRange, of typesetter: ParagraphTypesetter, left: CGFloat, top: CGFloat, height: CGFloat, baseline: CGFloat, inset: CGFloat
    ) {
        line = nil
        self.typesetter = typesetter
        self.top = top
        self.height = height
        self.baseline = top + baseline
        text = typesetter.text
        self.range = range
        typesetLine = TypesetLine(typesetter, range)
        glyphOrigin = left + inset
        padsWrappedCode = true
    }

    func draw(at point: CGPoint, in context: CGContext) {
        eachDrawnLine { piece, width, color in
            guard case .below(let offset) = piece.position else { return }
            color.setFill()
            for segment in segments(below: offset, width: width, in: piece.range) {
                context.fill(segment.offsetBy(dx: point.x, dy: point.y))
            }
        }
        drawText(at: CGPoint(x: point.x + glyphOrigin, y: context.snapped(point.y + baseline)), in: context)
        eachDrawnLine { piece, width, color in
            guard case .through(let height) = piece.position else { return }
            color.setFill()
            let y = context.snapped(point.y + baseline - height - width / 2)
            for extent in extents(of: piece.range, trimsPadding: true) {
                context.fill(CGRect(x: point.x + extent.lowerBound, y: y, width: extent.upperBound - extent.lowerBound, height: width))
            }
        }
        for (image, frame) in images { image.draw(in: frame.offsetBy(dx: point.x, dy: point.y), context) }
    }

    private func drawText(at origin: CGPoint, in context: CGContext) {
        if let line {
            line.draw(at: CGPoint(x: origin.x - line.glyphOrigin.x, y: origin.y - line.glyphOrigin.y), in: context)
            return
        }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = origin
        CTLineDraw(typesetLine.line, context)
    }

    func drawBackground(at point: CGPoint, in context: CGContext) {
        text.enumerateAttribute(.inlineCode, in: range) { value, piece, _ in
            guard let code = value as? InlineCodeStyle else { return }
            for fill in fills(of: code, in: piece) { draw(code, fill, at: point, in: context) }
        }
        for (image, frame) in images { image.drawBackground(in: frame.offsetBy(dx: point.x, dy: point.y), context) }
    }

    func fills(of code: InlineCodeStyle, in piece: NSRange) -> [Range<CGFloat>] {
        let cut = isContinued(after: piece) ? code.style.padX : 0
        let lead = !padsWrappedCode && startsWrappedLine(piece) ? 0 : code.style.padX
        return extents(of: piece).map { ($0.lowerBound - lead)..<($0.upperBound + cut) }
    }

    private func startsWrappedLine(_ piece: NSRange) -> Bool {
        guard line != nil, range.location > 0, piece.location == range.location else { return false }
        let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        return style?.baseWritingDirection != .rightToLeft
    }

    var images: [(image: InlineImage, frame: CGRect)] {
        text.images(in: range).compactMap { image, location in
            guard let glyph = typesetLine.glyphs(in: NSRange(location: location, length: 1)).first else { return nil }
            let size = image.size(inWidth: typesetter.imageWidth)
            let frame = CGRect(x: glyphOrigin + glyph.left, y: top + (height - size.height) / 2, width: size.width, height: size.height)
            return (image, frame)
        }
    }

    private func draw(_ code: InlineCodeStyle, _ extent: Range<CGFloat>, at point: CGPoint, in context: CGContext) {
        guard code.style.fill || code.style.lineWidth > 0 else { return }
        let top = baseline - code.ascent - code.style.padY
        let height = code.ascent + code.descent + 2 * code.style.padY
        let rect = CGRect(
            x: point.x + extent.lowerBound, y: point.y + top, width: extent.upperBound - extent.lowerBound, height: height)
        let radius = min(code.style.radius, rect.width / 2, rect.height / 2)
        if code.style.fill {
            code.fill.setFill()
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        if code.style.lineWidth > 0 {
            let frame = rect.insetBy(dx: code.style.lineWidth / 2, dy: code.style.lineWidth / 2)
            code.line.setStroke()
            context.setLineWidth(code.style.lineWidth)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
        }
    }

    private func isContinued(after piece: NSRange) -> Bool {
        let end = piece.location + piece.length
        return end == range.location + range.length && end < text.length
            && text.attribute(.inlineCode, at: end, effectiveRange: nil) != nil
    }

    func extents(of piece: NSRange, trimsPadding: Bool = false) -> [Range<CGFloat>] {
        let isAtLineEnd = piece.location + piece.length == range.location + range.length
        let visible = isAtLineEnd ? piece.trimmingBlanks(in: text.string as NSString) : piece
        let origin = glyphOrigin
        var extents: [(left: CGFloat, right: CGFloat, last: TypesetLine.Glyph)] = []
        for glyph in typesetLine.glyphs(in: visible).sorted(by: { $0.left < $1.left }) {
            if let last = extents.last, glyph.left - last.right < Self.smallestGap {
                guard glyph.right > last.right else { continue }
                extents[extents.count - 1].right = glyph.right
                extents[extents.count - 1].last = glyph
            } else {
                extents.append((glyph.left, glyph.right, glyph))
            }
        }
        return extents.map { extent in
            let right = extent.right - (trimsPadding ? padding(after: extent.last.index) : 0)
            return (origin + extent.left)..<(origin + max(extent.left, right))
        }
    }

    private static let smallestGap: CGFloat = 0.5

    private func padding(after index: Int) -> CGFloat {
        guard let code = text.attribute(.inlineCode, at: index, effectiveRange: nil) as? InlineCodeStyle,
            let kern = text.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat
        else { return 0 }
        return min(kern, code.style.padX)
    }
}

extension DrawnTextLine {
    private struct Piece {
        let range: NSRange
        let position: DrawnLines.Line.Position
    }

    private func eachDrawnLine(_ body: (Piece, CGFloat, NSColor) -> Void) {
        text.enumerateAttribute(.drawnLines, in: range) { value, piece, _ in
            for line in (value as? DrawnLines)?.lines ?? [] {
                body(Piece(range: piece, position: line.position), line.width, line.color)
            }
        }
    }

    func segments(below offset: CGFloat, width: CGFloat, in piece: NSRange) -> [CGRect] {
        let band = (-offset - width - width)...(-offset + width)
        let origin = glyphOrigin
        let gaps = typesetLine.crossings(of: band, in: piece).map { (origin + $0.lowerBound - width)..<(origin + $0.upperBound + width) }
        return extents(of: piece, trimsPadding: true).flatMap { extent in
            var segments: [CGRect] = []
            var start = extent.lowerBound
            func add(upTo end: CGFloat) {
                if end > start { segments.append(CGRect(x: start, y: baseline + offset, width: end - start, height: width)) }
            }
            for gap in gaps where gap.overlaps(extent) {
                add(upTo: gap.lowerBound)
                start = max(start, gap.upperBound)
            }
            add(upTo: extent.upperBound)
            return segments
        }
    }
}

final class ParagraphTypesetter {
    let text: NSAttributedString
    let imageWidth: CGFloat
    private lazy var typesetter = CTTypesetterCreateWithAttributedString(text.reservingImages(inWidth: imageWidth))

    init(_ text: NSAttributedString, imageWidth: CGFloat) {
        self.text = text
        self.imageWidth = imageWidth
    }

    func line(_ range: NSRange) -> CTLine {
        CTTypesetterCreateLine(typesetter, CFRange(location: range.location, length: range.length))
    }
}

private final class TypesetLine {
    struct Glyph {
        let index: Int
        let glyph: CGGlyph
        let font: NSFont
        let left: CGFloat
        let right: CGFloat
    }

    private let typesetter: ParagraphTypesetter
    private let range: NSRange
    private(set) lazy var line = typesetter.line(range)
    private lazy var glyphs = makeGlyphs()

    init(_ typesetter: ParagraphTypesetter, _ range: NSRange) {
        self.typesetter = typesetter
        self.range = range
    }

    func glyphs(in characters: NSRange) -> [Glyph] {
        glyphs.filter { characters.contains($0.index) }
    }

    func crossings(of band: ClosedRange<CGFloat>, in characters: NSRange) -> [Range<CGFloat>] {
        let text = typesetter.text.string as NSString
        return glyphs(in: characters).compactMap { glyph in
            guard let path = CTFontCreatePathForGlyph(glyph.font, glyph.glyph, nil) else { return nil }
            let box = path.boundingBoxOfPath
            guard box.minY < band.upperBound, !text.isChineseJapaneseOrKorean(at: glyph.index) else { return nil }
            let strip = CGRect(x: box.minX, y: band.lowerBound, width: box.width, height: band.upperBound - band.lowerBound)
            let crossing = path.intersection(CGPath(rect: strip, transform: nil)).boundingBoxOfPath
            guard !crossing.isNull, crossing.width > 0 else { return nil }
            return (glyph.left + crossing.minX)..<(glyph.left + crossing.maxX)
        }
        .sorted { $0.lowerBound < $1.lowerBound }
    }

    private func makeGlyphs() -> [Glyph] {
        (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).flatMap { run -> [Glyph] in
            let count = CTRunGetGlyphCount(run)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let font = attributes[kCTFontAttributeName] as? NSFont else { return [] }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            CTRunGetAdvances(run, CFRange(), &advances)
            CTRunGetStringIndices(run, CFRange(), &indices)
            return (0..<count).map { position in
                let left = positions[position].x
                return Glyph(
                    index: indices[position], glyph: glyphs[position], font: font, left: left, right: left + advances[position].width)
            }
        }
    }
}

extension NSRange {
    fileprivate func trimmingBlanks(in text: NSString) -> NSRange {
        var end = location + length
        while end > location, text.character(at: end - 1).isBlank { end -= 1 }
        return NSRange(location: location, length: end - location)
    }
}

extension NSString {
    fileprivate func isChineseJapaneseOrKorean(at index: Int) -> Bool {
        guard character(at: index) >= 0x1100 else { return false }
        return substring(with: rangeOfComposedCharacterSequence(at: index)).unicodeScalars.contains(where: \.isChineseJapaneseOrKorean)
    }
}
