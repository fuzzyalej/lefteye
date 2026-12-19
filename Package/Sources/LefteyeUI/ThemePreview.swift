import AppKit
import LefteyeCore

@MainActor
public enum ThemePreview {
    public static let size = NSSize(width: 320, height: 210)
    static let sample = """
        # Notes

        Plain words, **strong words**, and `code`.

        - A list item
        - [x] A finished task

        > A quote to finish.
        """

    public static func image(of theme: Theme, appearance: NSAppearance, pixelsPerPoint: CGFloat = 2) -> NSImage? {
        _ = NSApplication.shared
        let controller = PageViewController(model: PageModel(source: sample), theme: theme, baseURL: nil, imageLoader: nil)
        var options = controller.options
        options.textSize = TextSize.all[0]
        controller.options = options
        let window = PageWindowController.makeWindow(for: controller)
        window.appearance = appearance
        window.setContentSize(size)
        window.layoutIfNeeded()
        controller.textView.settleHeight()
        guard let bitmap = controller.view.captured(pixelsPerPoint: pixelsPerPoint) else { return nil }
        window.contentViewController = nil
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }
}
