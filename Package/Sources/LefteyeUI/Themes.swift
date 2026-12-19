import Foundation

extension Theme: Identifiable {
    public static let all = ThemeFile.standard.themes
    public static let plain = all[0]

    public func scaled(by scale: CGFloat) -> Theme {
        ThemeFile.load(scale: scale).themes.first { $0.id == id } ?? self
    }
}
