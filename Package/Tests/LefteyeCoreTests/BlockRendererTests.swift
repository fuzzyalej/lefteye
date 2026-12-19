import Foundation
import Markdown
import Testing

@testable import LefteyeCore

private func run(_ range: Range<Int>, _ styles: Run.Style...) -> Run {
    Run(range: range, styles: Set(styles))
}

private func symbols(of source: String) -> [String] {
    let rendered = rendered(source, active: true)
    let units = Array(rendered.source.utf16)
    return rendered.runs.filter { $0.styles == [.symbol] }.map { String(decoding: units[$0.range], as: UTF16.self) }
}

@Suite struct BlockRendererInactiveTests {
    @Test func strong() {
        let rendered = rendered("a **b** c")
        #expect(rendered.text == "a b c")
        #expect(rendered.runs == [run(2..<3, .strong)])
        #expect(rendered.map.display(forSource: 4) == 2)
        #expect(rendered.map.source(forDisplay: 2) == 4)
        #expect(!rendered.isActive)
    }

    @Test(arguments: [
        ("One\ntwo", "One two"), ("## Hi", "Hi"), ("- [ ] do", "do"), ("&amp; \\*", "& *"),
        ("One \n   two", "One two"), ("a\rb", "a b"), ("a\r\nb", "a b"), ("a\tb  ", "a\tb"), ("a\0b", "a\u{FFFD}b"),
    ])
    func text(source: String, text: String) {
        #expect(rendered(source).text == text)
        #expect(rendered(source).runs == [])
    }

    @Test func headingMapsPastItsNumberSigns() {
        #expect(rendered("## Hi").map.source(forDisplay: 0) == 3)
    }

    @Test(arguments: [
        ("> a\n> b", "a b"), ("> a\nb", "a b"), (">a\n>  b", "a b"), ("> > a\n>> b", "a b"), ("- a\n  b", "a b"), ("- a\nb", "a b"),
        ("12) a\n    b", "a b"), ("- [x] a\n  b", "a b"), ("- [ ]\n  a", "a"), ("-\n  a", "a"), ("-\n  > a", "a"), ("> - [X] a", "a"),
        ("> 1. [ ] a\n>    b", "a b"), ("- > - a\n  >   b", "a b"), ("- [x](y)", "x"), ("- [x]a", "[x]a"), ("- \\[x] a", "[x] a"),
        ("\u{FEFF}a", "a"), ("> a\n    > b", "a > b"), ("- > a\n     > b", "a b"), ("- > a\n      > b", "a > b"), (">\ta", "a"), ("-\ta", "a"),
    ])
    func containerPrefixesAreRemoved(source: String, text: String) {
        #expect(rendered(source).text == text)
    }

    @Test func prefixesOfLaterBlocksInAnItemAreRemoved() {
        #expect(rendered("- a\n\n  b\n  c", at: 1).text == "b c")
        #expect(rendered("> - a\n>\n>   # b", at: 2).text == "b")
        #expect(rendered("- a\n\n  > b\n  > c\n      > d", at: 1).text == "b c > d")
    }

    @Test(arguments: [
        ("# a #", "a"), ("# a ## ", "a"), ("# a#", "a#"), ("# a \\#", "a #"), ("#", ""), ("## ##", ""), ("#\ta", "a"), ("   ### a", "a"),
        ("a\n===", "a"), ("a\nb\n---", "a b"), ("> a\n> ---", "a"), ("- # a", "a"), ("- [ ] # a\n  ---", "# a"), ("-\n  # a", "a"), ("- [ ]\n  ---", ""), ("- [ ]\n  a\n  ---", "a"),
        ("# *a* #", "a"), ("#a\n---", "#a"),
    ])
    func headingSyntaxIsRemoved(source: String, text: String) {
        #expect(rendered(source).text == text)
    }

    @Test(arguments: [
        ("> [!TIP]\n> a", "a"), ("> [!tip]  \n> a\n> b", "a b"), ("> [!TIP]", ""), ("> [!TIP]\n> a\n> ===", "a"), ("- > [!NOTE]\n  > a", "a"),
        ("> > [!TIP]\n> > a", "a"), ("> [!TIP] a", "[!TIP] a"), ("> [!OTHER]", "[!OTHER]"),
    ])
    func calloutMarkerLineIsRemoved(source: String, text: String) {
        #expect(rendered(source).text == text)
    }

    @Test func onlyTheFirstLineOfACalloutIsItsMarker() {
        #expect(rendered("> [!TIP]\n>\n> [!TIP]", at: 2).text == "[!TIP]")
        #expect(rendered("x\n\n> a\n> > [!TIP]\n> > b", at: 2).text == "b")
        #expect(rendered("- > [!TIP]\n  > a\n- > [!TIP]\n  > b", at: 1).text == "b")
    }

