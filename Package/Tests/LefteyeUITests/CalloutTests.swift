import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct CalloutTests {
    nonisolated static let content = [
        "code": "```\ncode\n```", "list": "- item", "task": "- [ ] item", "table": "| a |\n|---|\n| 1 |", "quote": "> quote",
        "heading": "## Heading", "image": "![alt](x.png)", "rule": "***",
    ]
    private static let callout = Theme.plain.callout
    private static let contentTop = callout.padY + callout.lineHeight + callout.titleGap

    @Test(arguments: content.keys.sorted(), [0, 1, 2, 3])
    func contentStartsRightBelowTheTitle(kind: String, blankLines: Int) {
        let lines = Array(repeating: "", count: blankLines) + Self.content[kind]!.components(separatedBy: "\n")
        let page = OpenPage("> [!WARNING]\n" + lines.map { "> \($0)" }.joined(separator: "\n"))
        let fragments = page.fragments
        let start = location(ofBlock: page.model.blocks.count - 1, page)
        let first = fragments.first { $0.rangeInElement.location.compare(start) == .orderedSame }!
        #expect(top(of: first) - fragments[0].layoutFragmentFrame.minY == Self.contentTop)
        #expect(panels(fragments.last!)[0].bottom == 0)
    }

    @Test(arguments: ["manual", "briefing", "plain", "chapter"], content.keys.sorted() + ["blank"])
    func theTitleShowsWhateverComesFirst(theme id: String, kind: String) {
        let theme = Theme.all.first { $0.id == id }!
        func titleInk(_ body: String) -> Int {
            let lines = body.components(separatedBy: "\n").map { "> \($0)" }.joined(separator: "\n")
            let page = OpenPage("> [!WARNING]\n" + lines, width: 1200, theme: theme)
            let image = page.capture()
            let color = theme.colors.light[.warning as Callout].title
            var count = 0
            for y in stride(from: CGFloat(0), to: 200, by: 1) {
                let row = stride(from: CGFloat(0), to: 1200, by: 1).filter { image.shows(color, at: CGPoint(x: $0, y: y)) }.count
                if row < 200 { count += row }
            }
            return count
        }
        let reference = titleInk("text")
        let body = kind == "blank" ? "\ntext" : Self.content[kind]!
        #expect(Double(titleInk(body)) >= Double(reference) * 0.8, "\(id) \(kind)")
    }

    @Test(arguments: ["> [!NOTE]", "> [!NOTE]\n>", "> [!NOTE]\n>\n>", "> [!NOTE]\n\nafter", "before\n\n> [!NOTE]"])
    func aTitleAloneHasNoEmptyLine(source: String) {
        let page = OpenPage(source)
        let image = page.capture()
        let x = page.column.upperBound - 40
        let fill = page.theme.colors.light[.note as Callout].fill
        let height = stride(from: 0, to: 300, by: 0.5).filter { image.shows(fill, at: CGPoint(x: x, y: $0)) }.count
        #expect(CGFloat(height) / 2 == 2 * Self.callout.padY + Self.callout.lineHeight)
    }

    @Test(arguments: ["text\n\n- a\n-", "```\ncode\n```\n\n-", "-", "1. a\n2."]) func anEmptyLastItemShowsItsMarker(source: String) {
        let page = OpenPage(source)
        let image = page.capture()
        let frame = page.textView.emptyEnd!.frame
        let blank = page.theme.colors.light[.page]
        let marked = stride(from: frame.minX, to: frame.minX + page.theme.list.indent, by: 0.5).contains { x in
            stride(from: frame.minY, to: frame.maxY, by: 0.5).contains { !image.shows(blank, at: CGPoint(x: x, y: $0)) }
        }
        #expect(marked)
        #expect(image.shows(blank, at: CGPoint(x: frame.midX, y: frame.maxY - 1)))
    }

    @Test func openingTheTitleForEditingKeepsTheContentInPlace() {
        let page = OpenPage("> [!WARNING]\n> ```\n> code\n> ```")
        let before = page.frame(of: "code")
        page.activate("[!WARNING]")
        #expect(page.storage.string == "> [!WARNING]\ncode")
        #expect(page.frame(of: "code") == before)
    }

    @Test(arguments: Theme.all.map(\.id)) func contentStaysInsideTheBoxInEveryTheme(id: String) {
        let page = OpenPage("> [!WARNING]\n>\n> - item\n\nafter", theme: Theme.all.first { $0.id == id }!)
        let item = page.fragments[2]
        let distance = item.layoutFragmentFrame.minY + item.topMargin
        let callout = page.theme.callout
        #expect(distance <= callout.lineTop + callout.padY + callout.lineHeight + callout.titleGap)
        #expect(distance >= callout.lineTop + callout.padY)
    }

    @Test func aHeadingAfterANestedQuoteKeepsItsSpace() {
        let page = OpenPage("> [!NOTE]\n> text\n>\n> > nested\n>\n> ## Heading")
        let nested = page.frame(of: "nested")
        let heading = page.frame(of: "Heading")
        #expect(heading.minY - nested.maxY == Theme.plain.headings[1].spaceBefore)
    }

    @Test(arguments: ["after", "> [!TIP]\n> after"]) func aHeadingAtTheEndOfACalloutKeepsItsSpaceInside(next: String) {
        let page = OpenPage("> [!NOTE]\n> text\n>\n> ## Heading\n\n\(next)")
        #expect(page.fragments.last!.layoutFragmentFrame.minY == page.fragments.dropLast().last!.layoutFragmentFrame.maxY)
        let neighborhood = Neighborhood(blocks: page.model.blocks, theme: .plain)
        #expect(neighborhood.gap(above: page.model.blocks.count - 1) == Theme.plain.layout.blockGap)
    }

    @Test func theLanguageLabelCoversOnlyTheTopLine() {
        let page = OpenPage("```bash\none\ntwo\nthree\n```", theme: Theme.all.first { $0.id == "console" }!)
        #expect(page.fragments.map { panels($0).count } == [2, 1, 1])
    }

    private func panels(_ fragment: BlockFragment) -> [Panel] {
        fragment.decoration?.background.compactMap { $0 as? Panel } ?? []
    }

    private func top(of fragment: BlockFragment) -> CGFloat {
        let rule = fragment.decoration?.foreground.compactMap { $0 as? RuleMarker }.first
        let own = panels(fragment).dropFirst().last?.top
        return fragment.layoutFragmentFrame.minY + (rule?.top ?? own ?? fragment.topMargin)
    }

    private func location(ofBlock index: Int, _ page: OpenPage) -> any NSTextLocation {
        let contents = page.controller.page.storage
        let start = page.controller.page.range(ofBlock: index).location
        return contents.location(contents.documentRange.location, offsetBy: start)!
    }
}
