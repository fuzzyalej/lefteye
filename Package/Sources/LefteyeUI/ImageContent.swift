import AppKit
import LefteyeCore

final class ImageContent: BlockContent {
    struct Look {
        let image: Theme.Image
        let panel: Panel
        let padX: CGFloat
        let padY: CGFloat
        let isMirrored: Bool
        let backdrop: NSColor
    }

    let source: String
    private let size: HTMLImage?
    let caption: TypesetText
    private let missing: [TypesetText]
    private let remote: [ImageState.Phase: [TypesetText]]
    private let look: Look
    private let sourceRange: Range<Int>
    private let altStart: Int?
    private weak let store: ImageStore?
    private var paperHeight: CGFloat?

    private var imageState: ImageState { store?.state(of: source) ?? .missing }

    var imageSources: [String] { [source] }

    init(
        source: String, size: HTMLImage?, caption: TypesetText, missing: [TypesetText], remote: [ImageState.Phase: [TypesetText]], look: Look,
        sourceRange: Range<Int>, altStart: Int?, store: ImageStore
    ) {
        self.source = source
        self.size = size
        self.caption = caption
        self.missing = missing
        self.remote = remote
        self.look = look
        self.sourceRange = sourceRange
        self.altStart = altStart
        self.store = store
    }

    private var printsAltOnly: Bool {
        guard paperHeight != nil, case .remote = imageState else { return false }
        return true
    }

    func prepareForPaper(pageHeight: CGFloat) {
        paperHeight = pageHeight
    }

    var message: [TypesetText]? {
        switch imageState {
        case .ready: nil
        case .missing: missing
        case .remote(_, let phase): remote[phase]
        }
    }

    func pictureFrame(forWidth width: CGFloat) -> CGRect? {
        guard case .ready(let header) = imageState else { return nil }
        let available = max(1, min(width, look.image.maxWidth ?? width) - 2 * look.image.lineWidth)
        let natural = self.size?.size(natural: header.size, available: available, limit: look.image.htmlSizeLimit) ?? header.size
        let scale = min(1, available / natural.width, pictureRoom(forWidth: width) / natural.height)
        let rounding: FloatingPointRoundingRule = paperHeight == nil ? .toNearestOrAwayFromZero : .down
        let size = CGSize(width: natural.width * scale, height: max(1, (natural.height * scale).roundedToHalf(rounding)))
        let free = width - size.width - 2 * look.image.lineWidth
        let x = look.image.altAlign == .center ? (free / 2).rounded() : look.isMirrored ? free : 0
        return CGRect(x: x + look.image.lineWidth, y: look.image.lineWidth, width: size.width, height: size.height)
    }

    private func pictureRoom(forWidth width: CGFloat) -> CGFloat {
        guard let paperHeight else { return .greatestFiniteMagnitude }
        let below = caption.isEmpty ? 0 : look.image.altGap + caption.height(forWidth: width)
        return max(1, (paperHeight.rounded(.down) - 2 * look.image.lineWidth - below).rounded(.down))
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        if printsAltOnly { return caption.isEmpty ? 0 : caption.height(forWidth: width).rounded(.up) }
        guard let picture = pictureFrame(forWidth: width) else {
            return (message ?? []).reduce(2 * look.padY) { $0 + $1.height(forWidth: messageWidth(width)) }
        }
        let bottom = picture.maxY + look.image.lineWidth
        return (bottom + (caption.isEmpty ? 0 : look.image.altGap + caption.height(forWidth: width))).rounded(.up)
    }

    func drawBackground(on canvas: Canvas) {
        guard !printsAltOnly else { return }
        if pictureFrame(forWidth: canvas.width) == nil { look.panel.draw(on: canvas) }
    }

    func draw(on canvas: Canvas) {
        guard !printsAltOnly else {
            if !caption.isEmpty { canvas.draw(caption, at: .zero, in: captionFrame(canvas.width)) }
            return
        }
        guard let picture = pictureFrame(forWidth: canvas.width) else {
            var top = look.padY
            let width = messageWidth(canvas.width)
            for line in message ?? [] {
                canvas.draw(line, at: CGPoint(x: look.padX, y: top), in: TypesetText.Frame(width: width, isMirrored: look.isMirrored))
                top += line.height(forWidth: width)
            }
            return
        }
        let border = look.image.lineWidth
        let frame = picture.offsetBy(dx: canvas.origin.x, dy: canvas.origin.y)
        store?.draw(
            source, in: frame, radius: max(0, look.image.radius - border), placeholder: look.panel.fill ?? .clear,
            backdrop: look.backdrop, backdropRadius: max(0, look.image.radius - border), canvas.context)
        if border > 0 {
            let outer = picture.insetBy(dx: -border, dy: -border)
            let box = canvas.inset(left: outer.minX, top: outer.minY, width: outer.width, height: outer.height)
            Panel(
                start: 0, top: 0, bottom: 0, radius: look.image.radius, lines: look.panel.lines, lineColor: look.panel.lineColor
            ).draw(on: box)
        }
        guard !caption.isEmpty else { return }
        canvas.draw(caption, at: captionOrigin(below: picture), in: captionFrame(canvas.width))
    }

    private func captionOrigin(below picture: CGRect) -> CGPoint {
        CGPoint(x: 0, y: picture.maxY + look.image.lineWidth + look.image.altGap)
    }

    private func captionFrame(_ width: CGFloat) -> TypesetText.Frame {
        TypesetText.Frame(width: width, alignment: look.image.altAlign == .center ? .center : .start, isMirrored: look.isMirrored)
    }

    func sourceOffset(at point: CGPoint, width: CGFloat) -> Int {
        guard let altStart else { return sourceRange.lowerBound }
        guard let picture = pictureFrame(forWidth: width) else {
            let local = CGPoint(x: point.x - look.padX, y: point.y - look.padY)
            let title = missing[0]
            guard local.y < title.height(forWidth: messageWidth(width)) else { return sourceRange.lowerBound }
            let frame = TypesetText.Frame(width: messageWidth(width), isMirrored: look.isMirrored)
            return altStart + title.index(at: local, in: frame)
        }
        let origin = captionOrigin(below: picture)
        guard point.y >= origin.y else { return sourceRange.lowerBound }
        return altStart + caption.index(at: CGPoint(x: point.x, y: point.y - origin.y), in: captionFrame(width))
    }

    func imageClick(at point: CGPoint, width: CGFloat) -> ImageClick? {
        let frame = CGRect(x: 0, y: 0, width: width, height: height(forWidth: width))
        return frame.contains(point) && imageState.isClickable ? .one(source) : nil
    }

    func forgetImageSizes() {}

    private func messageWidth(_ width: CGFloat) -> CGFloat { max(1, width - 2 * look.padX) }
}
