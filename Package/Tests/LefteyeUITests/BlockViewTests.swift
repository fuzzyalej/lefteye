import AppKit
import LefteyeCore
import Markdown
import Testing

@testable import LefteyeUI

@MainActor @Suite struct BlockViewTests {
    private static let theme = Theme.plain
    private static let column = Theme.plain.layout.columnWidth

    @Test func aLongCellWrapsInsideTheColumn() throws {
        let text = String(repeating: "word ", count: 60)
        let table = try table("| a | b |\n|---|---|\n| x | \(text) |")
        let layout = table.layout(forWidth: Self.column)
        #expect(!layout.isWide)
        #expect(layout.rows[1].height > 3 * Self.theme.table.lineHeight)
        #expect(abs(layout.columns[1].upperBound - Self.column) < 0.5)
    }

    @Test func aLongWordBreaksOnlyWhenItsColumnCannotHoldIt() throws {
        let word = String(repeating: "x", count: 300)
        let table = try table("| a | b |\n|---|---|\n| short | \(word) |\n| y | Donaudampfschifffahrt is long |")
        let layout = table.layout(forWidth: Self.column)
        #expect(!layout.isWide)
        let cell = table.rows[1].cells[1].text
        #expect(cell.lines(forWidth: table.cellFrame(row: 1, column: 1, width: Self.column).width).count > 1)
        #expect(table.rows[1].cells[0].text.lines(forWidth: table.cellFrame(row: 1, column: 0, width: Self.column).width).count == 1)
        let other = table.rows[2].cells[1].text
        #expect(other.lines(forWidth: table.cellFrame(row: 2, column: 1, width: Self.column).width).count == 1)
    }

    @Test func shortColumnsStayOnOneLineAndLongTextGetsTheRest() throws {
        let long = String(repeating: "several words here ", count: 20)
        let table = try table("| Name | Time | Notes |\n|---|---|---|\n| Ana Maria | 300 ms | \(long) |")
        let layout = table.layout(forWidth: Self.column)
        for column in 0...1 {
            let width = table.cellFrame(row: 1, column: column, width: Self.column).width
            #expect(abs(width - table.rows[1].cells[column].text.fullWidth) < 8)
        }
        #expect(layout.columns[2].length > Self.column / 2)
    }

    @Test(arguments: [421.5, 560, 680, 880] as [CGFloat]) func everyWordFitsItsCell(width: CGFloat) throws {
        let table = try table(
            "| One | `some_long_identifier` | Three words here |\n|---|:-:|--:|\n| extraordinarily plain words | b `c` d | \(String(repeating: "lorem ipsum ", count: 12)) |"
        )
        for row in table.rows.indices {
            for column in 0..<3 {
                let frame = table.cellFrame(row: row, column: column, width: width)
                let text = table.rows[row].cells[column].text
                let lines = text.lines(forWidth: frame.width)
                #expect(lines.allSatisfy { $0.width <= frame.width + 0.5 })
                #expect(NSMaxRange(lines.last!.range) == text.text.length)
                for line in lines.dropLast() {
                    let last = (text.text.string as NSString).character(at: NSMaxRange(line.range) - 1)
                    #expect(last == 0x20 || last == 0x5F, "\(text.text.string)")
                }
            }
        }
    }

    @Test func aWordThatMustBreakDoesNotTakeTheWholeTable() throws {
        let word = String(repeating: "Identifier", count: 9)
        let command = "`run --flag value --other-flag another-value --third thing --fourth`"
        let table = try table("| Command | Example |\n|---|---|\n| \(word) | \(command) |")
        let first = table.cellFrame(row: 1, column: 0, width: Self.column).width
        #expect(first <= Self.column * Self.theme.table.longWordShare + 1)
        let code = table.rows[1].cells[1].text
        #expect(code.lines(forWidth: table.cellFrame(row: 1, column: 1, width: Self.column).width).count <= 4)
    }

    @Test func anImageInACellKeepsTheRowOnOneBaseline() throws {
        let folder = try ImageFolder()
        defer { folder.remove() }
        try folder.write("x.png", width: 30, height: 36)
        let page = OpenPage("| a | b |\n|---|---|\n| Logs ![img](x.png) everything | other |", folder: folder.url)
        let table = try #require(page.fragments[0].placedObject?.content as? TableContent)
        let width = page.fragments[0].placedObject!.frame.width
        let first = table.baseline(row: 1, column: 0, width: width)
        let second = table.baseline(row: 1, column: 1, width: width)
        #expect(abs(first - second) < 0.6)
    }

