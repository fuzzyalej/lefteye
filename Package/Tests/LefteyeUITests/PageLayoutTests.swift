import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct PageLayoutTests {
    private static let theme = Theme.plain
    nonisolated static let blocks = [
        "paragraph": "Words", "item": "- item", "code": "```\ncode\n```", "quote": "> quote", "callout": "> [!NOTE]\n> callout",
        "rule": "***", "heading 1": "# One", "heading 2": "## Two", "heading 6": "###### Six", "table": "| a |\n|---|\n| 1 |",
        "image": "![alt](x.png)",
    ]

    @Test(arguments: blocks.keys.sorted(), blocks.keys.sorted())
    func spaceBetweenBlocksFollowsTheDefinitions(first: String, second: String) {
        let page = OpenPage("\(Self.blocks[first]!)\n\n\(Self.blocks[second]!)")
        let expected = space(first, second)
        let previous = page.model.blocks[0].block
        let next = page.model.blocks[page.model.blocks.count - 1].block
        #expect(page.theme.gap(between: previous, and: next, sharedBoxes: 0) == expected)
        let boxes = page.fragments.map { PaintedBox($0) }
        guard let split = page.fragments.firstIndex(where: { location($0, page) >= page.controller.page.range(ofBlock: 1).location }) else {
            return
        }
        #expect(boxes[split].top - boxes[split - 1].bottom == expected, "\(first), then \(second)")
    }

    @Test func frontMatterHasItsOwnSpace() {
        let page = OpenPage("---\na: b\n---\n\n# One")
        #expect(page.fragments[1].topMargin == Self.theme.frontMatter.spaceAfter)
    }

    @Test func usesTextKit2() {
        let page = OpenPage(Fixture.searchMove)
        page.activate("What changes")
        _ = page.capture()
        page.textView.selectAll(nil)
        page.controller.makeTextBigger(nil)
        #expect(page.textView.textLayoutManager != nil)
        #expect(page.textView.textContentStorage === page.controller.page.storage)
    }

    @Test(arguments: [
        "Move search out", "What changes", "Settings", "A worker copies", "Everything else", "Fill the index", "Agree on", "Write the undo",
    ])
    func activatingKeepsTheTextInPlace(text: String) {
        let page = OpenPage(Fixture.searchMove)
        let before = page.frame(of: text)
        page.activate(text)
        #expect(page.model.activeIndex != nil)
        let after = page.frame(of: text)
        #expect(abs(before.minX - after.minX) < 1)
        #expect(abs(before.minY - after.minY) < 1)
        page.activate(nil)
        #expect(page.frame(of: text) == before)
    }

    @Test func wrappedLinesOfAnActiveBlockStayInPlace() {
        let words = Array(repeating: "words", count: 60).joined(separator: " ")
        let page = OpenPage("- \(words)")
        let before = page.fragments[0].textLineFragments.map { $0.typographicBounds.minX + page.fragments[0].layoutFragmentFrame.minX }
        page.activate("words")
        let after = page.fragments[0].textLineFragments.map { $0.typographicBounds.minX + page.fragments[0].layoutFragmentFrame.minX }
        #expect(before.count == after.count)
        #expect(zip(before, after).dropFirst().allSatisfy { abs($0 - $1) < 1 })
    }

    @Test func linesBreakAsInTheDesign() {
        let lines = OpenPage(Fixture.searchMove).lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for line in [
            "Search runs on the same Postgres server as checkout. When people search, their",
            "queries compete with orders for memory and disk. On 3 November that cost us 41",
            "minutes of failed checkouts. This plan moves search to its own service without",
            "search-api, that reads from its own index.",
            "The public API keeps the same URLs and response format, so the mobile apps don’t",
            "We don’t need clever search. We need search that can fail without taking checkout",
            "./bin/fill-index --source sample-catalog.json --batch-size 500",
            "Don’t delete the products_live index to fix a stuck worker. Search stays empty until a",
            "Questions? Ask in #search-move, or add a comment to this file before 19 December.",
        ] { #expect(lines.contains(line), "\(line)") }
    }

    @Test func sizesScaleTogether() {
        let page = OpenPage(Fixture.searchMove, width: 2000)
        let lines = page.lines
        let width = page.controller.page.columnWidth
        page.controller.makeTextBigger(nil)
        page.layOut()
        #expect(page.controller.page.columnWidth == (width * 1.15).rounded())
        #expect(page.lines.count == lines.count)
        page.controller.makeTextStandardSize(nil)
        page.layOut()
        #expect(page.controller.page.columnWidth == width)
        #expect(page.lines == lines)
    }

    @Test func darkModeChangesColorsWithoutRebuildingText() {
        let page = OpenPage("Words\n\n```\ncode\n```")
        let observer = EditCounter(page.storage)
        let code = page.fragments[1].layoutFragmentFrame.offsetBy(dx: 0, dy: page.textView.textContainerOrigin.y)
        let point = CGPoint(x: page.window.frame.width / 2, y: code.midY)
        let light = page.capture()
        page.window.appearance = NSAppearance(named: .darkAqua)
        let dark = page.capture()
        #expect(light.shows(Self.theme.colors.light[.page], at: CGPoint(x: 5, y: 5)))
        #expect(light.shows(Self.theme.colors.light[.codeFill], at: point))
        #expect(dark.shows(Self.theme.colors.dark[.page], at: CGPoint(x: 5, y: 5)))
        #expect(dark.shows(Self.theme.colors.dark[.codeFill], at: point))
        #expect(observer.count == 0)
    }

    @Test func selectionShowsOverCode() {
        let page = OpenPage("```\ncode\nmore\n```")
        let line = page.fragments[0].layoutFragmentFrame.offsetBy(dx: 0, dy: page.textView.textContainerOrigin.y)
        let point = CGPoint(x: page.window.frame.width / 2, y: line.maxY - 4)
        let fill = Self.theme.colors.light[.codeFill]
        #expect(page.capture().shows(fill, at: point))
        page.textView.selectAll(nil)
        page.textView.layoutSubtreeIfNeeded()
        #expect(!page.capture().shows(fill, at: point))
    }

    @Test func codeHasOneContinuousFill() {
        let page = OpenPage("```\n\(Array(repeating: "line", count: 12).joined(separator: "\n"))\n```", theme: .plain.scaled(by: 1.15))
        let image = page.capture()
        let origin = page.textView.textContainerOrigin.y
        let top = page.fragments[0].layoutFragmentFrame.minY + origin
        let bottom = page.fragments[11].layoutFragmentFrame.maxY + origin
        let x = page.window.frame.width / 2
        for y in stride(from: top + 1, to: bottom - 1, by: 0.5) {
            #expect(image.shows(Self.theme.colors.light[.codeFill], at: CGPoint(x: x, y: y)), "\(y)")
        }
    }

    @Test func theColumnStaysCentered() {
        for width in [CGFloat(1400), 1040, 808, 700, 600, 420] {
            let margins = PageMargins(width: width, theme: Self.theme)
            let left = margins.containerOrigin + Self.theme.layout.gutter
            #expect(abs(left - (width - left - margins.columnWidth)) <= 1)
            #expect(margins.columnWidth <= Self.theme.layout.columnWidth)
        }
        #expect(PageMargins(width: 808, theme: Self.theme).columnWidth == Self.theme.layout.columnWidth)
        #expect(PageMargins(width: 420, theme: Self.theme).containerOrigin < 0)
    }

    @Test(arguments: Theme.all.map(\.id)) func everyThemeDrawsTheSample(id: String) {
        let page = OpenPage(Fixture.searchMove, theme: Theme.all.first { $0.id == id }!)
        _ = page.capture()
        #expect(page.fragments.count > 40)
        for fragment in page.fragments {
            #expect(fragment.layoutFragmentFrame.height == fragment.layoutFragmentFrame.height.rounded())
        }
    }

    @Test(arguments: Fixture.core) func fixturesOpen(url: URL) {
        let page = OpenPage(Fixture.read(url))
        _ = page.capture()
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        #expect(!page.fragments.isEmpty)
    }

    @Test(arguments: ["", "\n\n", "# ", "- a\n-", "```\n\n```", ">", "> [!TIP]", "a\n\n```\nx\n\n```"])
    func smallFilesOpen(source: String) {
        let page = OpenPage(source)
        _ = page.capture()
        page.controller.makeTextSmaller(nil)
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
    }

    private func space(_ first: String, _ second: String) -> CGFloat {
        let theme = Self.theme
        if let heading = heading(second) { return heading.spaceBefore }
        if let heading = heading(first) { return heading.spaceAfter }
        if first == "rule" || second == "rule" { return theme.rule.space }
        switch (first, second) {
        case ("item", "item"): return theme.list.itemGap
        case ("paragraph", "paragraph"): return theme.layout.paragraphGap
        case ("item", "paragraph"), ("paragraph", "item"): return theme.layout.listGap
        default: return theme.layout.blockGap
        }
    }

    private func heading(_ name: String) -> Theme.Heading? {
        name.hasPrefix("heading") ? name.last?.wholeNumberValue.map { Self.theme.headings[$0 - 1] } : nil
    }

    private func location(_ fragment: BlockFragment, _ page: OpenPage) -> Int {
        let contents = page.controller.page.storage
        return contents.offset(from: contents.documentRange.location, to: fragment.rangeInElement.location)
    }
}

private struct PaintedBox {
    let top: CGFloat
    let bottom: CGFloat

    init(_ fragment: BlockFragment) {
        let frame = fragment.layoutFragmentFrame
        let text = (fragment.textElement as! NSTextParagraph).attributedString
        let decoration = text.attribute(.decoration, at: 0, effectiveRange: nil) as! ParagraphDecoration
        let panels = decoration.background.compactMap { $0 as? Panel }
        if let rule = decoration.foreground.compactMap({ $0 as? RuleMarker }).first {
            top = frame.minY + rule.top
            bottom = top + rule.style.lineWidth
        } else {
            top = frame.minY + (panels.first?.top ?? decoration.topMargin)
            bottom = frame.maxY - (panels.first?.bottom ?? decoration.bottomMargin)
        }
    }
}

private final class EditCounter: NSObject, NSTextStorageDelegate {
    private(set) var count = 0

    init(_ storage: NSTextStorage) {
        super.init()
        storage.delegate = self
    }

    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        count += 1
    }
}
