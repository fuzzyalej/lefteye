import AppKit
import Synchronization

enum ImageState: Equatable, Sendable {
    enum Phase: Hashable, Sendable {
        case waiting, loading, failed
    }

    case ready(ImageHeader)
    case remote(host: String, Phase)
    case missing

    var isReady: Bool {
        if case .ready = self { true } else { false }
    }

    var isClickable: Bool {
        switch self {
        case .remote(_, .waiting), .remote(_, .failed): true
        default: false
        }
    }

    var symbol: String {
        switch self {
        case .remote(_, .waiting): "arrow.down.circle"
        case .remote(_, .loading): "ellipsis.circle"
        case .remote(_, .failed): "arrow.clockwise.circle"
        case .missing, .ready: "photo"
        }
    }
}

struct ImageChange: Sendable {
    let source: String
    let changesSize: Bool
}

final class ImageStore: Sendable {
    private enum Origin: Sendable {
        case file(URL), dataURL, downloaded(URL), none
    }

    private struct Entry {
        var state: ImageState
        var origin: Origin
        var url: URL?
        var checked = Date()
    }

    private struct PictureKey: Hashable {
        let source: String
        let longestSide: Int
    }

    private struct Picture {
        let image: CGImage
        let hasTransparency: Bool
        let shrink: Int
        var lastUse: Int

        var byteCount: Int { image.bytesPerRow * image.height }
    }

    private struct Contents {
        var entries: [String: Entry] = [:]
        var pictures: [PictureKey: Picture] = [:]
        var decoding: Set<PictureKey> = []
        var useCount = 0
        var shownSince = 0
        var shrink = 0
        var isDrawing = false
        var hasChanged = false
        var decodeCount = 0
        var downloadCount = 0
        var pendingCount = 0
        var waiters: [CheckedContinuation<Void, Never>] = []
        var dimming: CGFloat = 0
        var loadsWebImages = false
        var onChange: (@MainActor @Sendable (ImageChange) -> Void)?
        var downloadTasks: [Int: Task<Void, Never>] = [:]
        var isClosed = false
        var printScale: CGFloat?
    }

    static let mostPictureBytes = 256 * 1024 * 1024
    private static let largestOversize = 1.5
    private static let mostShrink = 4
    private static let longestExtension = 8
    private static let secondsBeforeLookingAgain: TimeInterval = 2
    private static let decoders: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()

    let folder: URL?
    let loader: any ImageLoader
    private let budget: Int
    let downloads: URL
    private let contents = Mutex(Contents())

    init(folder: URL?, loader: any ImageLoader = WebImageLoader.shared, budget: Int = mostPictureBytes) {
        self.folder = folder
        self.loader = loader
        self.budget = budget
        downloads = FileManager.default.temporaryDirectory.appendingPathComponent("lefteye-images-\(UUID().uuidString)")
    }

    deinit {
        try? FileManager.default.removeItem(at: downloads)
    }

    func close() {
        let tasks = contents.withLock { contents in
            contents.isClosed = true
            contents.onChange = nil
            contents.entries = [:]
            contents.pictures = [:]
            defer { contents.downloadTasks = [:] }
            return Array(contents.downloadTasks.values)
        }
        for task in tasks { task.cancel() }
        try? FileManager.default.removeItem(at: downloads)
    }

    var onChange: (@MainActor @Sendable (ImageChange) -> Void)? {
        get { contents.withLock { $0.onChange } }
        set { contents.withLock { $0.onChange = newValue } }
    }

    var dimming: CGFloat {
        get { contents.withLock { $0.dimming } }
        set { contents.withLock { $0.dimming = newValue } }
    }

    var loadsWebImages: Bool {
        get { contents.withLock { $0.loadsWebImages } }
        set { contents.withLock { $0.loadsWebImages = newValue } }
    }

    var isBusy: Bool { contents.withLock { $0.pendingCount > 0 } }