    @Test func aBrokenWordDoesNotEndWithOneLetter() throws {
        let table = try table("| a |\n|---|\n| NSApplicationSupportsSecureRestorableState |")
        let text = table.rows[1].cells[0].text
        for width in stride(from: CGFloat(60), through: 300, by: 7) {
            let lines = text.lines(forWidth: width)
            guard lines.count > 1 else { continue }
            #expect(lines.last!.range.length >= 3, "\(width)")
            #expect(lines.allSatisfy { $0.width <= width + 0.5 }, "\(width)")
        }
    }

    @Test func alignmentFollowsTheMarkers() throws {
        let table = try table("| a | b | c | d |\n|:--|:-:|--:|---|\n| 1 | 2 | 3 | 4 |\n| wide text | wide text | wide text | wide text |")
        let offsets = (0..<4).map { column -> CGFloat in
            let frame = table.cellFrame(row: 1, column: column, width: Self.column)
            let start = inkStart(table, row: 1, column: column) - frame.minX
            let free = frame.width - table.rows[1].cells[column].text.fullWidth
            return start / free
        }
        #expect(abs(offsets[0]) < 0.05)
        #expect(abs(offsets[1] - 0.5) < 0.05)
        #expect(abs(offsets[2] - 1) < 0.05)
        #expect(abs(offsets[3]) < 0.05)
    }

    @Test func aTableThatCannotFitScrollsByItself() throws {
        let header = (1...14).map { "Column\($0)" }.joined(separator: " | ")
        let source = "| \(header) |\n|\(String(repeating: "---|", count: 14))\n| \(Array(repeating: "1,000,000", count: 14).joined(separator: " | ")) |"
        let page = OpenPage(source)
        let view = try #require(page.textView.subviews.compactMap { $0 as? WideTableView }.first)
        #expect(view.documentView!.frame.width > view.frame.width)
        #expect(abs(view.frame.width - Self.column) < 0.5)
        #expect(view.frame.minX == page.column.lowerBound)
        #expect(page.scrollView.documentView!.frame.width <= page.scrollView.contentSize.width)
        let before = page.textView.sourceOffset(at: CGPoint(x: view.frame.minX + 2, y: view.frame.midY + 10))
        view.contentView.scroll(to: CGPoint(x: 500, y: 0))
        #expect(view.scrollOffset == 500)
        let after = page.textView.sourceOffset(at: CGPoint(x: view.frame.minX + 2, y: view.frame.midY + 10))
        #expect(try #require(after) > #require(before))
        page.window.setContentSize(NSSize(width: 3000, height: 900))
        page.layOut()
        #expect(page.textView.subviews.contains { $0 is WideTableView })
    }

    @Test func aWideRightToLeftTableStartsAtItsRightEdge() throws {
        let header = (1...14).map { "עמודה \($0)" }.joined(separator: " | ")
        let page = OpenPage("| \(header) |\n|\(String(repeating: "---|", count: 14))\n| 1 |")
        let view = try #require(page.textView.subviews.compactMap { $0 as? WideTableView }.first)
        let document = try #require(view.documentView)
        #expect(abs(view.contentView.bounds.maxX - document.frame.width) < 0.5)
    }

    @Test func identicalWideTablesHaveTheirOwnScrollViews() throws {
        let table = "| a | b | c | d | e | f | g | h |\n|---|---|---|---|---|---|---|---|\n| alpha | beta | gamma | delta | epsilon | zeta | eta | theta |"
        let page = OpenPage("\(table)\n\nbetween\n\n\(table)", width: 400)
        page.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        var views = page.textView.subviews.compactMap { $0 as? WideTableView }
        #expect(views.count == 2)
        #expect(Set(views.map(\.frame.minY)).count == 2)
        views[0].contentView.scroll(to: CGPoint(x: 120, y: 0))
        #expect(views[0].scrollOffset == 120)
        #expect(views[1].scrollOffset != 120)
        page.window.setContentSize(NSSize(width: 1100, height: 900))
        page.layOut()
        page.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        views = page.textView.subviews.compactMap { $0 as? WideTableView }
        #expect(views.isEmpty)
        page.window.setContentSize(NSSize(width: 360, height: 900))
        page.layOut()
        page.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        views = page.textView.subviews.compactMap { $0 as? WideTableView }
        #expect(views.count == 2)
        #expect(views.allSatisfy { abs($0.frame.width - page.controller.page.columnWidth) < 0.5 })
    }