    @Test(arguments: [
        ("a  \nb", "a\u{2028}b"), ("a    \n  b", "a\u{2028}b"), ("a\\\nb", "a\u{2028}b"), ("a<br>b", "a\u{2028}b"), ("a<br />b", "a\u{2028}b"),
        ("a<BR/>b", "a\u{2028}b"), ("> a  \n> b", "a\u{2028}b"), ("a\\", "a\\"),
    ])
    func hardBreaksAreLineSeparators(source: String, text: String) {
        #expect(rendered(source).text == text)
        #expect(rendered(source).runs == [])
    }

    @Test func otherInlineHTMLIsVisible() {
        let rendered = rendered("a <kbd>b</kbd>")
        #expect(rendered.text == "a <kbd>b</kbd>")
        #expect(rendered.runs == [run(2..<7, .symbol), run(8..<14, .symbol)])
        #expect(LefteyeCoreTests.rendered("a <brx> <!-- c\nd -->").text == "a <brx> <!-- c d -->")
    }

    @Test(arguments: [
        ("```swift\na\n  b\n```", "a\n  b"), ("~~~\na\n~~~", "a"), ("```\na", "a"), ("```\na\n\n", "a\n"), ("```\n```", ""), ("```\n\n```", ""),
        ("````\n```\n````", "```"), ("  ```\n  a\n b\n   c\n  ```", "a\nb\n c"), ("    a\n\n      b", "a\n\n  b"), ("\ta\n\t\tb", "a\n\tb"),
        ("> ```\n> a\n>  b\n>\n> c\n> ```", "a\n b\n\nc"), ("- ```\n  a\n    b\n  ```", "a\n  b"), ("-     a\n\n        b", "a\n\n  b"),
        ("1. > ```\n   > a\n   > ```", "a"), (">     a\n>      b", "a\n b"), ("    ```\n    a", "```\na"), ("```\n\\```\nb\n```", "\\```\nb"),
        ("```\na\rb\n```", "a\nb"), ("-\n      a", "a"), ("```\n  ", "  "),
    ])
    func codeIsItsContent(source: String, text: String) {
        let rendered = rendered(source)
        #expect(rendered.text == text)
        #expect(rendered.runs == (text.isEmpty ? [] : [run(0..<text.utf16.count, .code)]))
        #expect(mapProblem(rendered) == nil)
    }

    @Test(arguments: [
        ("- a\n\n  ```\n  b\n    c\n  ```", 1, "b\n  c"),
        ("- a\n\n      b\n        c", 1, "b\n  c"),
        ("- a\n\n        b\n      c", 1, "  b\nc"),
        ("- a\n  - b\n\n        c", 2, "c"),
        ("10. a\n\n        b\n\n         c", 1, "b\n\n c"),
        ("> - a\n>\n>       b\n>        c", 2, "b\n c"),
        ("- > 1. a\n  >\n  >        b", 2, "b"),
    ])
    func codeInAnItemLosesTheItemsIndentation(source: String, position: Int, text: String) {
        #expect(BlockParser.parse(source)[position].kind == .code(language: nil))
        #expect(rendered(source, at: position).text == text)
    }

    @Test(arguments: [
        ("<div>\n  a\n</div>", 0, "<div>\n  a\n</div>"), ("> <div>\n>   a\n> </div>", 0, "<div>\n  a\n</div>"),
        ("- <div>\n    a\n  </div>", 0, "<div>\n  a\n</div>"), ("- b\n\n  <div>\n    a\n  </div>", 1, "<div>\n  a\n</div>"),
    ])
    func htmlIsItsSourceWithoutPrefixes(source: String, position: Int, text: String) {
        let rendered = rendered(source, at: position)
        #expect(rendered.text == text)
        #expect(rendered.runs == [run(0..<text.utf16.count, .code)])
    }

    @Test(arguments: ["| a |\n|---|\n| b |", "---\na: b\n---", "***", "> ---", "- | a |\n  |---|"])
    func blocksThatAreDrawnAreOneCharacter(source: String) {
        #expect(rendered(source).text == "\u{FFFC}")
        #expect(rendered(source).runs == [])
        #expect(mapProblem(rendered(source)) == nil)
    }