    func printing<Result>(atScale scale: CGFloat, _ body: () -> Result) -> Result {
        contents.withLock { $0.printScale = scale }
        defer { contents.withLock { $0.printScale = nil } }
        return body()
    }

    var pictureCount: Int { contents.withLock { $0.pictures.count } }

    var pictureBytes: Int { contents.withLock { $0.pictures.values.reduce(0) { $0 + $1.byteCount } } }

    var decodeCount: Int { contents.withLock { $0.decodeCount } }

    func settle() async {
        await withCheckedContinuation { continuation in
            let isIdle = contents.withLock { contents in
                if contents.pendingCount > 0 { contents.waiters.append(continuation) }
                return contents.pendingCount == 0
            }
            if isIdle { continuation.resume() }
        }
    }

    func state(of source: String) -> ImageState {
        if let entry = contents.withLock({ $0.entries[source] }) {
            guard entry.state == .missing, Date().timeIntervalSince(entry.checked) > Self.secondsBeforeLookingAgain else { return entry.state }
            let found = makeEntry(source)
            contents.withLock { $0.entries[source] = found }
            if found.state != .missing { report(ImageChange(source: source, changesSize: true)) }
            return found.state
        }
        let entry = makeEntry(source)
        let (state, loadsNow) = contents.withLock { contents in
            let isNew = contents.entries[source] == nil
            let known = contents.entries[source] ?? entry
            contents.entries[source] = known
            return (known.state, isNew && contents.loadsWebImages && known.state.isClickable)
        }
        guard loadsNow else { return state }
        load([source])
        return contents.withLock { $0.entries[source]?.state } ?? state
    }

    private func makeEntry(_ source: String) -> Entry {
        let file: ImageFile?
        let origin: Origin
        switch ImageLocation(source, relativeTo: folder) {
        case .remote(let url): return Entry(state: .remote(host: url.host() ?? "", .waiting), origin: .none, url: url)
        case .file(let url):
            file = ImageFile(url)
            origin = .file(url)
        case .data(let data):
            file = ImageFile(data, name: "")
            origin = .dataURL
        case .none:
            file = nil
            origin = .none
        }
        return Entry(state: file.map { .ready($0.header) } ?? .missing, origin: file == nil ? .none : origin)
    }

    private func file(for source: String, _ origin: Origin) -> ImageFile? {
        switch origin {
        case .file(let url), .downloaded(let url): return ImageFile(url)
        case .dataURL:
            guard case .data(let data) = ImageLocation(source, relativeTo: nil) else { return nil }
            return ImageFile(data, name: "")
        case .none: return nil
        }
    }
}

extension ImageStore {
    func load(_ sources: some Sequence<String>) {
        for source in sources {
            let request = contents.withLock { contents -> (URL, URL, Int)? in
                guard !contents.isClosed, let entry = contents.entries[source], case .remote(let host, _) = entry.state, entry.state.isClickable,
                    let url = entry.url
                else { return nil }
                contents.entries[source]?.state = .remote(host: host, .loading)
                contents.pendingCount += 1
                contents.downloadCount += 1
                return (url, downloads.appendingPathComponent(Self.downloadName(contents.downloadCount, for: url)), contents.downloadCount)
            }
            guard let (url, target, number) = request else { continue }
            report(ImageChange(source: source, changesSize: true))
            let task = Task.detached { [self] in
                let saved = await save(url, to: target)
                let header = saved.flatMap { ImageFile($0) }?.header
                contents.withLock { contents in
                    contents.downloadTasks[number] = nil
                    contents.entries[source]?.origin = saved.map { .downloaded($0) } ?? .none
                    contents.entries[source]?.state = header.map { .ready($0) } ?? .remote(host: url.host() ?? "", .failed)
                }
                finish(ImageChange(source: source, changesSize: true))
            }
            contents.withLock { contents in
                if contents.isClosed { task.cancel() } else { contents.downloadTasks[number] = task }
            }
        }
    }