    @Test func identicalWideTablesKeepTheirOwnOffsetsThroughEdits() throws {
        let table = "| a | b | c | d | e | f | g | h |\n|---|---|---|---|---|---|---|---|\n| alpha | beta | gamma | delta | epsilon | zeta | eta | theta |"
        for _ in 0..<12 {
            let page = OpenPage("intro\n\n\(table)\n\nbetween\n\n\(table)", width: 400)
            page.settleViewport()
            var views = page.wideTables
            try #require(views.count == 2)
            views[1].contentView.scroll(to: CGPoint(x: 120, y: 0))
            page.controller.apply(page.model.apply([SourceEdit(range: 0..<0, replacement: "more ")], cursor: nil).changes)
            page.settleViewport()
            views = page.wideTables
            #expect(views.map(\.scrollOffset) == [0, 120])
            let start = page.model.source.utf16.count - table.utf16.count - "\n\nbetween\n\n".utf16.count - table.utf16.count
            views[0].contentView.scroll(to: CGPoint(x: 60, y: 0))
            page.controller.apply(page.model.apply([SourceEdit(range: start..<(start + table.utf16.count + 2), replacement: "")], cursor: nil).changes)
            page.settleViewport()
            #expect(page.wideTables.map(\.scrollOffset) == [120])
        }
    }

    @Test func aWideTableKeepsItsOffsetOutOfViewAndThroughEditsAbove() throws {
        let header = (1...14).map { "Column\($0)" }.joined(separator: " | ")
        let table = "| \(header) |\n|\(String(repeating: "---|", count: 14))\n| 1 |"
        let rest = String(repeating: "text\n\n", count: 400)
        let page = OpenPage("top\n\n\(table)\n\n" + rest + table)
        let view = try #require(page.wideTables.first)
        view.contentView.scroll(to: CGPoint(x: 150, y: 0))
        page.textView.scroll(NSPoint(x: 0, y: 6000))
        page.settleViewport()
        #expect(page.wideTables.isEmpty)
        page.controller.apply(page.model.apply([SourceEdit(range: 0..<0, replacement: "new\n\n")], cursor: nil).changes)
        page.controller.apply(page.model.apply([SourceEdit(range: 0..<0, replacement: "more ")], cursor: nil).changes)
        page.textView.scroll(NSPoint(x: 0, y: 0))
        page.settleViewport()
        #expect(page.wideTables.map(\.scrollOffset) == [150])
        page.textView.scroll(NSPoint(x: 0, y: page.textView.frame.height))
        page.settleViewport()
        #expect(page.wideTables.map(\.scrollOffset) == [0])
    }

    @Test func aWideTableIsDrawnAndGoesAwayWhenItScrollsOut() throws {
        let header = (1...14).map { "Column\($0)" }.joined(separator: " | ")
        let rest = String(repeating: "text\n\n", count: 200)
        let page = OpenPage("| \(header) |\n|\(String(repeating: "---|", count: 14))\n| 1 |\n\n" + rest)
        let view = try #require(page.textView.subviews.compactMap { $0 as? WideTableView }.first)
        #expect(page.hasInk(from: view.frame.minX, to: view.frame.minX + 40, beside: page.fragments[0]))
        page.textView.scroll(NSPoint(x: 0, y: 5000))
        page.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        #expect(!page.textView.subviews.contains { $0 is WideTableView })
    }

    @Test(arguments: [
        ("| a | b |\n|---|---|\n| 1 |", [["a", "b"], ["1", ""]]), ("| a | b |\n|---|---|\n| 1 | 2 | 3 |", [["a", "b"], ["1", "2"]]),
        ("| a | b |\n|---|---|\n| | x |\n|  |  |", [["a", "b"], ["", "x"], ["", ""]]), ("| a | b |\n|---|---|", [["a", "b"]]),
        ("a | b\n---|---\n1 | 2\nno pipe", [["a", "b"], ["1", "2"], ["no pipe", ""]]),
        ("| a \\| b | `c \\| d` |\n|---|---|\n| \\\\ | x\\\\\\|y |", [["a | b", "c | d"], ["\\", "x\\|y"]]),
        ("> | a | b |\n> |---|---|\n> | 1 | 2 |", [["a", "b"], ["1", "2"]]), ("- | a | b |\n  |---|---|\n  | 1 | 2 |", [["a", "b"], ["1", "2"]]),
        ("> [!NOTE]\n> | a |\n> |---|\n> | 1 |", [["a"], ["1"]]), ("| a |\n|---|\n| **b** ~~c~~ &amp; 🎉 <br> d |", [["a"], ["b c & 🎉 \u{2028} d"]]),
    ])
    func cellsAreReadAsWritten(source: String, expected: [[String]]) throws {
        #expect(try table(source).rows.map { $0.cells.map(\.text.text.string) } == expected)
    }