    @Test func imageBlockIsOneCharacter() {
        let rendered = rendered("- ![a *b*](c.png \"t\")  ")
        #expect(rendered.text == "\u{FFFC}")
        #expect(rendered.runs == [run(0..<1, .image(source: "c.png", alt: "a b"))])
        #expect(rendered.map.source(forDisplay: 0) == 2)
        let unresolved = BlockRenderer.render(Block(kind: .image, containers: [], range: 0..<7), in: "![a][b]", active: false)
        #expect(unresolved.text == "\u{FFFC}")
    }

    @Test func linkDefinitionsAreSymbols() {
        let rendered = rendered("[a]: b\n  'c'")
        #expect(rendered.text == "[a]: b\n  'c'")
        #expect(rendered.runs == [run(0..<12, .symbol)])
        #expect(LefteyeCoreTests.rendered("> [a]: b\n> [c]: d").text == "[a]: b\n[c]: d")
    }

    @Test func imageInAParagraph() {
        let rendered = rendered("a ![b `c` ![d](e)](f) g")
        #expect(rendered.text == "a \u{FFFC} g")
        #expect(rendered.runs == [run(2..<3, .image(source: "f", alt: "b c d"))])
    }

    @Test func autolinks() {
        let rendered = rendered("<http://a.b/?c&amp;d\\*> <e@f.g> http://h.i")
        #expect(rendered.text == "http://a.b/?c&d\\* e@f.g http://h.i")
        #expect(rendered.runs == [run(0..<17, .link("http://a.b/?c&d\\*")), run(18..<23, .link("mailto:e@f.g"))])
    }

    @Test func nestedStylesCombine() {
        #expect(rendered("***a***").runs == [run(0..<1, .strong, .emphasis)])
        #expect(rendered("**a *b ~~`c`~~***").runs == [
            run(0..<2, .strong), run(2..<4, .strong, .emphasis), run(4..<5, .strong, .emphasis, .strike, .code),
        ])
        #expect(rendered("[![a](b)](c)").runs == [run(0..<1, .link("c"), .image(source: "b", alt: "a"))])
        #expect(rendered("**a\nb**").runs == [run(0..<3, .strong)])
    }

    @Test(arguments: [
        ("[x](http://y.z)", "http://y.z"), ("[x]( <y z> 'a)b' )", "y z"), ("[x](y(z) \"a\\\"b\")", "y(z)"), ("[x]()", ""), ("[x](y\n\"z\")", "y"),
        ("[x](y \"z\\\")", "y"), ("[x](y&amp;\\*z)", "y&*z"), ("> [x](\n> y\n> (z))", "y"),
    ])
    func links(source: String, destination: String) {
        let rendered = rendered(source)
        #expect(rendered.text == "x")
        #expect(rendered.runs == [run(0..<1, .link(destination))])
    }

    @Test(arguments: [
        ("`a`", "a"), ("`` a`b ``", "a`b"), ("` a`", " a"), ("`  `", "  "), ("`a\nb`", "a b"), ("`\n`", " "), ("`` \n` ``", " `"), ("> `a\n> b`", "a b"), ("`\\*&amp;`", "\\*&amp;"),
    ])
    func codeSpans(source: String, text: String) {
        let rendered = rendered(source)
        #expect(rendered.text == text)
        #expect(rendered.runs == [run(0..<text.utf16.count, .code)])
    }

    @Test(arguments: [
        ("**a*", "*a"), ("*a**", "a*"), ("~a~ ~~~b", "a ~~~b"), ("a_b_c", "a_b_c"), ("[a] [b](", "[a] [b]("), ("``a`", "``a`"), ("&foo; & &#0;", "&foo; & \u{FFFD}"),
        ("&amp;amp; &#65;&copy;&#x42;", "&amp; A©B"), ("^[a](b) ^[c]", "a ^[c]"), ("^[a](b)[c] d", "a d"), ("^[a][b] c", "^[a][b] c"),
        ("[^[a][b] c](d)", "^[a][b] c"), ("1 < 2 > 1", "1 < 2 > 1"), ("\\a\\\\", "\\a\\"), ("===a\n    ===", "===a ==="), ("> a\n===", "a ==="), ("a\n    # b", "a # b"),
    ])
    func literalCharactersStay(source: String, text: String) {
        #expect(rendered(source).text == text)
        #expect(mapProblem(rendered(source)) == nil)
    }
}

@Suite struct BlockRendererReferenceTests {
    @Test(arguments: ["[x][a]", "[x][ A ]", "[x][\na]", "*[x][a]*"])
    func fullReferences(reference: String) {
        let rendered = rendered("\(reference)\n\n[a]: http://y.z")
        #expect(rendered.text == "x")
        #expect(rendered.runs.first?.styles.contains(.link("http://y.z")) == true)
    }

