import Foundation

struct FontFamily: Decodable, Sendable {
    let family: String
    let css: String
    let native: String
    let file: String
    let hasItalic: Bool
}

struct PageWidths: Decodable, Sendable {
    let narrow: CGFloat
    let medium: CGFloat
    let wide: CGFloat
}

struct ThemeFile: Decodable, Sendable {
    let version: Int
    let pageWidths: PageWidths
    let fonts: [String: FontFamily]
    let themes: [Theme]

    static let standard = load(scale: 1)

    private static let data: Data = {
        guard let url = Bundle.module.url(forResource: "themes", withExtension: "json"), let data = try? Data(contentsOf: url) else {
            fatalError("themes.json is missing from the LefteyeUI resources")
        }
        return data
    }()

    static func load(scale: CGFloat, columnScale: CGFloat = 1) -> ThemeFile {
        let decoder = JSONDecoder()
        decoder.userInfo[.themeScale] = scale
        decoder.userInfo[.columnScale] = columnScale
        do {
            return try decoder.decode(ThemeFile.self, from: data)
        } catch {
            fatalError("themes.json doesn't match Theme: \(error)")
        }
    }
}
