import AppKit
import LefteyeCore
import UniformTypeIdentifiers

@objc(MarkdownDocument)
public final class MarkdownDocument: NSDocument {
    private(set) var source = SourceText(data: Data())
    private(set) var model = PageModel(source: "")

    public nonisolated static let markdownType = "net.daringfireball.markdown"
    public nonisolated static let plainTextType = UTType.plainText.identifier

    public nonisolated override class var readableTypes: [String] { [markdownType, plainTextType] }

    public nonisolated static func canRead(type: String) -> Bool {
        if readableTypes.contains(type) { return true }
        guard let candidate = UTType(type) else { return false }
        return readableTypes.compactMap(UTType.init).contains { candidate.conforms(to: $0) }
    }

    nonisolated static func isText(_ source: SourceText) -> Bool {
        !source.text.utf8.contains(0)
    }

    public nonisolated override func read(from data: Data, ofType typeName: String) throws {
        let source = SourceText(data: data)
        guard Self.isText(source) else { throw UnreadableFile() }
        MainActor.assumeIsolated {
            self.source = source
            model = PageModel(source: source.text)
        }
    }

    public override func makeWindowControllers() {
        let page = PageViewController(model: model, theme: .plain, baseURL: fileURL?.deletingLastPathComponent())
        addWindowController(PageWindowController(page: page))
    }
}

struct UnreadableFile: LocalizedError {
    var errorDescription: String? { "This file isn’t text." }
    var recoverySuggestion: String? { "Lefteye opens markdown and other plain text files." }
}

final class PageWindowController: NSWindowController, NSWindowDelegate {
    private static let frameName = "Page"

    init(page: PageViewController) {
        MarkdownDocument.adopt(page)
        let window = Self.makeWindow(for: page)
        super.init(window: window)
        window.delegate = self
        place(window, size: page.standardSize)
    }

    static func makeWindow(for page: PageViewController) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: page.standardSize), styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = page.page.color(.page)
        window.contentMinSize = NSSize(width: page.page.theme.window.minWidth, height: page.page.theme.window.minHeight)
        return window
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func place(_ window: NSWindow, size: NSSize) {
        shouldCascadeWindows = true
        guard !window.setFrameUsingName(Self.frameName) else { return }
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(origin: .zero, size: size)
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.size = NSSize(width: min(frame.width, screen.width), height: screen.height)
        frame.origin = NSPoint(x: (screen.midX - frame.width / 2).rounded(), y: screen.minY)
        window.setFrame(frame, display: false)
        shouldCascadeWindows = false
    }

    func windowDidEndLiveResize(_ notification: Notification) { rememberFrame() }
    func windowDidMove(_ notification: Notification) { rememberFrame() }
    func windowWillClose(_ notification: Notification) { rememberFrame() }

    private func rememberFrame() {
        window?.saveFrame(usingName: Self.frameName)
    }
}
