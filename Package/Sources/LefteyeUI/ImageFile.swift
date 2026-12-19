import AppKit
import ImageIO

struct ImageHeader: Equatable, Sendable {
    enum Format: Equatable, Sendable {
        case pixels(CGSize), svg, pdf
    }

    let size: CGSize
    let format: Format

    func longestSide(drawnAt frame: CGSize, scale: CGFloat) -> Int {
        var longest = max(frame.width, frame.height) * scale
        if case .pixels(let pixels) = format { longest = min(longest, max(pixels.width, pixels.height)) }
        let aspect = min(size.width, size.height) / max(size.width, size.height)
        longest = min(longest, (ImageFile.mostPixels / aspect).squareRoot(), ImageFile.mostPixels)
        guard longest >= 1 else { return 1 }
        return Int(longest.rounded(.up))
    }
}

struct ImageFile: Sendable {
    private static let headLength = 64 * 1024
    fileprivate static let mostPixels: CGFloat = 40_000_000
    private static let doubleDensity: CGFloat = 144
    private static let tripleDensity: CGFloat = 216

    private enum Content: Sendable {
        case file(URL), data(Data)
    }

    let header: ImageHeader
    private let content: Content

    init?(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: Self.headLength)) ?? Data()
        self.init(.file(url), head: head, name: url.lastPathComponent)
    }

    init?(_ data: Data, name: String) {
        self.init(.data(data), head: data.prefix(Self.headLength), name: name)
    }

    private init?(_ content: Content, head: Data, name: String) {
        self.content = content
        let header =
            if head.starts(with: Array("%PDF".utf8)) {
                Self.pageSize(of: content).map { ImageHeader(size: $0, format: .pdf) }
            } else {
                Self.pixelHeader(of: content, name: name) ?? SVGSize(head).map { ImageHeader(size: $0.size, format: .svg) }
            }
        guard let header, header.size.width >= 1, header.size.height >= 1, header.size.width.isFinite, header.size.height.isFinite else {
            return nil
        }
        self.header = header
    }

    func picture(longestSide: Int) -> CGImage? {
        switch header.format {
        case .pixels: thumbnail(longestSide)
        case .svg, .pdf: drawn(longestSide)
        }
    }
}

extension ImageFile {
    private static func pixelHeader(of content: Content, name: String) -> ImageHeader? {
        guard let source = imageSource(content),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? CGFloat, let height = properties[kCGImagePropertyPixelHeight] as? CGFloat
        else { return nil }
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        let pixels = isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let density = density(name: name, pointsPerInch: properties[kCGImagePropertyDPIWidth] as? CGFloat ?? 0)
        return ImageHeader(size: CGSize(width: pixels.width / density, height: pixels.height / density), format: .pixels(pixels))
    }

    private static func density(name: String, pointsPerInch: CGFloat) -> CGFloat {
        let stem = (name as NSString).deletingPathExtension
        if stem.hasSuffix("@2x") { return 2 }
        if stem.hasSuffix("@3x") { return 3 }
        switch pointsPerInch.rounded() {
        case doubleDensity: return 2
        case tripleDensity: return 3
        default: return 1
        }
    }

    private static func imageSource(_ content: Content) -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return switch content {
        case .file(let url): CGImageSourceCreateWithURL(url as CFURL, options)
        case .data(let data): CGImageSourceCreateWithData(data as CFData, options)
        }
    }

    private static func page(of content: Content) -> CGPDFPage? {
        let document =
            switch content {
            case .file(let url): CGPDFDocument(url as CFURL)
            case .data(let data): CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }
            }
        return document?.page(at: 1)
    }

    private static func pageSize(of content: Content) -> CGSize? {
        guard let page = page(of: content) else { return nil }
        let box = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    private func thumbnail(_ longestSide: Int) -> CGImage? {
        guard let source = Self.imageSource(content) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide, kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func drawn(_ longestSide: Int) -> CGImage? {
        let scale = CGFloat(longestSide) / max(header.size.width, header.size.height)
        let width = max(1, Int((header.size.width * scale).rounded()))
        let height = max(1, Int((header.size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        guard header.format == .pdf ? drawPage(in: frame, context) : drawImage(in: frame, context) else { return nil }
        return context.makeImage()
    }

    private func drawPage(in frame: CGRect, _ context: CGContext) -> Bool {
        guard let page = Self.page(of: content) else { return false }
        context.setFillColor(.white)
        context.fill(frame)
        context.scaleBy(x: frame.width / header.size.width, y: frame.height / header.size.height)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: header.size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return true
    }

    private func drawImage(in frame: CGRect, _ context: CGContext) -> Bool {
        let data: Data? =
            switch content {
            case .file(let url): try? Data(contentsOf: url)
            case .data(let data): data
            }
        guard let image = data.flatMap(NSImage.init(data:)), image.isValid else { return false }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: frame)
        return true
    }
}

private final class SVGSize: NSObject, XMLParserDelegate {
    private static let standard = CGSize(width: 300, height: 150)
    private static let pointsPerUnit: [String: CGFloat] = [
        "": 1, "px": 1, "pt": 4 / 3, "pc": 16, "in": 96, "cm": 96 / 2.54, "mm": 96 / 25.4,
    ]

    private(set) var size = CGSize.zero
    private var isSVG = false

    init?(_ data: Data) {
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        guard isSVG else { return nil }
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        isSVG = name == "svg" || name.hasSuffix(":svg")
        if isSVG { size = Self.size(from: attributes) }
        parser.abortParsing()
    }

    private static func size(from attributes: [String: String]) -> CGSize {
        let box = (attributes["viewBox"] ?? "").split { " ,\t\n\r".contains($0) }.compactMap { Double($0) }.map { CGFloat($0) }
        let natural = box.count == 4 && box[2] > 0 && box[3] > 0 ? CGSize(width: box[2], height: box[3]) : nil
        let width = length(attributes["width"])
        let height = length(attributes["height"])
        switch (width, height, natural) {
        case (let width?, let height?, _): return CGSize(width: width, height: height)
        case (let width?, nil, let natural?): return CGSize(width: width, height: width * natural.height / natural.width)
        case (nil, let height?, let natural?): return CGSize(width: height * natural.width / natural.height, height: height)
        case (_, _, let natural?): return natural
        default: return CGSize(width: width ?? standard.width, height: height ?? standard.height)
        }
    }

    private static func length(_ text: String?) -> CGFloat? {
        guard let text = text?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        let number = text.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(number), value > 0, let points = pointsPerUnit[String(text.dropFirst(number.count))] else { return nil }
        return CGFloat(value) * points
    }
}