    @Test(arguments: [("[a b][]", "a b"), ("[a b]", "a b"), ("[A  B]", "A  B"), ("[a b][ ]", "a b")])
    func collapsedAndShortcutReferences(reference: String, text: String) {
        let rendered = rendered("\(reference)\n\n> [a\n> b]: <http://y.z>\n> 'title'")
        #expect(rendered.text == text)
        #expect(rendered.runs == [run(0..<text.utf16.count, .link("http://y.z"))])
    }

    @Test(arguments: [
        ("<y z>", "y z"), ("<>", ""), ("y\\", "y\\"), ("y&amp;\\*z", "y&*z"), ("y(z)", "y(z)"), ("<y\\>z>", "y>z"), ("0", "0"), ("*a*_b_", "*a*_b_"),
    ])
    func definedDestinationsAreDecoded(destination: String, expected: String) {
        #expect(rendered("[x]\n\n[x]: \(destination)\n 'title'").runs == [run(0..<1, .link(expected))])
        #expect(rendered("[x]\n\n[x]: \(destination)").runs == [run(0..<1, .link(expected))])
    }

    @Test func destinationsThatLookLikeStandInsStay() {
        let definitions = "\n\n[r]: http://r\n[s]: 0\n[t]: 1"
        #expect(rendered("[a](0)[b][r][c](1)[d][s]" + definitions).runs == [
            run(0..<1, .link("0")), run(1..<2, .link("http://r")), run(2..<3, .link("1")), run(3..<4, .link("0")),
        ])
        #expect(rendered("[a](0)[b][s]*[c][s]*" + definitions).runs == [run(0..<2, .link("0")), run(2..<3, .link("0"), .emphasis)])
        #expect(rendered("x ![a](0) ![b][r] ![c](&#48;)" + definitions).runs == [
            run(2..<3, .image(source: "0", alt: "a")), run(4..<5, .image(source: "http://r", alt: "b")),
            run(6..<7, .image(source: "0", alt: "c")),
        ])
        #expect(rendered("[a](0)[<http://b> *c*][r]" + definitions).runs.map(\.range) == [0..<1, 1..<9, 9..<10, 10..<11])
    }

    @Test(arguments: ["1", "0", "2", "http://s"])
    func linkInsideAReferenceLinkKeepsItsDestination(destination: String) {
        let source = "[a [b](\(destination)) [c] d][r]\n\n[q]: http://q\n[r]: http://r"
        let outer = Run.Style.link("http://r")
        #expect(rendered(source).runs == [run(0..<2, outer), run(2..<3, outer, .link(destination)), run(3..<9, outer)])
        #expect(rendered(source, active: true).runs.first { $0.range == 4..<5 }?.styles == [outer, .link(destination)])
    }

    @Test func largeImageDefinitionsWorkInEveryBlock() {
        let image = "data:image/png;base64," + String(repeating: "A", count: 60_000)
        let source = "![x][a] one\n\ntwo ![x][a] end\n\n![x][a]\n\n- ![x][a]\n\n![x]\n[a]\n\n[a]: \(image)"
        let blocks = BlockParser.parse(source)
        #expect(blocks.map(\.kind) == [.paragraph, .paragraph, .image, .image, .paragraph, .linkDefinitions])
        let runs = BlockRenderer.render(blocks, in: source, active: nil).map(\.runs)
        let style = Run.Style.image(source: image, alt: "x")
        #expect(runs.prefix(4) == [[run(0..<1, style)], [run(4..<5, style)], [run(0..<1, style)], [run(0..<1, style)]])
        #expect(batchProblem(source) == nil)
    }

    @Test func manyReferencesToALongDestinationAreAllLinks() {
        let url = "http://a.b/" + String(repeating: "c", count: 200)
        let source = (0..<600).map { "item \($0) [x][a]\n\n" }.joined() + "[a]: \(url)"
        let blocks = BlockRenderer.render(BlockParser.parse(source), in: source, active: nil)
        #expect(blocks.dropLast().allSatisfy { $0.runs.last?.styles == [.link(url)] })
        #expect(batchProblem(source) == nil)
    }

    @Test(arguments: [(170_000, "[a] ", "a"), (40_000, "[k] ", "\u{212A}")])
    func referencesShorterThanTheirStandInsAreAllLinks(count: Int, reference: String, label: String) throws {
        let paragraph = String(repeating: reference, count: 100) + "\n\n"
        let definitions = (0..<10_000).map { "[z\($0)]: b\n" }.joined()
        let source = String(repeating: paragraph, count: count / 100) + definitions + "[\(label)]: http://x"
        let blocks = BlockParser.parse(source)
        let batch = BlockRenderer.render(blocks, in: source, active: nil)
        #expect(batch.dropLast().allSatisfy { $0.runs.count == 100 })
        let last = blocks.count - 2
        let alone = BlockRenderer.render(blocks[last], in: source, definitions: LinkDefinitions(blocks: blocks, in: source), active: false)
        #expect(alone == batch[last])
    }

    @Test(arguments: [(1, 1), (10, 30_000), (200_000, 1), (200_000, 12_000), (30_000, 120_000)])
    func referencesCannotReachTheLimitOfCmark(referenceCount: Int, definitionCount: Int) throws {
        let definitions = (0..<definitionCount).map { "[\($0)]: b\n" }.joined()
        var content = InlineContent()
        content.append(Array(String(repeating: "[a]", count: referenceCount).utf8)[...], at: 0)
        let job = InlineBatch.Job(content: content, isActive: false)
        let batch = InlineBatch([job], definitions: LinkDefinitions(blocks: BlockParser.parse(definitions), in: definitions))
        let markdown = batch.markdown(for: [job], names: [])
        let longestStandIn = String(definitionCount - 1).utf8.count
        #expect(max(100_000, markdown.utf8.count) >= referenceCount * longestStandIn)
    }

    @Test func manyDifferentReferencesStayUnderTheLimit() {
        let labels = (0..<3_000).map { String(UnicodeScalar(0x4E00 + $0)!) }
        let text = String(repeating: labels.map { "[\($0)] " }.joined(), count: 12)
        let source = text + "\n\n" + labels.map { "[\($0)]: http://\($0)" }.joined(separator: "\n")
        #expect(rendered(source).text.utf16.count == 71_999)
    }

    @Test func firstDefinitionWins() {
        #expect(rendered("[a]\n\n[a]: b\n[a]: c\n\n[a]: d").runs == [run(0..<1, .link("b"))])
    }

    @Test func imageReference() {
        #expect(rendered("a ![b]\n\n- [b]: c").runs == [run(2..<3, .image(source: "c", alt: "b"))])
    }

    @Test func undefinedReferencesStay() {
        #expect(rendered("[x][a] [a]").text == "[x][a] [a]")
        let source = "[x][a]\n\n[a]: b"
        #expect(BlockRenderer.render(BlockParser.parse(source)[0], in: source, active: false).text == "[x][a]")
        #expect(rendered("[a][b]\n\n[a]: c").text == "[a][b]")
    }

    @Test func definitionsCompareByTheirText() {
        func definitions(_ source: String) -> LinkDefinitions {
            LinkDefinitions(blocks: BlockParser.parse(source), in: source)
        }
        #expect(definitions("a\n\nb") == .none)
        #expect(definitions("[a]: b\n\nc") == definitions("d\n\n[a]: b"))
        #expect(definitions("[a]: b") != definitions("[a]: c"))
    }
}