    private static func downloadName(_ count: Int, for url: URL) -> String {
        let name = url.lastPathComponent as NSString
        let stem = name.deletingPathExtension
        let density = ["@2x", "@3x"].first { stem.hasSuffix($0) } ?? ""
        let type = name.pathExtension
        let isPlain = (1...longestExtension).contains(type.utf8.count) && type.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return "\(count)\(density)" + (isPlain ? ".\(type)" : "")
    }

    private func save(_ url: URL, to target: URL) async -> URL? {
        guard let data = try? await loader.data(from: url), !Task.isCancelled else { return nil }
        defer {
            if contents.withLock({ $0.isClosed }) { try? FileManager.default.removeItem(at: downloads) }
        }
        do {
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            try data.write(to: target)
            return target
        } catch {
            return nil
        }
    }

    func picture(for source: String, size: CGSize, scale: CGFloat) -> (image: CGImage, hasTransparency: Bool)? {
        guard let entry = contents.withLock({ $0.entries[source] }), case .ready(let header) = entry.state else { return nil }
        let full = header.longestSide(drawnAt: size, scale: scale)
        let (found, decoding, opensPass) = contents.withLock { contents -> (Picture?, (PictureKey, Int)?, Bool) in
            let opensPass = !contents.isDrawing
            if opensPass { Self.openPass(&contents) }
            contents.useCount += 1
            let shrink = contents.shrink
            let side = Self.side(full, shrunk: shrink)
            let fitting = contents.pictures.filter {
                $0.key.source == source && $0.key.longestSide >= Self.side(full, shrunk: max(shrink, $0.value.shrink))
                    && Double($0.key.longestSide) <= Double(side) * Self.largestOversize
            }.min { $0.key.longestSide < $1.key.longestSide }?.key
            if let fitting {
                contents.pictures[fitting]?.lastUse = contents.useCount
                return (contents.pictures[fitting], nil, opensPass)
            }
            let key = PictureKey(source: source, longestSide: side)
            let nearest = contents.pictures.keys.filter { $0.source == source }.max { $0.longestSide < $1.longestSide }
            guard !contents.decoding.contains(key) else { return (nearest.flatMap { contents.pictures[$0] }, nil, opensPass) }
            contents.decoding.insert(key)
            contents.pendingCount += 1
            return (nearest.flatMap { contents.pictures[$0] }, (key, shrink), opensPass)
        }
        if opensPass { DispatchQueue.main.async { [self] in contents.withLock { $0.isDrawing = false } } }
        if let (key, shrink) = decoding {
            decode(key, shrink, entry.origin)
            if let decoded = contents.withLock({ $0.printScale == nil ? nil : $0.pictures[key] }) { return (decoded.image, decoded.hasTransparency) }
        }
        return found.map { ($0.image, $0.hasTransparency) }
    }

    private static func openPass(_ contents: inout Contents) {
        contents.isDrawing = true
        if !contents.hasChanged {
            contents.shrink = 0
            contents.shownSince = contents.useCount
        }
        contents.hasChanged = false
    }

    private static func side(_ full: Int, shrunk shrink: Int) -> Int {
        max(1, (full + (1 << shrink) - 1) >> shrink)
    }

    private func decode(_ key: PictureKey, _ shrink: Int, _ origin: Origin) {
        let work: @Sendable () -> Void = { [self] in
            let image = file(for: key.source, origin)?.picture(longestSide: key.longestSide)
            contents.withLock { contents in
                contents.decoding.remove(key)
                contents.decodeCount += 1
                guard let image else {
                    let url = contents.entries[key.source]?.url
                    contents.entries[key.source]?.origin = .none
                    contents.entries[key.source]?.state = url.map { .remote(host: $0.host() ?? "", .failed) } ?? .missing
                    contents.entries[key.source]?.checked = Date()
                    return
                }
                contents.useCount += 1
                let isStale = shrink < contents.shrink
                let lastUse = isStale ? contents.shownSince : contents.useCount
                contents.pictures[key] = Picture(image: image, hasTransparency: image.hasTransparency, shrink: shrink, lastUse: lastUse)
                makeRoom(&contents, keeping: isStale ? nil : key)
            }
            finish(ImageChange(source: key.source, changesSize: image == nil))
        }
        if contents.withLock({ $0.printScale != nil }) { work() } else { Self.decoders.addOperation(work) }
    }

