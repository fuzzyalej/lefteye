import AppKit
import LefteyeCore
import Testing
import os

@testable import LefteyeUI

@MainActor
final class OpenPage {
    let model: PageModel
    let controller: PageViewController
    let window: NSWindow
    private let closer: PageCloser

    var scrollView: NSScrollView { controller.scrollView }
    var images: ImageStore { controller.page.images }

    func location(of fragment: BlockFragment) -> Int {
        let contents = controller.page.storage
        return contents.offset(from: contents.documentRange.location, to: fragment.rangeInElement.location)
    }

    var textView: PageTextView { controller.textView }
    var layoutManager: NSTextLayoutManager { textView.textLayoutManager! }
    var storage: NSTextStorage { controller.page.storage.textStorage! }
    var theme: Theme { controller.page.theme }

    init(
        _ source: String, width: CGFloat? = nil, height: CGFloat = 900, theme: Theme = .plain, folder: URL? = nil,
        loader: (any ImageLoader)? = nil, imageBudget: Int = ImageStore.mostPictureBytes, staged: Bool = false
    ) {
        _ = NSApplication.shared
        model = staged ? PageModel(opening: source) : PageModel(source: source)
        let images = ImageStore(folder: folder, loader: loader ?? NoLoader(), budget: imageBudget)
        controller = PageViewController(model: model, theme: theme, baseURL: folder, images: images)
        window = PageWindowController.makeWindow(for: controller)
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: width ?? controller.standardSize.width, height: height))
        window.layoutIfNeeded()
        closer = PageCloser(controller: controller, window: window)
        layOut()
    }

    deinit {
        closer.close()
    }

    func layOut() {
        layoutManager.ensureLayout(for: controller.page.storage.documentRange)
    }

    func settleViewport() {
        layOut()
        layoutManager.textViewportLayoutController.layoutViewport()
    }

    var wideTables: [WideTableView] {
        textView.subviews.compactMap { $0 as? WideTableView }.sorted { $0.frame.minY < $1.frame.minY }
    }

    func activate(_ text: String?) {
        let source = model.source
        let offset = text.flatMap { source.range(of: $0) }.map { source.utf16.distance(from: source.startIndex, to: $0.lowerBound) }
        controller.apply(model.activate(at: offset))
        layOut()
    }

    func frame(of text: String) -> CGRect {
        let range = (storage.string as NSString).range(of: text)
        let contents = controller.page.storage
        let start = contents.location(contents.documentRange.location, offsetBy: range.location)!
        let end = contents.location(start, offsetBy: 1)!
        var frame = CGRect.null
        layoutManager.enumerateTextSegments(in: NSTextRange(location: start, end: end)!, type: .standard) { _, segment, _, _ in
            frame = frame.union(segment)
            return true
        }
        let origin = textView.textContainerOrigin
        return frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    var fragments: [BlockFragment] {
        var fragments: [BlockFragment] = []
        layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? BlockFragment { fragments.append(fragment) }
            return true
        }
        return fragments
    }

    var drawnLines: [DrawnTextLine] {
        fragments.flatMap { fragment in fragment.decoration.map(fragment.lines) ?? [] }
    }

    func hasInk(from left: CGFloat, to right: CGFloat, beside fragment: BlockFragment) -> Bool {
        let image = capture()
        let top = fragment.layoutFragmentFrame.minY + fragment.topMargin + textView.textContainerOrigin.y
        let bottom = fragment.layoutFragmentFrame.maxY + textView.textContainerOrigin.y
        for x in stride(from: left, to: right, by: 0.5) {
            for y in stride(from: top, to: bottom, by: 0.5)
            where !image.shows(theme.colors.light[.page], at: CGPoint(x: x, y: y)) { return true }
        }
        return false
    }

    var column: ClosedRange<CGFloat> {
        let left = textView.textContainerOrigin.x + theme.layout.gutter
        return left...(left + controller.page.columnWidth)
    }

    var lines: [String] {
        fragments.flatMap { fragment in
            fragment.textLineFragments.map { $0.attributedString.attributedSubstring(from: $0.characterRange).string }
        }
    }

    func capture() -> NSBitmapImageRep {
        controller.view.captured(pixelsPerPoint: 2)!
    }

    func redrawsUntilQuiet(rounds: Int, quietRounds: Int = 3) async -> Bool {
        var quiet = 0
        for _ in 0..<rounds where quiet < quietRounds {
            _ = capture()
            if images.isBusy {
                quiet = 0
                await images.settle()
            } else {
                quiet += 1
            }
            await Task.yield()
        }
        return quiet == quietRounds
    }
}

final class PageCloser: @unchecked Sendable {
    private let controller: PageViewController
    private let window: NSWindow

    @MainActor init(controller: PageViewController, window: NSWindow) {
        self.controller = controller
        self.window = window
    }

    func close() {
        guard Thread.isMainThread else { return DispatchQueue.main.async { self.close() } }
        MainActor.assumeIsolated {
            window.close()
            controller.close()
        }
    }
}

struct NoLoader: ImageLoader {
    func data(from url: URL) async throws -> Data {
        Issue.record("A request for \(url)")
        throw URLError(.notConnectedToInternet)
    }
}

extension NSBitmapImageRep {
    func shows(_ color: ThemeColor, at point: CGPoint) -> Bool {
        let scale = CGFloat(pixelsWide) / size.width
        var pixel = [Int](repeating: 0, count: samplesPerPixel)
        getPixel(&pixel, atX: Int(point.x * scale), y: Int(point.y * scale))
        return zip(pixel, [color.red, color.green, color.blue]).allSatisfy { abs(CGFloat($0) - $1 * 255) <= 2 }
    }
}

enum Fixture {
    static let searchMove = read(Bundle.module.url(forResource: "Fixtures/search-move", withExtension: "md")!)
    static let folder = Bundle.module.url(forResource: "Fixtures/search-move", withExtension: "md")!.deletingLastPathComponent()

    static let core: [URL] = {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LefteyeCoreTests/Fixtures")
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.pathExtension == "md" }.sorted { $0.path < $1.path }
    }()

    static func read(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

final class Watchdog: Sendable {
    private let timer: DispatchSourceTimer

    init(seconds: Int, _ message: String) {
        let silence = OSAllocatedUnfairLock(initialState: 0)
        timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
        timer.setEventHandler {
            let stalled = silence.withLock { seconds in
                seconds += 1
                return seconds
            }
            if stalled > seconds { fatalError("Watchdog: \(message) blocked the main thread for more than \(seconds) seconds") }
            DispatchQueue.main.async { silence.withLock { $0 = 0 } }
        }
        timer.resume()
    }

    func stop() {
        timer.cancel()
    }
}

enum Footprint {
    static func read() -> (current: UInt64, peak: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)))
    }
}