@Suite struct BlockRendererActiveTests {
    @Test func strongAndSoftBreak() {
        let rendered = rendered("a **b**\nc", active: true)
        #expect(rendered.text == "a **b** c")
        #expect(rendered.runs == [run(2..<4, .symbol), run(4..<5, .strong), run(5..<7, .symbol)])
        #expect(rendered.isActive)
    }

    @Test func quotePrefixesAreSymbols() {
        let rendered = rendered("> a\n> b", active: true)
        #expect(rendered.text == rendered.source)
        #expect(rendered.runs == [run(0..<2, .symbol), run(4..<6, .symbol)])
    }

    @Test(arguments: [
        ("a\nb", "a b"), ("a  \nb", "a  \u{2028}b"), ("a\\\nb", "a\\\u{2028}b"), ("a\n  b", "a   b"), ("> a\nb", "> a b"), ("> a  \n> b", "> a  \n> b"),
        ("- a\n  b", "- a\n  b"), ("- a\nb", "- a b"), ("`a\nb`", "`a b`"), ("[a](\nb)", "[a]( b)"), ("a\r\nb", "a  b"), ("a\rb", "a b"), ("-\n  a", "-\n  a"),
        ("a\nb\n===", "a b\n==="), ("> [!TIP]\na", "> [!TIP]\na"), ("a<br>b", "a<br>b"),
    ])
    func lineBreaks(source: String, text: String) {
        #expect(rendered(source, active: true).text == text)
    }

