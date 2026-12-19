import AppKit

public enum PageWidth: String, CaseIterable, Sendable {
    case narrow, medium, wide

    var scale: CGFloat {
        let widths = ThemeFile.standard.pageWidths
        return switch self {
        case .narrow: widths.narrow
        case .medium: widths.medium
        case .wide: widths.wide
        }
    }
}

public enum ImageDimming: String, CaseIterable, Sendable {
    case never, inLamp, inAllThemes

    static let lampID = "lamp"

    public func dims(_ theme: Theme) -> Bool {
        switch self {
        case .never: false
        case .inLamp: theme.id == Self.lampID
        case .inAllThemes: true
        }
    }
}

public struct TextSize: Hashable, Sendable {
    public static let all = Zoom.scales.indices.map { TextSize(zoom: Zoom(index: $0)) }
    public static let medium = TextSize(zoom: .standard)

    let zoom: Zoom

    public var step: Int { zoom.index }
    public var scale: CGFloat { zoom.scale }

    public init?(step: Int) {
        guard Zoom.scales.indices.contains(step) else { return nil }
        zoom = Zoom(index: step)
    }

    init(zoom: Zoom) {
        self.zoom = zoom
    }

    public static func nearest(toScale scale: CGFloat) -> TextSize {
        all.min { abs($0.scale - scale) < abs($1.scale - scale) } ?? .medium
    }
}

public struct PageOptions: Sendable {
    public var theme = Theme.plain
    public var textSize = TextSize.medium
    public var pageWidth = PageWidth.medium
    public var imageDimming = ImageDimming.inLamp
    public var wrapsCode = true
    public var loadsWebImages = false
    public var checksSpelling = true
    public var usesSmartPunctuation = false

    public init() {}

    var dimming: CGFloat {
        imageDimming.dims(theme) ? theme.image.dimming : 0
    }

    func changesLayout(from other: PageOptions) -> Bool {
        theme.id != other.theme.id || textSize != other.textSize || pageWidth != other.pageWidth || wrapsCode != other.wrapsCode
    }
}

extension PageOptions: Equatable {
    public static func == (one: PageOptions, other: PageOptions) -> Bool {
        !one.changesLayout(from: other) && one.imageDimming == other.imageDimming && one.loadsWebImages == other.loadsWebImages
            && one.checksSpelling == other.checksSpelling && one.usesSmartPunctuation == other.usesSmartPunctuation
    }
}

extension MarkdownDocument {
    private static let openPages = NSHashTable<PageViewController>.weakObjects()

    public static var pageOptions = PageOptions() {
        didSet {
            for page in openPages.allObjects { page.options = pageOptions }
        }
    }

    static func adopt(_ page: PageViewController) {
        openPages.add(page)
        page.options = pageOptions
    }
}

extension PageViewController {
    public var options: PageOptions {
        get {
            var options = appliedOptions
            options.theme = baseTheme
            return options
        }
        set { use(newValue) }
    }

    private func use(_ options: PageOptions) {
        let old = self.options
        appliedOptions = options
        baseTheme = options.theme
        textView.useEditing(options)
        page.images.dimming = options.dimming
        page.images.loadsWebImages = options.loadsWebImages
        if options.loadsWebImages, !old.loadsWebImages { page.images.load(page.imageSources) }
        if options.changesLayout(from: old) {
            if options.textSize != old.textSize { zoom = options.textSize.zoom }
            page.wrapsCode = options.wrapsCode
            restyle()
            if options.pageWidth != old.pageWidth { textView.keepingTopLine { fitWindowToPage() } }
        } else if options.dimming != old.dimming {
            textView.redrawImages()
        }
    }

    var effectiveTheme: Theme {
        theme.sized(text: zoom.scale, width: appliedOptions.pageWidth)
    }

    private func fitWindowToPage() {
        guard isViewLoaded, let window = view.window else { return }
        let wanted = standardSize.width
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.width < wanted else { return }
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        var frame = window.frameRect(forContentRect: NSRect(x: content.midX - wanted / 2, y: content.minY, width: wanted, height: content.height))
        if let screen {
            frame.size.width = min(frame.width, screen.width)
            frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
        }
        window.setFrame(frame.integral, display: true)
    }
}

extension PageTextView {
    override var isAutomaticSpellingCorrectionEnabled: Bool {
        get { false }
        set {}
    }

    override var isAutomaticTextReplacementEnabled: Bool {
        get { false }
        set {}
    }

    override var enabledTextCheckingTypes: NSTextCheckingTypes {
        get { super.enabledTextCheckingTypes & ~Self.changingCheckingTypes }
        set { super.enabledTextCheckingTypes = newValue & ~Self.changingCheckingTypes }
    }

    private static var changingCheckingTypes: NSTextCheckingTypes {
        NSTextCheckingResult.CheckingType.correction.rawValue | NSTextCheckingResult.CheckingType.replacement.rawValue
    }

    func useEditing(_ options: PageOptions) {
        isContinuousSpellCheckingEnabled = options.checksSpelling
        usesSmartPunctuation = options.usesSmartPunctuation
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
    }

    func redrawImages() {
        needsDisplay = true
        for view in subviews { view.needsDisplay = true }
        for view in wideTableViews { view.documentView?.needsDisplay = true }
    }
}
