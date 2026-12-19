import AppKit
import LefteyeCore

final class InlineImage: NSTextAttachment {
    struct Key: Hashable {
        let source: String
        let alt: String
        let text: TextStyle
        let insets: CGFloat
        let isAlone: Bool
        let labelShare: CGFloat
        let size: HTMLImage?
    }

    struct Look {
        let descent: CGFloat
        let panel: Panel
        let padding: CGFloat
        let iconSize: CGFloat
        let iconColor: NSColor
        let labelAscent: CGFloat
        let labelDescent: CGFloat
        let waiting: NSAttributedString
        let missing: NSAttributedString
        let tallestShareOfLine: CGFloat
        let htmlSizeLimit: CGFloat
        let backdrop: NSColor
        let backdropRadius: CGFloat
    }

    let key: Key
    private let look: Look
    private weak let store: ImageStore?
    var paperHeight = CGFloat.greatestFiniteMagnitude

    private var imageState: ImageState { store?.state(of: source) ?? .missing }

    var source: String { key.source }
    private var lineHeight: CGFloat { key.text.lineHeight }
    private var labelHeight: CGFloat { (look.labelAscent + look.labelDescent + 2 * look.padding).rounded(.up) }

    init(_ key: Key, look: Look, store: ImageStore) {
        self.key = key
        self.look = look
        self.store = store
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var hash: Int { key.hashValue }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? InlineImage).map { $0.key == key && $0.store === store } ?? false
    }

    func size(inWidth width: CGFloat) -> CGSize {
        let width = max(1, width)
        let state = imageState
        guard case .ready(let header) = state else {
            let label = label(for: state).size().width + look.iconSize + 3 * look.padding
            return CGSize(width: min(label, width * key.labelShare).rounded(.up), height: labelHeight)
        }
        let natural = key.size?.size(natural: header.size, available: width, limit: look.htmlSizeLimit) ?? header.size
        let tallest = min(key.isAlone ? .greatestFiniteMagnitude : lineHeight * look.tallestShareOfLine, paperHeight)
        let scale = min(1, width / natural.width, tallest / natural.height)
        return CGSize(width: max(1, natural.width * scale), height: max(1, natural.height * scale))
    }

    func metrics(inWidth width: CGFloat) -> RunMetrics {
        let size = size(inWidth: width)
        return RunMetrics(ascent: size.height - look.descent, descent: look.descent, width: size.width)
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?,
        proposedLineFragment: CGRect, position: CGPoint
    ) -> CGRect {
        let metrics = metrics(inWidth: (textContainer?.columnWidth ?? proposedLineFragment.width) - key.insets)
        return CGRect(x: 0, y: -metrics.descent, width: metrics.width, height: metrics.ascent + metrics.descent)
    }

    override func image(
        for bounds: CGRect, attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?
    ) -> NSImage? { nil }

    func drawBackground(in frame: CGRect, _ context: CGContext) {
        guard !imageState.isReady else { return }
        look.panel.draw(on: Canvas(context: context, origin: frame.origin, columnWidth: frame.width, height: frame.height))
    }

    func draw(in frame: CGRect, _ context: CGContext) {
        let state = imageState
        guard !state.isReady else {
            store?.draw(
                source, in: frame, radius: 0, placeholder: look.panel.fill ?? .clear, backdrop: look.backdrop, backdropRadius: look.backdropRadius,
                context)
            return
        }
        let canvas = Canvas(context: context, origin: frame.origin, columnWidth: frame.width, height: frame.height)
        Icon(
            symbol: state.symbol, size: look.iconSize, pointSize: look.iconSize, weight: .regular, color: look.iconColor,
            start: look.padding, top: (frame.height - look.iconSize) / 2, isMirrored: false
        ).draw(on: canvas)
        let start = 2 * look.padding + look.iconSize
        let origin = CGPoint(x: frame.minX + start, y: context.snapped(frame.minY + look.padding + look.labelAscent))
        label(for: state).draw(atBaseline: origin, maximumWidth: max(0, frame.width - start - look.padding + 1))
    }

    private func label(for state: ImageState) -> NSAttributedString {
        if case .remote = state { look.waiting } else { look.missing }
    }

    var isClickable: Bool { imageState.isClickable }
}

struct RunMetrics {
    let ascent: CGFloat
    let descent: CGFloat
    let width: CGFloat

    var delegate: CTRunDelegate? {
        let metrics = UnsafeMutablePointer<RunMetrics>.allocate(capacity: 1)
        metrics.initialize(to: self)
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateCurrentVersion, dealloc: { $0.deallocate() },
            getAscent: { $0.assumingMemoryBound(to: RunMetrics.self).pointee.ascent },
            getDescent: { $0.assumingMemoryBound(to: RunMetrics.self).pointee.descent },
            getWidth: { $0.assumingMemoryBound(to: RunMetrics.self).pointee.width })
        return CTRunDelegateCreate(&callbacks, metrics)
    }
}

extension NSTextContainer {
    var columnWidth: CGFloat { max(0, size.width - 2 * lineFragmentPadding) }
}

extension NSAttributedString {
    var hasImages: Bool { !images(in: NSRange(location: 0, length: length)).isEmpty }

    func images(in range: NSRange) -> [(image: InlineImage, location: Int)] {
        var images: [(InlineImage, Int)] = []
        enumerateAttribute(.attachment, in: range) { value, piece, _ in
            guard let image = value as? InlineImage else { return }
            for location in piece.location..<NSMaxRange(piece) { images.append((image, location)) }
        }
        return images
    }

    func tallestImage(in range: NSRange, imageWidth: CGFloat) -> CGFloat {
        images(in: range).map { $0.image.size(inWidth: imageWidth).height }.max() ?? 0
    }

    func reservingImages(inWidth width: CGFloat) -> NSAttributedString {
        let images = images(in: NSRange(location: 0, length: length))
        guard !images.isEmpty else { return self }
        let sized = NSMutableAttributedString(attributedString: self)
        let key = NSAttributedString.Key(kCTRunDelegateAttributeName as String)
        for (image, location) in images {
            guard let delegate = image.metrics(inWidth: width).delegate else { continue }
            sized.addAttribute(key, value: delegate, range: NSRange(location: location, length: 1))
        }
        return sized
    }
}
