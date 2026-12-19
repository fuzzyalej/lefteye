import AppKit
import Testing

@testable import LefteyeUI

@MainActor @Suite struct ThemeTests {
    @Test func allThemesAreInOrder() {
        #expect(Theme.all.map(\.name) == ["Plain", "Chapter", "Manual", "Console", "Lamp", "Clear", "Briefing", "Draft"])
        #expect(Theme.all.map(\.number) == Array(1...8))
        #expect(Theme.plain.id == "plain")
        #expect(Theme.all.allSatisfy { $0.headings.map(\.level) == Array(1...6) })
    }

    @Test func textIsReadableOnThePage() {
        for theme in Theme.all {
            for colors in [theme.colors.light, theme.colors.dark] {
                for name in [ColorName.text, .secondary] {
                    #expect(contrast(colors[name], colors[.page]) >= 4.5, "\(theme.name) \(name)")
                }
            }
        }
    }

    @Test func everyFontIsInstalled() {
        let book = FontBook()
        let fonts = ThemeFile.standard.fonts.keys.map { book.font(.init(family: $0, size: 17, weight: 400)) }
        #expect(Set(fonts.map(\.fontName)).count == ThemeFile.standard.fonts.count)
        #expect(fonts.allSatisfy { $0.pointSize == 17 })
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

    private func contrast(_ one: ThemeColor, _ two: ThemeColor) -> CGFloat {
        let values = [luminance(one), luminance(two)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }

    private func luminance(_ color: ThemeColor) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }
}