    @Test func cellsMatchTheMarkdownParser() throws {
        var random = Random(seed: 7)
        let pieces = ["a", "b c", "|", "|", "|", "\\|", "\\", "`", "`x`", " ", "  ", "é", "🎉", "-", "**d**", "[e](f)"]
        for _ in 0..<400 {
            let line = (0..<Int.random(in: 1...9, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            let source = "| h | i | j |\n|---|---|---|\n| k | l | m |\n" + line
            let block = try #require(PageModel(source: source).blocks.first { $0.block.kind == .table })
            let parsed = try #require(Document(parsing: source, options: .disableSmartOpts).children.compactMap { $0 as? Markdown.Table }.first)
            guard parsed.body.childCount == 2, let row = parsed.body.child(at: 1), block.source == source else { continue }
            let cells = row.children.compactMap { $0 as? Markdown.Table.Cell }
            guard cells.allSatisfy({ $0.colspan == 1 }) else { continue }
            let drawn = try table(source).rows[2].cells.map(\.text.text.string)
            #expect(drawn == cells.map { $0.plainText.replacing("`", with: "") } || line.contains("`"), "\(line)")
        }
    }

    @Test func cellsShowStylesOfTheText() throws {
        let table = try table("| **a** `b` | x |\n|---|---|\n| *c* [d](e) ~~f~~ `g` | 12 |")
        let text = table.rows[1].cells[0].text.text
        func attribute(_ key: NSAttributedString.Key, _ word: String) -> Any? {
            text.attribute(key, at: (text.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        #expect((attribute(.font, "c") as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) == true)
        #expect(attribute(.linkDestination, "d") as? String == "e")
        #expect(attribute(.drawnLines, "f") != nil)
        #expect(attribute(.inlineCode, "g") != nil)
        #expect((attribute(.font, "g") as? NSFont)?.pointSize == 13)
        let number = table.rows[1].cells[1].text.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(number?.fontDescriptor.object(forKey: .featureSettings) != nil)
    }

    @Test func linesAfterABreakStartWithTheirText() throws {
        let text = try table("| a |\n|---|\n| one <br> two |").rows[1].cells[0].text
        let lines = text.lines(forWidth: 600)
        #expect(lines.map { (text.text.string as NSString).substring(with: $0.range) } == ["one \u{2028} ", "two"])
    }

    @Test func rightToLeftTablesAreMirrored() throws {
        let table = try table("| שם | גיל |\n|---|--:|\n| דנה | 7 |")
        let first = table.cellFrame(row: 1, column: 0, width: Self.column)
        let second = table.cellFrame(row: 1, column: 1, width: Self.column)
        #expect(first.minX > second.maxX)
        #expect(abs(first.maxX - Self.column) < 0.5)
        #expect(table.isRightToLeft)
    }

    @Test func linksInCellsFollowTheirDefinition() throws {
        let model = PageModel(source: "| [a][x] |\n|---|\n| [x] |\n\n[x]: one\n\nend")
        let page = AttributedPage(model: model, theme: .plain)
        func link() -> String? {
            let attachment = page.storage.textStorage?.attribute(.attachment, at: 0, effectiveRange: nil) as? BlockAttachment
            let table = attachment?.content as? TableContent
            return table?.rows[1].cells[0].text.text.attribute(.linkDestination, at: 0, effectiveRange: nil) as? String
        }
        #expect(link() == "one")
        let start = (model.source as NSString).range(of: "one").location
        page.apply(model.apply([SourceEdit(range: start..<(start + 3), replacement: "two")], cursor: nil).changes, around: start..<(start + 3))
        #expect(link() == "two")
    }

    @Test func editingADefinitionRebuildsOnlyTablesThatUseDefinitions() {
        let rows = (1...2000).map { "| row \($0) | plain |" }.joined(separator: "\n")
        let source = "[ref]: https://a.example\n\ntext\n\n| a | b |\n|---|---|\n\(rows)\n\n| [x][ref] |\n|---|\n| y |"
        let model = PageModel(source: source)
        let page = AttributedPage(model: model, theme: .plain)
        func objects() -> [ObjectIdentifier] {
            var found: [ObjectIdentifier] = []
            let text = page.storage.textStorage!
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                if let object = value as? BlockAttachment { found.append(ObjectIdentifier(object)) }
            }
            return found
        }
        let before = objects()
        let clock = ContinuousClock()
        let time = clock.measure {
            page.apply(model.apply([SourceEdit(range: 20..<20, replacement: "x")], cursor: 21).changes, around: 20..<21)
        }
        let after = objects()
        #expect(after.count == 2)
        #expect(after[0] == before[0])
        #expect(after[1] != before[1])
        #expect(time < .milliseconds(150))
        page.apply(model.apply([SourceEdit(range: 30..<30, replacement: "x")], cursor: 31).changes, around: 30..<31)
        #expect(objects() == after)
    }

    @Test(arguments: ["", "> ", "> > ", "- ", "> [!TIP]\n> ", "intro\n\n"]) func everyCellKnowsItsSource(prefix: String) throws {
        let rows = ["| one | `b \\| c` | **d** e |", "|---|:-:|--:|", "| f \\| g | [h](i) 🎉 | j |", "| k | | *l* |", "| m |"]
        let continued = prefix == "- " ? "  " : prefix.hasPrefix("intro") ? "" : prefix.components(separatedBy: "\n").last!
        let source = rows.enumerated().map { ($0.offset == 0 ? prefix : continued) + $0.element }.joined(separator: "\n")
        let page = OpenPage(source)
        let index = try #require(page.model.blocks.firstIndex { $0.block.kind == .table })
        let location = page.controller.page.range(ofBlock: index).location
        let fragment = try #require(page.fragments.first { page.location(of: $0) == location })
        let (content, frame) = try #require(fragment.placedObject)
        let table = try #require(content as? TableContent)
        let origin = page.textView.textContainerOrigin
        let corner = CGPoint(
            x: frame.minX + fragment.layoutFragmentFrame.minX + origin.x, y: frame.minY + fragment.layoutFragmentFrame.minY + origin.y)
        let expected: [(Int, Int, String)] = [
            (0, 0, "one"), (0, 1, "b \\| c"), (0, 2, "d** e"), (1, 0, "f \\| g"), (1, 1, "h](i)"), (1, 2, "j"), (2, 0, "k"), (2, 2, "l*"),
            (3, 0, "m |"),
        ]
        for (row, column, text) in expected {
            let cell = table.cellFrame(row: row, column: column, width: frame.width)
            let start = inkStart(table, row: row, column: column, width: frame.width)
            let point = CGPoint(x: corner.x + start + 0.5, y: corner.y + cell.midY)
            let offset = try #require(page.textView.sourceOffset(at: point))
            #expect((source as NSString).substring(from: offset).hasPrefix(text), "\(text) in \(prefix.debugDescription)")
        }
        let pipe = table.cellFrame(row: 1, column: 0, width: frame.width)
        let end = try #require(page.textView.sourceOffset(at: CGPoint(x: corner.x + pipe.maxX + 5, y: corner.y + pipe.midY)))
        #expect((source as NSString).substring(to: end).hasSuffix("f \\| g"))
        let empty = table.cellFrame(row: 2, column: 1, width: frame.width)
        let gap = try #require(page.textView.sourceOffset(at: CGPoint(x: corner.x + empty.midX, y: corner.y + empty.midY)))
        #expect((source as NSString).substring(to: gap).hasSuffix("| k | "))
        let missing = table.cellFrame(row: 3, column: 2, width: frame.width)
        #expect(page.textView.sourceOffset(at: CGPoint(x: corner.x + missing.midX, y: corner.y + missing.midY)) == source.utf16.count)
    }

    @Test func aTableOf5000RowsOpensFast() throws {
        let rows = (1...5000).map { "| row \($0) | `code_\($0)` | \($0),000 | Some words that describe this row in a sentence. |" }
        let source = "| a | b | c | d |\n|---|---|--:|---|\n" + rows.joined(separator: "\n")
        let clock = ContinuousClock()
        var page: OpenPage?
        let opening = clock.measure {
            page = OpenPage(source)
            _ = page?.capture()
        }
        let open = try #require(page)
        #expect(opening < .seconds(8))
        let height = open.fragments[0].layoutFragmentFrame.height
        #expect(height > 5000 * 30)
        let scrolling = clock.measure {
            for step in 1...20 {
                open.textView.scroll(NSPoint(x: 0, y: CGFloat(step) * 9000))
                _ = open.capture()
            }
        }
        #expect(scrolling < .seconds(4))
        #expect(open.fragments[0].layoutFragmentFrame.height == height)
        print("5,000 rows: opened in \(opening), one scrolled screen in \(scrolling / 20)")
    }

    private func table(_ source: String) throws -> TableContent {
        let page = AttributedPage(model: PageModel(source: source), theme: .plain)
        var found: TableContent?
        let text = page.storage.textStorage!
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            found = found ?? (value as? BlockAttachment)?.content as? TableContent
        }
        return try #require(found)
    }

    private func inkStart(_ table: TableContent, row: Int, column: Int, width: CGFloat = column) -> CGFloat {
        let frame = table.cellFrame(row: row, column: column, width: width)
        let free = frame.width - table.rows[row].cells[column].text.lines(forWidth: frame.width)[0].width
        switch table.alignment(ofColumn: column) {
        case .center: return frame.minX + free / 2
        case .right: return frame.minX + free
        case .start, .left: return frame.minX
        }
    }
}

extension Range<CGFloat> {
    fileprivate var height: CGFloat { upperBound - lowerBound }
    fileprivate var length: CGFloat { upperBound - lowerBound }
}

@MainActor @Suite struct HardCaseTests {
    nonisolated static let source = """
        ---
        title: "Hard cases"
        tags: [a, 'b c']
        date: 2026-12-09
        ---

        [![build](https://a.b/badge.svg)](x) ![gone](nope.png) text after badges

        > [!NOTE]
        > | a \\| b | `c` |
        > |:--|--:|
        > | [d](e) **f** | 1,200 |

        - | in | list |
          |---|---|
          | 1 | 2 |

        | \(String(repeating: "Column | ", count: 16))
        |\(String(repeating: "---|", count: 16))
        | \(String(repeating: "1,000,000 | ", count: 16))

        | שם | גיל |
        |---|--:|
        | דנה | 7 |

        | only | header |
        |---|---|

        ![A chart](https://c.d/e.png)

        ![](search-path.svg)
        """

    @Test(arguments: Theme.all.map(\.id), [CGFloat(1100), 360]) func everyThemeDrawsTheHardCases(id: String, width: CGFloat) {
        let page = OpenPage(Self.source, width: width, theme: Theme.all.first { $0.id == id }!, folder: Fixture.folder)
        _ = page.capture()
        page.textView.scroll(NSPoint(x: 0, y: 100_000))
        _ = page.capture()
        #expect(page.storage.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        for fragment in page.fragments where fragment.layoutFragmentFrame.height != fragment.layoutFragmentFrame.height.rounded() {
            Issue.record("\(fragment.layoutFragmentFrame) \(fragment.textLineFragments.map(\.typographicBounds)) \((fragment.textElement as? NSTextParagraph)?.attributedString.string.debugDescription ?? "")")
        }
        #expect(page.scrollView.documentView!.frame.width <= page.scrollView.contentSize.width)
    }

    @Test func theSampleShowsItsDiagram() async throws {
        let page = OpenPage(Fixture.searchMove, folder: Fixture.folder)
        let images = page.fragments.compactMap { $0.placedObject?.content as? ImageContent }
        let image = try #require(images.first)
        #expect(image.message == nil)
        #expect(image.pictureFrame(forWidth: Theme.plain.layout.columnWidth)?.size == CGSize(width: 680, height: 255))
        await page.controller.showImages()
        let fragment = try #require(page.fragments.first { $0.placedObject?.content === image })
        let frame = try #require(fragment.objectFrame)
        let top = fragment.layoutFragmentFrame.minY + frame.minY + page.textView.textContainerOrigin.y
        let point = CGPoint(x: page.column.lowerBound + 10, y: top + 10)
        let fill = try JSONDecoder().decode([ThemeColor].self, from: Data("[\"#D5DEE6\"]".utf8))[0]
        let capture = page.capture()
        #expect(capture.shows(fill, at: point), "\(image.message.map { $0.map(\.text.string) } as Any) \(capture.colorAt(x: Int(point.x * 2), y: Int(point.y * 2)) as Any) \(point)")
    }
}
