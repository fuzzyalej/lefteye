import AppKit

@MainActor
public final class HelpLink: NSObject {
    public static let address = "https://github.com/fuzzyalej/lefteye#readme"

    var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }

    @objc public func showLefteyeHelp(_ sender: Any?) {
        guard let url = URL(string: Self.address) else { return }
        openURL(url)
    }
}
