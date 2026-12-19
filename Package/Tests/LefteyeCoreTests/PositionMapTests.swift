import Testing

@testable import LefteyeCore

@Suite struct PositionMapTests {
    private func map(_ source: String, active: Bool = false) -> PositionMap {
        rendered(source, active: active).map
    }

    @Test func displayedCharactersMapToTheirSource() {
        let map = map("a **b** c")
        #expect((0...5).map(map.source(forDisplay:)) == [0, 1, 4, 7, 8, 9])
        #expect((0...9).map(map.display(forSource:)) == [0, 1, 2, 2, 2, 3, 3, 3, 4, 5])
    }

    @Test(arguments: [
        ("a **b**", 7), ("a **b**  ", 7), ("## Hi ##", 5), ("Hi\n==", 2), ("`a`", 3), ("[a](b)", 6), ("> a *b*", 7),
        ("```\na\n```", 5), ("a ![b](c)", 9), ("***a***", 7), ("<http://a.b>", 12),
    ])
    func endOfTheTextIsBeforeTrailingBlockSyntax(source: String, end: Int) {
        let rendered = rendered(source)
        #expect(rendered.map.source(forDisplay: rendered.text.utf16.count) == end)
    }

    @Test(arguments: [("- ", 2), (">", 1), ("## ", 3), ("- [ ] ", 6), ("> [!TIP]", 8), ("```\n```", 4)])
    func emptyTextMapsToWhereContentWouldStart(source: String, offset: Int) {
        let rendered = rendered(source)
        #expect(rendered.text == "")
        #expect(rendered.map.source(forDisplay: 0) == offset)
        #expect(rendered.map.display(forSource: source.utf16.count) == 0)
    }

    @Test func offsetsInRemovedSyntaxMapToItsPlace() {
        #expect((0...11).map(map("[ab](cd) e").display(forSource:)) == [0, 0, 1, 2, 2, 2, 2, 2, 2, 3, 4, 4])
        #expect((0...7).map(map("> a\n> b").display(forSource:)) == [0, 0, 0, 1, 2, 2, 2, 3])
    }

    @Test func offsetsInAReplacedPieceSnapToItsStart() {
        #expect((0...7).map(map("a&amp;b").display(forSource:)) == [0, 1, 1, 1, 1, 1, 2, 3])
        #expect((0...3).map(map("a\\*b").source(forDisplay:)) == [0, 1, 3, 4])
        #expect((0...10).map(map("a ![b](c)d").display(forSource:)) == [0, 1, 2, 2, 2, 2, 2, 2, 2, 3, 4])
        #expect((0...2).map(map("&#x1F600;b").source(forDisplay:)) == [0, 0, 9])
    }

    @Test(arguments: [false, true])
    func outOfRangeOffsetsClamp(active: Bool) {
        let map = map("a **b**", active: active)
        for offset in [Int.min, -1, 0] {
            #expect(map.source(forDisplay: offset) == 0)
            #expect(map.display(forSource: offset) == 0)
        }
        #expect(map.source(forDisplay: .max) == 7)
        #expect(map.display(forSource: .max) == (active ? 7 : 3))
        #expect(map.sourceRange(forDisplay: Int.min..<Int.max) == 0..<7)
        #expect(map.sourceRange(forDisplay: 50..<60) == 7..<7)
    }

    @Test func offsetsNeverFallInsideAGraphemeCluster() {
        let family = "👨‍👩‍👧"
        let length = family.utf16.count
        let active = map("**\(family)**é", active: true)
        #expect((2..<(2 + length)).allSatisfy { active.source(forDisplay: $0) == 2 && active.display(forSource: $0) == 2 })
        let inactive = map("**\(family)**é")
        #expect((0..<length).allSatisfy { inactive.source(forDisplay: $0) == 2 })
        #expect((2..<(2 + length)).allSatisfy { inactive.display(forSource: $0) == 0 })
        #expect(inactive.source(forDisplay: length) == 4 + length)
    }

