import Foundation

struct FontFamily: Decodable, Sendable {
    let family: String
    let css: String
    let native: String
    let file: String
    let hasItalic: Bool
}

struct ThemeFile: Decodable, Sendable {
    let version: Int
    let fonts: [String: FontFamily]
    let themes: [Theme]

    static let standard = load(scale: 1)

    private static let data: Data = {
        guard let url = Bundle.module.url(forResource: "themes", withExtension: "json"), let data = try? Data(contentsOf: url) else {
            fatalError("themes.json is missing from the LefteyeUI resources")
        }
        return data
    }()

    static func load(scale: CGFloat) -> ThemeFile {
        let decoder = JSONDecoder()
        decoder.userInfo[.themeScale] = scale
        do {
            return try decoder.decode(ThemeFile.self, from: data)
        } catch {
            fatalError("themes.json doesn't match Theme: \(error)")
        }
    }
}

extension Theme {
    public static let all = ThemeFile.standard.themes
    public static let plain = all[0]

    public func scaled(by scale: CGFloat) -> Theme {
        ThemeFile.load(scale: scale).themes.first { $0.id == id } ?? self
    }
}
