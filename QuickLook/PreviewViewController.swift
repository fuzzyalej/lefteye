import AppKit
import LefteyeUI
import QuickLookUI
import os

final class PreviewViewController: NSViewController, @preconcurrency QLPreviewingController {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "preview")

    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        view = NSView()
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let theme = PreviewSettings.app().theme
        let preview = try PagePreviewView(contentsOf: url, theme: theme)
        Self.log.info("Preview in theme \(theme.id, privacy: .public), shortened: \(preview.text.isShortened, privacy: .public)")
        preview.frame = view.bounds
        preview.autoresizingMask = [.width, .height]
        view.subviews = [preview]
        preferredContentSize = preview.standardSize
    }
}