    @Test(arguments: [
        "e**\u{301}**", "*\u{301}a*", "&amp;\u{301}b", "a\n\u{301}b", "![a](b)\u{301}", "\u{600}*b*", "e\r\nb", "🇪*🇸*🇪", "\u{301}",
    ])
    func clustersAcrossRemovedSyntaxAreNeverSplit(source: String) {
        #expect(mapProblem(rendered(source)) == nil)
        #expect(mapProblem(rendered(source, active: true)) == nil)
    }

    @Test func activeMapIsTheIdentity() {
        let map = map("a **b**\nc", active: true)
        #expect((0...9).map(map.source(forDisplay:)) == Array(0...9))
        #expect((0...9).map(map.display(forSource:)) == Array(0...9))
        #expect(map.sourceRange(forDisplay: 2..<5) == 2..<5)
    }
}

@Suite struct SourceRangeTests {
    private func sourceRange(_ source: String, _ display: Range<Int>) -> Range<Int> {
        rendered(source).map.sourceRange(forDisplay: display)
    }

    @Test(arguments: [
        ("a **b** c", 2..<3, 2..<7),
        ("a **b** c", 0..<3, 0..<7),
        ("a **b** c", 1..<4, 1..<8),
        ("[**b**](u) c", 0..<1, 0..<10),
        ("a [b][c] d\n\n[c]: e", 2..<3, 2..<8),
        ("a `` ` `` b", 2..<3, 2..<9),
        ("a ~~b~~ c", 2..<3, 2..<7),
        ("a ***b*** c", 2..<3, 2..<9),
        ("a <http://b.c> d", 2..<12, 2..<14),
        ("a ^[b](c) d", 2..<3, 2..<9),
    ])
    func includesTheSymbolsOfCompletelySelectedElements(source: String, display: Range<Int>, expected: Range<Int>) {
        #expect(sourceRange(source, display) == expected)
    }

    @Test(arguments: [
        ("***a** b*", 0..<1, 1..<6),
        ("*a **b***", 2..<3, 3..<8),
        ("a\n   **b** c", 2..<3, 5..<10),
        ("a\\\n**b** c", 2..<3, 3..<8),
        ("~~a\nb~~ c", 0..<3, 0..<7),
        ("^[a\nb](c) d", 0..<3, 0..<9),
        ("[a](b\n\"c\") **d** e", 2..<3, 11..<16),
        ("> a `b\n> c` **d**", 6..<7, 12..<17),
        ("- [x] a **b** c", 2..<3, 8..<13),
    ])
    func nestedAndMultilineElementsHaveExactRanges(source: String, display: Range<Int>, expected: Range<Int>) {
        #expect(sourceRange(source, display) == expected)
    }

    @Test(arguments: [
        ("**bc** d", 0..<1, 2..<3),
        ("**bc** d", 1..<4, 3..<8),
        ("a **b *cd* e** f", 4..<6, 6..<10),
        ("a **b *cd* e** f", 2..<6, 4..<10),
    ])
    func partlySelectedElementAddsNoSymbols(source: String, display: Range<Int>, expected: Range<Int>) {
        #expect(sourceRange(source, display) == expected)
    }

    @Test(arguments: ["- [ ] a **b**", "## Hi ##", "> a\n> b", "Hi\n===", "```\nx\n```", "---", "> [!TIP]\n> a", "- ![a](b)"])
    func wholeTextIsTheWholeBlock(source: String) {
        let count = rendered(source).text.utf16.count
        #expect(sourceRange(source, 0..<count) == 0..<source.utf16.count)
    }

    @Test func emptyRangeStaysEmpty() {
        #expect(sourceRange("a **b** c", 2..<2) == 4..<4)
        #expect(sourceRange("a **b** c", 5..<5) == 9..<9)
        #expect(sourceRange("- ", 0..<0) == 2..<2)
    }