    @Test(arguments: [
        ("- [ ] a", ["- [ ] "]), ("## Hi ##", ["## ", " ##"]), ("Hi\n===", ["==="]), ("[a](b \"c\")", ["[", "](b \"c\")"]), ("`` a ``", ["`` ", " ``"]),
        ("a\\*", ["\\"]), ("> [!TIP]\n> a", ["> [!TIP]", "> "]), ("<http://a.b>", ["<", ">"]), ("![*a*](b)", ["![*", "*](b)"]), ("***a** b*", ["***", "**", "*"]),
        ("```c\na\n```", ["```c", "```"]), ("> ```\n> a\n> ```", ["> ```", "> ", "> ```"]), ("    a", ["    "]), ("> <div>\n> a", ["> ", "> "]), ("***", ["***"]),
        ("[a]: b", ["[a]: b"]), ("---\na: b\n---", ["---", "---"]), ("> | a |\n> |---|", ["> ", "> "]), ("a<br>b", ["<br>"]), ("a &amp; b", []),
    ])
    func syntaxIsSymbols(source: String, expected: [String]) {
        #expect(symbols(of: source) == expected)
    }

    @Test func contentKeepsItsStyles() {
        #expect(rendered("[*a*](b)", active: true).runs == [run(0..<2, .symbol), run(2..<3, .emphasis, .link("b")), run(3..<8, .symbol)])
        #expect(rendered("```\na\nb\n```", active: true).runs == [run(0..<3, .symbol), run(4..<7, .code), run(8..<11, .symbol)])
        #expect(rendered("> <i>\n> a", active: true).runs == [run(0..<2, .symbol), run(2..<6, .code), run(6..<8, .symbol), run(8..<9, .code)])
        #expect(rendered("a `b`", active: true).runs == [run(2..<3, .symbol), run(3..<4, .code), run(4..<5, .symbol)])
    }

    @Test(arguments: ["> ```\n> a\n> ```", "| a |\n|---|", "<div>\na\n</div>", "---\na: b\n---", "[a]: b\n[c]: d", "    a\n\n    b"])
    func blocksThatShowTheirSourceUnchanged(source: String) {
        #expect(rendered(source, active: true).text == source)
        #expect(mapProblem(rendered(source, active: true)) == nil)
    }

    @Test func emojiAndCombiningCharacters() {
        #expect(mapProblem(rendered("**👨‍👩‍👧**é", active: true)) == nil)
        #expect(rendered("**👨‍👩‍👧**é", active: true).runs == [run(0..<2, .symbol), run(2..<10, .strong), run(10..<12, .symbol)])
    }
}

@Suite struct BlockRendererDepthTests {
    @Test(arguments: [false, true])
    func textThatIsTooDeepHasNoStyles(active: Bool) {
        let text = String(repeating: "*a ", count: 100_000) + "\nb"
        let rendered = rendered("> " + text, active: active)
        var shown = Array((active ? "> " + text.replacing("\n", with: " ") : text.replacing(" \n", with: " ")).utf16)
        #expect(rendered.breaks.allSatisfy { shown[$0] == 0x20 })
        #expect(rendered.breaks.isEmpty != active)
        for position in rendered.breaks { shown[position] = 0x0A }
        #expect(rendered.text == String(decoding: shown, as: UTF16.self))
        #expect(rendered.runs == (active ? [run(0..<2, .symbol)] : []))
        #expect(rendered.map.source(forDisplay: 5) == (active ? 5 : 7))
    }

    @Test func textThatIsTooDeepLeavesOtherBlocksAlone() {
        let deep = String(repeating: "*a ", count: 100_000)
        let nearlyDeep = String(repeating: "*a ", count: 60_000)
        let source = "**b** [c]\n\n\(deep)\n\n\(nearlyDeep)**d**\n\n# *e*\n\n[c]: f"
        let blocks = BlockParser.parse(source)
        let definitions = LinkDefinitions(blocks: blocks, in: source)
        let batch = BlockRenderer.render(blocks, in: source, active: nil)
        #expect(batch[0].runs == [run(0..<1, .strong), run(2..<3, .link("f"))])
        #expect(batch[1].runs == [])
        #expect(batch[2].runs == [run(180_000..<180_001, .strong)])
        #expect(batch[3].runs == [run(0..<1, .emphasis)])
        for (block, rendered) in zip(blocks, batch) {
            #expect(BlockRenderer.render(block, in: source, definitions: definitions, active: false) == rendered)
        }
    }

    @Test(arguments: [("*a ", " a*", 39_000), ("![a", "](b)", 79_000), ("[", "](b)", 79_000), ("^[", "](b)", 79_000), ("~a ~~b ", " b~~ a~", 19_000)])
    func deepNestingDoesNotCrash(opener: String, closer: String, count: Int) {
        let source = String(repeating: opener, count: count) + "x" + String(repeating: closer, count: count)
        for active in [false, true] {
            let rendered = rendered(source, active: active)
            #expect(rendered.text.utf16.count <= source.utf16.count)
            #expect(rendered.map.source(forDisplay: 0) >= 0)
        }
    }

