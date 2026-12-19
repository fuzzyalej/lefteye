import Foundation

extension Theme: Identifiable {
    public static let all = ThemeFile.standard.themes
    public static let plain = all[0]

    public func scaled(by scale: CGFloat) -> Theme {
        sized(text: scale, width: .medium)
    }

    public static func named(_ id: String) -> Theme? {
        all.first { $0.id == id }
    }

    func sized(text scale: CGFloat, width: PageWidth) -> Theme {
        let columnScale = width.scale
        guard scale != 1 || columnScale != 1 else { return Self.named(id) ?? self }
        return ThemeFile.load(scale: scale, columnScale: columnScale).themes.first { $0.id == id } ?? self
    }
}