    @Test func includesWholeReplacedPieces() {
        #expect(sourceRange("a \\* b", 2..<3) == 2..<4)
        #expect(sourceRange("a &amp; b", 2..<3) == 2..<7)
        #expect(sourceRange("a ![b](c) d", 2..<3) == 2..<9)
        #expect(sourceRange("a  \nb", 1..<2) == 1..<4)
        #expect(sourceRange("a<br>b", 1..<2) == 1..<5)
    }

    @Test func growsToWholeGraphemeClusters() {
        #expect(sourceRange("a 😀 b", 2..<3) == 2..<4)
        #expect(sourceRange("a 😀 b", 3..<4) == 2..<4)
    }
}

@Suite struct LineBreakSelectionTests {
    @Test(arguments: [
        ("> abc\n> def", 3..<4, 5..<8, "> abcdef"),
        ("> abc\n> def", 2..<4, 4..<8, "> abdef"),
        ("> a  \n> b", 1..<2, 3..<8, "> ab"),
        ("> a\\\n> b", 1..<2, 3..<7, "> ab"),
        ("> > a\n>> b", 1..<2, 5..<9, "> > ab"),
        ("- a\n  b", 1..<2, 3..<6, "- ab"),
        ("- > a\n  > b", 1..<2, 5..<10, "- > ab"),
        ("> a\nb", 1..<2, 3..<4, "> ab"),
        ("a\n   b", 1..<2, 1..<5, "ab"),
        ("> a\n> **b**", 1..<2, 3..<6, "> a**b**"),
        ("> `a\n> b`", 1..<2, 4..<7, "> `ab`"),
        ("> <b\n> c>", 2..<3, 4..<7, "> <bc>"),
        ("> a\n> b\n> ===", 1..<2, 3..<6, "> ab\n> ==="),
        ("> ```\n> a\n> b\n> ```", 1..<2, 9..<12, "> ```\n> ab\n> ```"),
        ("> ```\n> a\n>\n> b\n> ```", 1..<2, 9..<11, "> ```\n> a\n> b\n> ```"),
        ("- ```\n  a\n    b\n  ```", 1..<2, 9..<12, "- ```\n  a  b\n  ```"),
        ("    a\n    b", 1..<2, 5..<10, "    ab"),
        ("> <p>\n> a", 3..<4, 5..<8, "> <p>a"),
        ("- <p>\n  a", 3..<4, 5..<8, "- <p>a"),
        ("> [a]: b\n> [c]: d", 6..<7, 8..<11, "> [a]: b[c]: d"),
    ])
    func selectedBreakIncludesTheNextLinesPrefix(source: String, display: Range<Int>, expected: Range<Int>, left: String) {
        let map = rendered(source).map
        #expect(map.sourceRange(forDisplay: display) == expected)
        #expect(map.sourceRanges(forDisplay: display) == [expected])
        #expect(deleting([expected], from: source) == left)
    }

    @Test func otherOffsetsIgnoreTheNextLinesPrefix() {
        #expect((3...7).map(rendered("> a\n> b").map.display(forSource:)) == [1, 2, 2, 2, 3])
        #expect(rendered("> a\n> b").map.sourceRange(forDisplay: 0..<1) == 2..<3)
        #expect(rendered("> a\n> b", active: true).map.sourceRange(forDisplay: 3..<4) == 3..<4)
    }
}

