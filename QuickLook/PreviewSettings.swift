import Foundation
import LefteyeUI

@MainActor
struct PreviewSettings {
    static let themeKey = "theme"

    let defaults: UserDefaults?

    static func app(of extensionIdentifier: String? = Bundle.main.bundleIdentifier) -> PreviewSettings {
        PreviewSettings(defaults: extensionIdentifier.map(appIdentifier(of:)).flatMap(UserDefaults.init(suiteName:)))
    }

    static func appIdentifier(of extensionIdentifier: String) -> String {
        guard let dot = extensionIdentifier.lastIndex(of: ".") else { return extensionIdentifier }
        return String(extensionIdentifier[..<dot])
    }

    var theme: Theme {
        defaults?.string(forKey: Self.themeKey).flatMap(Theme.named) ?? .plain
    }
}
