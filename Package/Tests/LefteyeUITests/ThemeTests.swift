import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct ThemeTests {
    @Test func allThemesAreInOrder() {
        #expect(Theme.all.map(\.name) == ["Plain", "Chapter", "Manual", "Console", "Lamp", "Clear", "Briefing", "Draft"])
        #expect(Theme.all.map(\.number) == Array(1...8))
        #expect(Theme.plain.id == "plain")
        #expect(Theme.all.allSatisfy { $0.headings.map(\.level) == Array(1...6) })
    }

    @Test func idsAndNamesAreUniqueAndFollowTheFile() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LefteyeUI/Resources/themes.json")
        let data = try Data(contentsOf: url)
        let file = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let themes = try #require(file["themes"] as? [[String: Any]])
        #expect(Theme.all.map(\.id) == themes.compactMap { $0["id"] as? String })
        #expect(Set(Theme.all.map(\.id)).count == Theme.all.count)
        #expect(Set(Theme.all.map(\.name)).count == Theme.all.count)
    }

    @Test func everyThemeHasALightAndADarkVersion() {
        for theme in Theme.all {
            #expect(luminance(theme.colors.light[.page]) > luminance(theme.colors.dark[.page]), "\(theme.name)")
            #expect(luminance(theme.colors.light[.text]) < luminance(theme.colors.dark[.text]), "\(theme.name)")
        }
    }

    @Test(arguments: Theme.all.map(\.id)) func textIsReadableOnItsBackground(id: String) throws {
        let theme = try #require(Theme.all.first { $0.id == id })
        for (mode, colors) in [("light", theme.colors.light), ("dark", theme.colors.dark)] {
            for (name, text, background) in readablePairs(theme, colors) {
                #expect(contrast(text, background) >= 4.5, "\(theme.name) \(mode): \(name) is \(contrast(text, background))")
            }
        }
    }

    @Test(arguments: Theme.all.map(\.id)) func changeMarksStandOutFromThePage(id: String) throws {
        let theme = try #require(Theme.all.first { $0.id == id })
        for (mode, colors) in [("light", theme.colors.light), ("dark", theme.colors.dark)] {
            for name in [ColorName.changeMark, .removalMark] {
                #expect(contrast(colors[name], colors[.page]) >= 3, "\(theme.name) \(mode): \(name) is \(contrast(colors[name], colors[.page]))")
            }
        }
        #expect(theme.changes.barWidth > 0 && theme.changes.removalSize > 0 && theme.changes.fadeTime > 0)
        #expect(theme.changes.barOffset + theme.changes.barWidth < theme.layout.narrowMargin)
    }

    private func readablePairs(_ theme: Theme, _ colors: Theme.Colors) -> [(String, ThemeColor, ThemeColor)] {
        let page = colors[.page]
        let code = theme.code.fill ? colors[.codeFill] : page
        let inline = theme.inlineCode.fill ? colors[.inlineFill] : page
        let quote = theme.quote.fill ? colors[.quoteFill] : page
        let header = theme.table.headerFill ? colors[.tableHeaderFill] : page
        let stripe = theme.table.stripes ? colors[.tableStripe] : page
        var pairs: [(String, ThemeColor, ThemeColor)] = [
            ("text", colors[.text], page), ("secondary", colors[.secondary], page), ("link", colors[.link], page),
            ("symbol", colors[.symbol], page), ("marker", colors[.marker], page), ("heading", colors[.heading], page),
            ("headingMinor", colors[.headingMinor], page), ("codeText", colors[.codeText], code),
            ("codeSymbol", colors[.codeSymbol], code), ("inlineText", colors[.inlineText], inline),
            ("link on inline code", colors[.link], inline), ("quoteText", colors[.quoteText], quote),
            ("link in a quote", colors[.link], quote), ("tableHeaderText", colors[.tableHeaderText], header),
            ("text on a stripe", colors[.text], stripe), ("link on a stripe", colors[.link], stripe),
        ]
        if theme.code.languageLabel != .none { pairs.append(("language label", colors[.secondary], code)) }
        if theme.headings.contains(where: { $0.fill != nil }) {
            pairs.append(("headingOnFill", colors[.headingOnFill], colors[.headingFill]))
        }
        for kind in Callout.allCases {
            let fill = theme.callout.fill ? colors[kind].fill : page
            let titleFill = theme.callout.fill || theme.callout.sideFill ? colors[kind].fill : page
            pairs.append(("\(kind) text", colors[kind].text, fill))
            pairs.append(("\(kind) title", colors[kind].title, titleFill))
            pairs.append(("link in \(kind)", colors[.link], fill))
            pairs.append(("inline code in \(kind)", colors[.inlineText], theme.inlineCode.fill ? colors[.inlineFill] : fill))
        }
        return pairs
    }

    @Test func everyFontIsInstalled() {
        let book = FontBook()
        let fonts = ThemeFile.standard.fonts.keys.map { book.font(.init(family: $0, size: 17, weight: 400)) }
        #expect(Set(fonts.map(\.fontName)).count == ThemeFile.standard.fonts.count)
        #expect(fonts.allSatisfy { $0.pointSize == 17 })
    }

    @Test func everyFaceComesFromTheSystemFontFolders() {
        let book = FontBook()
        let folders = ["/System/Library/Fonts/", "/System/Library/Fonts/Supplemental/"]
        for (key, family) in ThemeFile.standard.fonts {
            #expect(FileManager.default.fileExists(atPath: family.file), "\(family.family)")
            #expect(folders.contains { family.file.hasPrefix($0) && !family.file.dropFirst($0.count).contains("/") }, "\(family.file)")
            for weight in [300, 400, 500, 600, 700] {
                for isItalic in [false, true] {
                    let font = book.font(.init(family: key, size: 17, weight: weight, isItalic: isItalic))
                    #expect(comes(font, from: family), "\(family.family) \(weight) \(isItalic) is \(font.fontName)")
                }
            }
        }
    }

    @Test func everyThemeUsesItsOwnFonts() {
        let book = FontBook()
        for theme in Theme.all {
            for role in [Theme.FontRole.body, .heading, .code, .label] {
                let key = theme.fonts[role]
                let family = ThemeFile.standard.fonts[key]!
                let font = book.font(.init(family: key, size: theme.body.size, weight: theme.body.weight))
                #expect(comes(font, from: family), "\(theme.name) \(role) is \(font.fontName)")
            }
        }
    }

    @Test func aSlantKeepsTheLetterSpacing() throws {
        let lamp = try #require(Theme.all.first { $0.emphasis.style == .slant })
        let book = FontBook()
        let request = FontBook.Request(family: lamp.fonts.body, size: lamp.body.size, weight: lamp.body.weight)
        var slanted = request
        slanted.slant = lamp.emphasis.angle
        let text = "without changing the results people see"
        let upright = NSAttributedString(string: text, attributes: [.font: book.font(request)]).size().width
        let sloped = NSAttributedString(string: text, attributes: [.font: book.font(slanted)]).size().width
        #expect(abs(sloped - upright) < upright * 0.01, "\(upright) became \(sloped)")
        #expect(book.font(slanted).pointSize == lamp.body.size)
    }

    @Test func trackedTextKeepsThePaddingBeforeInlineCode() throws {
        let clear = try #require(Theme.all.first { $0.body.tracking != 0 && $0.inlineCode.padX > 0 })
        let page = OpenPage("The shop stops querying the `products` table.", theme: clear)
        let space = (page.storage.string as NSString).range(of: " products").location
        try #require(space != NSNotFound)
        #expect(page.storage.attribute(.tracking, at: space, effectiveRange: nil) == nil)
        #expect(page.storage.attribute(.kern, at: space, effectiveRange: nil) as? CGFloat == clear.inlineCode.padX + clear.body.tracking)
        #expect(page.storage.attribute(.tracking, at: space - 1, effectiveRange: nil) as? CGFloat == clear.body.tracking)
    }

    @Test func captionsUseTheirOwnTracking() {
        for theme in Theme.all {
            #expect(theme.placeholderText.tracking == theme.image.altTracking, "\(theme.name)")
            #expect(theme.image.altTracking == 0, "\(theme.name): the design draws captions without tracking")
        }
    }

    @Test(arguments: Theme.all.map(\.id)) func anOpenCodeBlockStaysReadable(id: String) throws {
        let theme = try #require(Theme.all.first { $0.id == id })
        let page = OpenPage("Text\n\n```bash\ncd `search-api`\n```\n\n| a | b |\n| - | - |\n| 1 | 2 |", theme: theme)
        page.activate("cd ")
        let text = page.storage.string as NSString
        let code = text.range(of: "cd `search-api`")
        try #require(code.location != NSNotFound && text.range(of: "```bash").location != NSNotFound)
        var location = code.location
        while location < NSMaxRange(code) {
            var range = NSRange()
            #expect(page.storage.attribute(.inlineCode, at: location, effectiveRange: &range) == nil, "\(theme.name)")
            location = NSMaxRange(range)
        }
        let fence = page.storage.attribute(.foregroundColor, at: text.range(of: "```bash").location, effectiveRange: nil) as? NSColor
        #expect(fence == page.controller.page.color(.codeSymbol), "\(theme.name)")
        page.activate("| 1 |")
        let row = (page.storage.string as NSString).range(of: "| 1 |")
        try #require(row.location != NSNotFound)
        let cell = page.storage.attribute(.foregroundColor, at: row.location + 2, effectiveRange: nil) as? NSColor
        #expect(cell == page.controller.page.color(.text), "\(theme.name)")
    }

    @Test(arguments: [0.75, 1.15, 1.5, 3.0]) func sizesScaleTogether(scale: CGFloat) {
        let theme = Theme.plain
        let scaled = theme.scaled(by: scale)
        let pairs: [(CGFloat, CGFloat)] = [
            (theme.body.size, scaled.body.size), (theme.body.lineHeight, scaled.body.lineHeight),
            (theme.layout.columnWidth, scaled.layout.columnWidth), (theme.layout.gutter, scaled.layout.gutter),
            (theme.layout.paragraphGap, scaled.layout.paragraphGap), (theme.headings[0].size, scaled.headings[0].size),
            (theme.headings[1].spaceBefore, scaled.headings[1].spaceBefore), (theme.list.indent, scaled.list.indent),
            (theme.checkbox.size, scaled.checkbox.size), (theme.quote.barWidth, scaled.quote.barWidth),
            (theme.callout.iconSize, scaled.callout.iconSize), (theme.callout.padX, scaled.callout.padX),
            (theme.code.size, scaled.code.size), (theme.code.radius, scaled.code.radius), (theme.inlineCode.padX, scaled.inlineCode.padX),
            (theme.table.cellPadX, scaled.table.cellPadX), (theme.frontMatter.columnGap, scaled.frontMatter.columnGap),
            (theme.rule.space, scaled.rule.space),
        ]
        for (original, result) in pairs { #expect(abs(original * scale - result) <= 0.5) }
        #expect(scaled.body.weight == theme.body.weight)
        #expect(scaled.code.wrapIndent == theme.code.wrapIndent)
    }

    private func comes(_ font: NSFont, from family: FontFamily) -> Bool {
        let path = (CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)?.path ?? ""
        if path.hasPrefix((family.file as NSString).deletingPathExtension) { return true }
        return family.native.hasPrefix("system font") && path.isEmpty && (font.familyName ?? "").hasPrefix(".AppleSystemUIFont")
    }

    private func contrast(_ one: ThemeColor, _ two: ThemeColor) -> CGFloat {
        let values = [luminance(one), luminance(two)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }

    private func luminance(_ color: ThemeColor) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }
}