@Suite struct SourceRangesTests {
    @Test(arguments: [
        ("a **bc** d", 0..<3, [0..<2, 4..<5], "**c** d"),
        ("a **bc** d", 3..<6, [5..<6, 8..<10], "a **b**"),
        ("[ab](http://u.v) c", 1..<4, [2..<3, 16..<18], "[a](http://u.v)"),
        ("**ab** *cd*", 1..<4, [3..<4, 6..<7, 8..<9], "**a***d*"),
        ("a **b *cd* e** f", 0..<5, [0..<2, 4..<6, 7..<8], "***d* e** f"),
        ("a **b *cd* e** f", 4..<9, [6..<12, 14..<15], "a **b **f"),
        ("a **b *cd* e** f", 5..<9, [8..<9, 10..<12, 14..<15], "a **b *c***f"),
        ("a **b *c* d** e", 2..<5, [4..<9], "a ** d** e"),
        ("a `bc` d", 3..<5, [4..<5, 6..<7], "a `b`d"),
        ("a ~~bc~~ d", 1..<3, [1..<2, 4..<5], "a~~c~~ d"),
        ("a ^[bc](d) e", 1..<3, [1..<2, 4..<5], "a^[c](d) e"),
        ("<http://a.bc> d", 10..<13, [11..<12, 13..<15], "<http://a.b>"),
        ("> ab\n> **cd**", 1..<4, [3..<7, 9..<10], "> a**d**"),
        ("> **ab\n> cd** e", 1..<3, [5..<9], "> **acd** e"),
        ("a [b][c] d\n\n[c]: e", 0..<3, [0..<8], " d"),
        ("[bc][r] d\n\n[r]: e", 1..<3, [2..<3, 7..<8], "[b][r]d"),
        ("a **b** c", 2..<3, [2..<7], "a  c"),
        ("a **b** c", 0..<5, [0..<9], ""),
        ("> a *b*", 0..<3, [0..<7], ""),
    ])
    func keepTheSymbolsOfPartlySelectedElements(source: String, display: Range<Int>, expected: [Range<Int>], left: String) {
        let rendered = rendered(source)
        #expect(rendered.map.sourceRanges(forDisplay: display) == expected)
        #expect(deleting(expected, from: rendered.source) == left)
    }

    @Test(arguments: [
        ("- ```\n  a\n\n  b c\n  ```", 2..<3, [10..<11], "- ```\n  a\n  b c\n  ```"),
        ("- ```\n  a\n\n  b c\n  ```", 1..<3, [9..<13], "- ```\n  ab c\n  ```"),
        ("- ```\n  a\n\n  b c\n  ```", 2..<4, [10..<11, 13..<14], "- ```\n  a\n   c\n  ```"),
        ("- ```\n  a\n\n\n  b c\n  ```", 2..<5, [10..<12, 14..<15], "- ```\n  a\n   c\n  ```"),
        ("- ```\n  a\n \n  b c\n  ```", 2..<3, [10..<12], "- ```\n  a\n  b c\n  ```"),
        ("> ```\n>\n>  b\n> ```", 0..<1, [6..<8], "> ```\n>  b\n> ```"),
        ("> ```\n>a\n>  b\n> ```", 0..<2, [6..<9], "> ```\n>  b\n> ```"),
        ("- <pre>\n  a\n</pre>", 0..<6, [2..<10], "- a"),
        ("- ```\n\ta\n\tb\n  c\n  ```", 0..<6, [6..<12], "- ```\n  c\n  ```"),
        ("- <pre>\n\ta\n\tb\n  c\n  </pre>", 6..<12, [8..<14], "- <pre>\n  c\n  </pre>"),
        ("> ```\n>a\n>b\n>   c\n> ```", 0..<4, [6..<12], "> ```\n>   c\n> ```"),
        ("  ```\na\nb\n   c\n  ```", 0..<4, [6..<10], "  ```\n   c\n  ```"),
        ("- ```\n\ta\n\tb\n  c\n  ```", 0..<3, [6..<9], "- ```\n\tb\n  c\n  ```"),
        ("- ```\n\ta\n  b\n\tc\n  ```", 0..<5, [6..<13], "- ```\n\tc\n  ```"),
        ("- ```\n  a\n\tb\n  c\n  ```", 0..<5, [8..<15], "- ```\n  c\n  ```"),
        ("- ```\n  a\n\tb\n  ```", 0..<2, [8..<10], "- ```\n  \tb\n  ```"),
    ])
    func keepTheLastLinesPrefixWhenTheFirstLineLacksIt(source: String, display: Range<Int>, expected: [Range<Int>], left: String) {
        let rendered = rendered(source)
        #expect(rendered.map.sourceRanges(forDisplay: display) == expected)
        #expect(deleting(expected, from: rendered.source) == left)
    }