    private func makeRoom(_ contents: inout Contents, keeping key: PictureKey?) {
        var total = contents.pictures.values.reduce(0) { $0 + $1.byteCount }
        let shownSince = contents.shownSince
        while total > budget,
            let oldest = contents.pictures.filter({ $0.key != key && $0.value.lastUse <= shownSince }).min(by: { $0.value.lastUse < $1.value.lastUse })
        {
            total -= oldest.value.byteCount
            contents.pictures[oldest.key] = nil
        }
        guard total > budget, contents.shrink < Self.mostShrink else { return }
        contents.shrink += 1
        contents.shownSince = contents.useCount
    }

    private func report(_ change: ImageChange) {
        Task { @MainActor [self] in
            contents.withLock { $0.hasChanged = true }
            autoreleasepool { onChange?(change) }
        }
    }

    private func finish(_ change: ImageChange) {
        Task { @MainActor [self] in
            contents.withLock { $0.hasChanged = true }
            autoreleasepool { onChange?(change) }
            let waiters = contents.withLock { contents in
                contents.pendingCount -= 1
                guard contents.pendingCount == 0 else { return [CheckedContinuation<Void, Never>]() }
                defer { contents.waiters = [] }
                return contents.waiters
            }
            for waiter in waiters { waiter.resume() }
        }
    }

    func draw(
        _ source: String, in frame: CGRect, radius: CGFloat, placeholder: NSColor, backdrop: NSColor, backdropRadius: CGFloat, _ context: CGContext
    ) {
        guard frame.width > 0, frame.height > 0 else { return }
        let corner = min(radius, frame.width / 2, frame.height / 2)
        context.saveGState()
        defer { context.restoreGState() }
        let pixels = abs(context.convertToDeviceSpace(CGSize(width: 1, height: 1)).height)
        let least = contents.withLock { $0.printScale } ?? 1
        guard let (image, hasTransparency) = picture(for: source, size: frame.size, scale: max(least, pixels)) else {
            placeholder.setFill()
            context.addPath(CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.fillPath()
            return
        }
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if hasTransparency, isDark {
            let round = min(backdropRadius, frame.width / 2, frame.height / 2)
            backdrop.setFill()
            context.addPath(CGPath(roundedRect: frame, cornerWidth: round, cornerHeight: round, transform: nil))
            context.fillPath()
        }
        if corner > 0 {
            context.addPath(CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.clip()
        }
        context.interpolationQuality = .high
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: frame.size))
        let dimming = isDark ? self.dimming : 0
        guard dimming > 0 else { return }
        context.setFillColor(NSColor.black.withAlphaComponent(dimming).cgColor)
        context.fill(CGRect(origin: .zero, size: frame.size))
    }
}

extension CGImage {
    private static let transparencyCheckSide = 256

    fileprivate var hasTransparency: Bool {
        switch alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let scale = min(1, Double(Self.transparencyCheckSide) / Double(max(width, height)))
        let checkedWidth = max(1, Int((Double(width) * scale).rounded()))
        let checkedHeight = max(1, Int((Double(height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
            let context = CGContext(
                data: nil, width: checkedWidth, height: checkedHeight, bitsPerComponent: 8, bytesPerRow: checkedWidth, space: space,
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return true }
        context.interpolationQuality = .high
        context.draw(self, in: CGRect(x: 0, y: 0, width: checkedWidth, height: checkedHeight))
        guard let data = context.data else { return true }
        let alpha = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.bytesPerRow * checkedHeight)
        return alpha.contains { $0 < UInt8.max }
    }
}