    @Test func rangeOutsideTheSourceDoesNotCrash() {
        let block = Block(kind: .paragraph, containers: [.quote], range: 2..<90)
        #expect(BlockRenderer.render(block, in: "> a", active: false).text == "a")
        #expect(BlockRenderer.render(Block(kind: .rule, containers: [], range: 5..<9), in: "a", active: true).text == "")
        #expect(BlockRenderer.render([block], in: "", active: 7).map(\.text) == [""])
        #expect(BlockRenderer.render([], in: "a", active: nil) == [])
    }

    @Test(arguments: [
        Block.Kind.heading(3), .paragraph, .code(language: nil), .table, .image, .html, .rule, .frontMatter, .linkDefinitions,
    ])
    func blockThatDoesNotMatchItsSourceDoesNotCrash(kind: Block.Kind) {
        let containers: [[Block.Container]] = [
            [], [.quote, .bullet(first: true)], [.callout(.tip)], [.ordered(1, first: false), .task(done: true, first: true)],
        ]
        for source in ["", "\n", "> - a\n\n===\n", "```", "😀\r\n\u{301}", "[a]: b\n# c #", "\0\n\t\n"] {
            for containers in containers {
                let block = Block(kind: kind, containers: containers, range: 0..<source.utf16.count)
                for active in [false, true] {
                    let problem = mapProblem(BlockRenderer.render(block, in: source, active: active))
                    #expect(problem == nil, "\(block) \(source.debugDescription)")
                }
            }
        }
    }
}

private struct VisibleText: MarkupWalker {
    struct Block {
        let text: String
        let isInContainer: Bool
    }

    private(set) var blocks: [Block] = []
    private var current = ""

    mutating func visitParagraph(_ paragraph: Paragraph) { add(paragraph) }
    mutating func visitHeading(_ heading: Heading) { add(heading) }
    mutating func visitTable(_ table: Table) {}
    mutating func visitText(_ text: Text) { current += text.string }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) { current += " " }
    mutating func visitLineBreak(_ lineBreak: LineBreak) { current += "\u{2028}" }
    mutating func visitInlineCode(_ code: InlineCode) { current += code.code }
    mutating func visitImage(_ image: Image) { current += "\u{FFFC}" }

    mutating func visitInlineHTML(_ html: InlineHTML) {
        if html.rawHTML.contains(/^<[bB][rR]\s*\/?>/) {
            current += "\u{2028}"
        } else {
            current += HTMLImage(tag: html.rawHTML) == nil ? html.rawHTML.replacing("\n", with: " ") : "\u{FFFC}"
        }
    }

    private mutating func add(_ markup: any Markup) {
        current = ""
        descendInto(markup)
        let isAboveTable = markup.range == nil
        let isInContainer = !(markup.parent is Document)
        let text = isAboveTable ? current.trimmingCharacters(in: .whitespaces) : current
        blocks.append(Block(text: text, isInContainer: isInContainer))
    }
}

private func batchProblem(_ source: String) -> String? {
    let blocks = BlockParser.parse(source)
    let definitions = LinkDefinitions(blocks: blocks, in: source)
    let inactive = BlockRenderer.render(blocks, in: source, active: nil)
    if inactive.count != blocks.count { return "\(blocks.count) blocks rendered as \(inactive.count)" }
    for (position, block) in blocks.enumerated() {
        let active = BlockRenderer.render(block, in: source, definitions: definitions, active: true)
        if BlockRenderer.render(block, in: source, definitions: definitions, active: false) != inactive[position] {
            return "\(block) renders differently alone"
        }
        if let problem = mapProblem(inactive[position]) { return "\(inactive[position].source.debugDescription): \(problem)" }
        if let problem = mapProblem(active) { return "active \(active.source.debugDescription): \(problem)" }
    }
    let middle = blocks.count / 2
    let mixed = BlockRenderer.render(blocks, in: source, active: middle)
    for (position, block) in blocks.enumerated() {
        let expected = position == middle
            ? BlockRenderer.render(block, in: source, definitions: definitions, active: true) : inactive[position]
        if mixed[position] != expected { return "\(block) renders differently next to an active block" }
    }
    return nil
}