    @Test func deletingExactlyTheSelectionWinsOverGraphemeClusters() {
        let rendered = rendered("a **bc**\u{301} d")
        #expect(rendered.map.sourceRanges(forDisplay: 3..<5) == [5..<6, 8..<9])
        #expect(deleting([5..<6, 8..<9], from: rendered.source) == "a **b** d")
    }

    @Test(arguments: [false, true])
    func emptyRangesGiveNothing(active: Bool) {
        let map = rendered("a **b** c", active: active).map
        for range in [0..<0, 2..<2, 50..<60, -5 ..< -2] {
            #expect(map.sourceRanges(forDisplay: range) == [])
        }
    }

    @Test func activeBlocksGiveTheSelection() {
        #expect(rendered("a **bc** d", active: true).map.sourceRanges(forDisplay: 0..<5) == [0..<5])
    }
}

@Suite struct InsertionOffsetTests {
    @Test(arguments: [
        ("> ```\n>\n>  b\n> ```", 0..<1, 10, "> ```\n> X b\n> ```"),
        ("- ```\n  a\n\n  b c\n  ```", 2..<3, 13, "- ```\n  a\n  Xb c\n  ```"),
        ("- ```\n  a\n\n  b c\n  ```", 2..<4, 13, "- ```\n  a\n  X c\n  ```"),
        ("- ```\n\ta\n\tb\n  c\n  ```", 0..<6, 14, "- ```\n  Xc\n  ```"),
        ("- ```\n  a\n\n  b\n  ```", 0..<2, 8, "- ```\n  X\n  b\n  ```"),
        ("- ```\n  a\n\tb\n  ```", 0..<2, 8, "- ```\n  X\tb\n  ```"),
        ("a **bc** d", 0..<3, 0, "X**c** d"),
        ("a **bc** d", 2..<3, 4, "a **Xc** d"),
        ("a **bc** d", 3..<6, 5, "a **bX**"),
        ("a **b** c", 2..<3, 2, "a X c"),
        ("a **b** c", 2..<5, 2, "a X"),
        ("a **b *c* d** e", 4..<5, 6, "a **b X d** e"),
        ("a ***b* c** d", 2..<4, 4, "a **Xc** d"),
        ("[ab](u) c", 0..<1, 1, "[Xb](u) c"),
        ("[ab](u) c", 0..<3, 0, "Xc"),
        ("> a\n> b", 1..<2, 3, "> aXb"),
        ("> a\n> b", 1..<3, 3, "> aX"),
        ("> a\n> b", 2..<3, 6, "> a\n> X"),
        ("a \\* b", 2..<3, 2, "a X b"),
        ("a ![b](c) d", 2..<3, 2, "a X d"),
        ("- a *b*", 0..<3, 0, "X"),
    ])
    func typedTextReplacesTheSelection(source: String, display: Range<Int>, offset: Int, replaced: String) {
        let rendered = rendered(source)
        let ranges = rendered.map.sourceRanges(forDisplay: display)
        #expect(rendered.map.insertionOffset(replacing: display) == offset)
        #expect(replacing(ranges, with: "X", at: offset, in: rendered.source) == replaced)
    }

    @Test(arguments: [false, true])
    func emptyRangeInsertsAtTheCursor(active: Bool) {
        let map = rendered("a **b** c", active: active).map
        for offset in -1...12 {
            #expect(map.insertionOffset(replacing: offset..<offset) == map.source(forDisplay: offset))
        }
    }

    @Test func activeBlocksInsertAtTheStartOfTheSelection() {
        #expect(rendered("a **bc** d", active: true).map.insertionOffset(replacing: 3..<6) == 3)
    }
}
