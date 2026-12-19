import AppKit
import Testing

@testable import LefteyeUI

@MainActor @Suite struct ThemeSwitchTests {
    @Test func theThemeStartsAsGiven() {
        let page = OpenPage("Words", theme: Theme.all[3])
        #expect(page.controller.theme.id == Theme.all[3].id)
    }

    @Test(arguments: Theme.all.map(\.id)) func switchingLooksLikeOpeningInTheTheme(id: String) throws {
        let theme = try #require(Theme.all.first { $0.id == id })
        let page = OpenPage(Fixture.searchMove, width: 1100)
        page.activate("What changes")
        page.controller.theme = theme
        let fresh = OpenPage(Fixture.searchMove, width: 1100, theme: theme)
        fresh.activate("What changes")
        #expect(page.controller.page.theme.id == id)
        #expect(Look(page.controller.page).firstDifference(from: Look(fresh.controller.page)) == nil)
        #expect(page.textView.backgroundColor == page.controller.page.color(.page))
        #expect(page.scrollView.backgroundColor == page.controller.page.color(.page))
    }

    @Test(arguments: Theme.all.map(\.id)) func theTextAtTheTopStaysInPlace(id: String) throws {
        let theme = try #require(Theme.all.first { $0.id == id })
        for top in [0, 700, 1_500, 2_200] as [CGFloat] {
            let page = OpenPage(Fixture.searchMove, height: 500)
            scroll(page, to: top)
            let before = topLine(page)
            page.controller.theme = theme
            page.settleViewport()
            let after = topLine(page)
            #expect(after.range.contains(before.range.lowerBound), "\(theme.name) at \(top): \(before) became \(after)")
            if top == 0 {
                #expect(page.scrollView.contentView.bounds.minY == 0, "\(theme.name)")
            } else if before.gap > 0 {
                #expect(abs(after.gap - before.gap) <= 1, "\(theme.name) at \(top): \(before.gap) became \(after.gap)")
            } else {
                #expect(after.gap <= 0 && after.gap > -after.height, "\(theme.name) at \(top): \(after.gap)")
            }
            page.controller.theme = .plain
            page.settleViewport()
            let back = topLine(page)
            #expect(back.range.contains(after.range.lowerBound), "back to Plain from \(theme.name) at \(top): \(after) became \(back)")
        }
    }

    @Test func theSelectionAndTheActiveBlockStay() {
        let page = OpenPage(Fixture.searchMove)
        page.activate("What changes")
        let active = page.model.activeIndex
        let range = (page.storage.string as NSString).range(of: "compete with orders")
        page.textView.setSelectedRange(range)
        for theme in Theme.all.dropFirst() + [.plain] {
            page.controller.theme = theme
            #expect(page.textView.selectedRange() == range, "\(theme.name)")
            #expect(page.model.activeIndex == active, "\(theme.name)")
        }
    }

    @Test func eachWindowKeepsItsOwnTheme() {
        let one = OpenPage(Fixture.searchMove)
        let two = OpenPage(Fixture.searchMove)
        let look = Look(two.controller.page)
        one.controller.theme = Theme.all[5]
        #expect(one.controller.theme.id == Theme.all[5].id)
        #expect(two.controller.theme.id == Theme.plain.id)
        #expect(two.controller.page.theme.id == Theme.plain.id)
        #expect(Look(two.controller.page).firstDifference(from: look) == nil)
    }

    @Test func theTextSizeStaysWhenTheThemeChanges() {
        let page = OpenPage(Fixture.searchMove, width: 2000)
        page.controller.makeTextBigger(nil)
        page.controller.theme = Theme.all[2]
        #expect(page.controller.theme.body.size == Theme.all[2].body.size)
        #expect(page.controller.page.theme.body.size == Theme.all[2].scaled(by: 1.15).body.size)
        page.controller.makeTextStandardSize(nil)
        #expect(page.controller.page.theme.body.size == Theme.all[2].body.size)
    }

    private func scroll(_ page: OpenPage, to y: CGFloat) {
        page.settleViewport()
        page.scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        page.scrollView.reflectScrolledClipView(page.scrollView.contentView)
        page.settleViewport()
    }

    private func topLine(_ page: OpenPage) -> (range: Range<Int>, gap: CGFloat, height: CGFloat) {
        let visible = page.scrollView.contentView.bounds.minY - page.textView.textContainerOrigin.y
        for fragment in page.fragments {
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY > visible else { continue }
            let start = page.location(of: fragment)
            for line in fragment.textLineFragments {
                let bounds = line.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY)
                if bounds.maxY > visible {
                    let range = line.characterRange
                    return ((start + range.location)..<(start + range.location + range.length), bounds.minY - visible, bounds.height)
                }
            }
            return (start..<(start + 1), frame.minY - visible, frame.height)
        }
        return (0..<0, 0, 0)
    }
}
