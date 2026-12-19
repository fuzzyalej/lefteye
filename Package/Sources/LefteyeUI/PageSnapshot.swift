import AppKit
import LefteyeCore

@MainActor
public struct PageSnapshot {
    public enum Mode: String, CaseIterable, Sendable {
        case light, dark

        var appearance: NSAppearance? { NSAppearance(named: self == .light ? .aqua : .darkAqua) }
    }

    public var width: CGFloat?
    public var pixelsPerPoint: CGFloat = 2
    public var activeText: String?
    public var theme = Theme.plain
    public var baseURL: URL?

    public init() {}

    public func png(of source: String, title: String, mode: Mode) async throws -> Data {
        _ = NSApplication.shared
        let model = PageModel(source: source)
        let controller = PageViewController(model: model, theme: theme, baseURL: baseURL)
        let window = PageWindowController.makeWindow(for: controller)
        window.title = title
        window.appearance = mode.appearance
        if let activeText, let range = source.range(of: activeText) {
            controller.apply(model.activate(at: source.utf16.distance(from: source.startIndex, to: range.lowerBound)))
        }
        let size = controller.standardSize
        window.setContentSize(NSSize(width: width ?? size.width, height: size.height))
        window.setContentSize(NSSize(width: width ?? size.width, height: controller.fullHeight))
        window.layoutIfNeeded()
        await controller.showImages()
        guard
            let view = window.contentView?.superview,
            let data = view.captured(pixelsPerPoint: pixelsPerPoint)?.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

extension NSView {
    func captured(pixelsPerPoint: CGFloat) -> NSBitmapImageRep? {
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * pixelsPerPoint), pixelsHigh: Int(bounds.height * pixelsPerPoint),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)?.retagging(with: .sRGB)
        guard let image else { return nil }
        image.size = bounds.size
        cacheDisplay(in: bounds, to: image)
        return image
    }
}

extension PageViewController {
    func showImages() async {
        _ = view.captured(pixelsPerPoint: 2)
        while page.images.isBusy {
            await page.images.settle()
            _ = view.captured(pixelsPerPoint: 2)
        }
    }

    var fullHeight: CGFloat {
        guard let layoutManager = textView.textLayoutManager else { return view.bounds.height }
        view.layoutSubtreeIfNeeded()
        layoutManager.ensureLayout(for: page.storage.documentRange)
        let layout = page.theme.layout
        return (layoutManager.usageBoundsForTextContainer.maxY + layout.topInset + layout.bottomInset).rounded(.up)
    }
}