private func visibleTextProblem(_ source: String) -> String? {
    let blocks = BlockParser.parse(source)
    let frontMatterEnd = blocks.first { $0.kind == .frontMatter }?.range.upperBound ?? 0
    let body = String(decoding: Array(source.utf16)[frontMatterEnd...], as: UTF16.self)
    let expected: [VisibleText.Block] = withDocument(parsing: body) { document in
        var visible = VisibleText()
        visible.visit(document)
        return visible.blocks
    } ?? []
    let found = zip(blocks, BlockRenderer.render(blocks, in: source, active: nil)).compactMap { block, rendered in
        switch block.kind {
        case .paragraph, .heading, .image: rendered.text
        default: nil
        }
    }
    var rest = found[...]
    for block in expected {
        let text = block.text
        let accepted = block.isInContainer
            ? [text, withoutCheckbox(text), withoutCalloutMarker(text), withoutCheckbox(withoutCalloutMarker(text)), withoutLazyIndentation(text)]
            : [text]
        while let first = rest.first, first.isEmpty, !accepted.contains("") { rest.removeFirst() }
        guard let first = rest.popFirst() else { return accepted.contains("") ? nil : "\(text.debugDescription) is missing" }
        if !accepted.contains(first) { return "\(first.debugDescription) should be \(text.debugDescription)" }
    }
    return rest.allSatisfy(\.isEmpty) ? nil : "\(rest) aren't in the document"
}

private func withoutLazyIndentation(_ text: String) -> String {
    String(text.drop { $0 == " " || $0 == "\t" })
}

private func withoutCheckbox(_ text: String) -> String {
    text.replacing(/^\[[ xX]\]\s*/, with: "")
}

private func withoutCalloutMarker(_ text: String) -> String {
    text.replacing(/^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*/.ignoresCase(), with: "")
}

private struct CodeText: MarkupWalker {
    private(set) var blocks: [String] = []

    mutating func visitCodeBlock(_ code: CodeBlock) { blocks.append(code.code) }
}

private func codeProblem(_ source: String) -> String? {
    let blocks = BlockParser.parse(source)
    let frontMatterEnd = blocks.first { $0.kind == .frontMatter }?.range.upperBound ?? 0
    let body = String(decoding: Array(source.utf16)[frontMatterEnd...], as: UTF16.self)
    let expected: [String] = withDocument(parsing: body) { document in
        var code = CodeText()
        code.visit(document)
        return code.blocks
    } ?? []
    let found = BlockRenderer.render(blocks, in: source, active: nil).filter {
        if case .code = $0.block.kind { true } else { false }
    }
    if found.count != expected.count { return "\(found.count) code blocks for \(expected.count)" }
    for (found, expected) in zip(found, expected) where !found.source.contains("\t") {
        let text = expected.hasSuffix("\n") ? String(expected.dropLast()) : expected
        let normalized = text.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
        if found.text != normalized { return "\(found.text.debugDescription) should be \(normalized.debugDescription)" }
    }
    return nil
}

@Suite struct BlockRendererPropertyTests {
    @Test(arguments: Fixture.names)
    func fixtureRendersTheSameAloneAndHasValidMaps(name: String) throws {
        #expect(batchProblem(try Fixture.text(name)) == nil)
    }

    @Test(arguments: Fixture.names)
    func fixtureShowsWhatCmarkShows(name: String) throws {
        let source = try Fixture.text(name)
        #expect(visibleTextProblem(source) == nil)
        #expect(codeProblem(source) == nil)
    }

    @Test(arguments: Fixture.names)
    func fixtureNeverFallsBackToPlainText(name: String) throws {
        let source = try Fixture.text(name)
        let blocks = BlockParser.parse(source)
        let contents = blocks.compactMap { block -> InlineContent? in
            switch block.kind {
            case .paragraph, .heading, .image: BlockLines(block, in: source).inlineContent()
            default: nil
            }
        }.filter(\.hasMarkup)
        #expect(contents.isEmpty == (name == "tables"))
        let jobs = contents.map { InlineBatch.Job(content: $0, isActive: false) }
        let projections = InlineBatch(jobs, definitions: LinkDefinitions(blocks: blocks, in: source)).project()
        let unmatched = zip(contents, projections).filter { $1 == nil }.map { String(decoding: $0.0.bytes, as: UTF8.self) }
        #expect(unmatched == [])
    }

    @Test(arguments: 0..<10)
    func mutatedFixtures(batch: UInt64) throws {
        for (seed, mutated) in try LefteyeCoreTests.mutatedFixtures(batch: batch) {
            let problem = batchProblem(mutated) ?? visibleTextProblem(mutated) ?? codeProblem(mutated)
            #expect(problem == nil, "seed \(seed)")
        }
    }
}
