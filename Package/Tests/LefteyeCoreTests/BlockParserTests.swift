import Foundation
import Markdown
import Testing

@testable import LefteyeCore

private struct Slice: Equatable {
    let kind: Block.Kind
    let containers: [Block.Container]
    let text: String

    init(_ kind: Block.Kind, _ containers: [Block.Container], _ text: String) {
        self.kind = kind
        self.containers = containers
        self.text = text
    }

    init(_ kind: Block.Kind, _ text: String) {
        self.init(kind, [], text)
    }
}

private func slices(_ source: String) -> [Slice] {
    let text = source as NSString
    return BlockParser.parse(source).map { block in
        let range = NSRange(location: block.range.lowerBound, length: block.range.count)
        return Slice(block.kind, block.containers, text.substring(with: range))
    }
}

private func coverageProblem(_ source: String) -> String? {
    let units = Array(source.utf16)
    let newlines: Set<UInt16> = [10, 13]
    let blanks: Set<UInt16> = [9, 10, 13, 32]
    var cursor = 0
    for block in BlockParser.parse(source) {
        let range = block.range
        if range.isEmpty { return "\(block) is empty" }
        if range.lowerBound < cursor { return "\(block) overlaps the block before it or is out of order" }
        if range.upperBound > units.count { return "\(block) ends past the end of the source" }
        if range.lowerBound > 0, !newlines.contains(units[range.lowerBound - 1]) {
            return "\(block) doesn't start at a line start"
        }
        if range.upperBound < units.count, !newlines.contains(units[range.upperBound]) {
            return "\(block) doesn't end at a line end"
        }
        if let missed = (cursor..<range.lowerBound).first(where: { !blanks.contains(units[$0]) }) {
            return "offset \(missed) isn't in any block"
        }
        cursor = range.upperBound
    }
    if let missed = (cursor..<units.count).first(where: { !blanks.contains(units[$0]) }) {
        return "offset \(missed) isn't in any block"
    }
    return nil
}

private enum Fixture {
    static let names = ["agent-plan", "commonmark-spec", "nested-lists", "tables"]

    static func text(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "md", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

private func mutate(_ source: String, using random: inout SeededGenerator) -> String {
    let fragments = [
        "```", "~~~", "> ", "- ", "|", "|---|\n", "\n", "\n\n", "    ", "\t", "\r", "\0", "1. ", "* ", "[ ] ",
        "[x] ", "# ", "\n===\n", "\n---\n", "[a]: b\n", "[a]:", "\"", "<!--", "-->", "<div>\n", "![", "](", "`", "😀", "é",
    ]
    var characters = Array(source.unicodeScalars)
    for _ in 0..<Int.random(in: 1...12, using: &random) {
        let start = Int.random(in: 0...characters.count, using: &random)
        let end = min(characters.count, start + Int.random(in: 1...40, using: &random))
        switch Int.random(in: 0..<4, using: &random) {
        case 0: characters.removeSubrange(start..<end)
        case 1: characters.insert(contentsOf: characters[start..<end], at: start)
        default: characters.insert(contentsOf: fragments.randomElement(using: &random)!.unicodeScalars, at: start)
        }
    }
    var mutated = String.UnicodeScalarView()
    mutated.append(contentsOf: characters)
    return String(mutated)
}

private func excerpt(of source: String, using random: inout SeededGenerator) -> String {
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    let start = Int.random(in: 0..<max(1, lines.count - 150), using: &random)
    return lines[start..<min(lines.count, start + 150)].joined(separator: "\n")
}

private func words(_ text: String) -> [String] {
    text.split { !$0.isLetter }.map(String.init)
}

private struct Leaf: Equatable {
    let kind: Block.Kind
    let words: [String]
}

private struct LeafCollector: MarkupWalker {
    private(set) var leaves: [Leaf] = []

    mutating func visitParagraph(_ paragraph: Paragraph) {
        let isImage = paragraph.childCount == 1 && paragraph.child(at: 0) is Image
        add(isImage ? .image : .paragraph, paragraph)
    }

    mutating func visitHeading(_ heading: Heading) { add(.heading(heading.level), heading) }
    mutating func visitTable(_ table: Table) { add(.table, table) }
    mutating func visitHTMLBlock(_ html: HTMLBlock) { add(.html, html) }
    mutating func visitThematicBreak(_ rule: ThematicBreak) { add(.rule, rule) }

    mutating func visitCodeBlock(_ code: CodeBlock) {
        let language = code.language?.split(whereSeparator: \.isWhitespace).first.map(String.init)
        add(.code(language: language), code)
    }

    private mutating func add(_ kind: Block.Kind, _ markup: any Markup) {
        var collector = VisibleWordCollector()
        collector.visit(markup)
        leaves.append(Leaf(kind: kind, words: collector.words))
    }
}

private struct VisibleWordCollector: MarkupWalker {
    private(set) var words: [String] = []

    private mutating func add(_ text: String) {
        words += LefteyeCoreTests.words(text)
    }

    mutating func visitText(_ text: Text) { add(text.string) }
    mutating func visitInlineCode(_ code: InlineCode) { add(code.code) }
    mutating func visitInlineHTML(_ html: InlineHTML) { add(html.rawHTML) }
    mutating func visitHTMLBlock(_ html: HTMLBlock) { add(html.rawHTML) }

    mutating func visitCodeBlock(_ code: CodeBlock) { add(code.code) }
}

private func missingWord(from block: [String], in leaf: [String]) -> String? {
    var rest = block[...]
    for word in leaf {
        guard let found = rest.firstIndex(of: word) else { return word }
        rest = rest[(found + 1)...]
    }
    return nil
}

private func leafProblem(_ source: String) -> String? {
    let blocks = slices(source)
    let frontMatter = blocks.first { $0.kind == .frontMatter }
    let body = String(source.unicodeScalars.dropFirst(frontMatter?.text.unicodeScalars.count ?? 0))
    let leaves = withDocument(parsing: body) { document in
        var collector = LeafCollector()
        collector.visit(document)
        return collector.leaves
    }
    guard let leaves else { return "the source is too deep" }
    if let wrong = blocks.first(where: { $0.kind == .linkDefinitions && !$0.text.contains("]:") }) {
        return "\(wrong) isn't a definition"
    }
    let reported = leaves.filter { $0.kind != .paragraph || !hasNoWordsExceptCheckboxes($0.words) }
    let parsed = blocks.filter { block in
        switch block.kind {
        case .frontMatter, .linkDefinitions: false
        case .paragraph: !hasNoWordsExceptCheckboxes(words(block.text))
        default: true
        }
    }
    for (block, leaf) in zip(parsed, reported) {
        if block.kind != leaf.kind { return "\(block) should be \(leaf)" }
        if hasEntityThatCmarkDecodes(block) { continue }
        if let word = missingWord(from: words(block.text), in: leaf.words) { return "\(block) lacks \(word) from \(leaf)" }
        if !startsWithTheLeafOrACheckboxCmarkMissed(block, leaf) { return "\(block) starts before \(leaf)" }
    }
    return parsed.count == reported.count ? nil : "\(parsed.count) blocks for \(reported.count) leaves"
}

private func startsWithTheLeafOrACheckboxCmarkMissed(_ block: Slice, _ leaf: Leaf) -> Bool {
    if case .code(_?) = block.kind { return true }
    let textAfterCheckbox = String(block.text.drop { $0 != "]" })
    let isSame = words(block.text).first == leaf.words.first
    return isSame || (isTask(block) && words(textAfterCheckbox).first == leaf.words.first)
}

private func hasEntityThatCmarkDecodes(_ block: Slice) -> Bool {
    block.text.contains(/&#?\w+;/)
}

private func hasNoWordsExceptCheckboxes(_ words: [String]) -> Bool {
    words.allSatisfy { $0.lowercased() == "x" }
}

private func isTask(_ slice: Slice) -> Bool {
    if case .task = slice.containers.last { true } else { false }
}

@Suite struct BlockParserTests {
    @Test func headingAndParagraph() {
        #expect(BlockParser.parse("# Hi\n\nOne\ntwo\n") == [
            Block(kind: .heading(1), containers: [], range: 0..<4),
            Block(kind: .paragraph, containers: [], range: 6..<13),
        ])
    }

    @Test func bulletAndTask() {
        #expect(BlockParser.parse("- a\n- [x] b\n") == [
            Block(kind: .paragraph, containers: [.bullet(first: true)], range: 0..<3),
            Block(kind: .paragraph, containers: [.task(done: true, first: true)], range: 4..<11),
        ])
    }

    @Test func callout() {
        #expect(BlockParser.parse("> [!TIP]\n> Go\n") == [
            Block(kind: .paragraph, containers: [.callout(.tip)], range: 0..<13),
        ])
    }

    @Test func frontMatter() {
        #expect(BlockParser.parse("---\ntitle: X\n---\n# A\n") == [
            Block(kind: .frontMatter, containers: [], range: 0..<16),
            Block(kind: .heading(1), containers: [], range: 17..<20),
        ])
    }

    @Test func offsetsAreUTF16() {
        #expect(BlockParser.parse("é😀\n\n```swift\nx\n```\n") == [
            Block(kind: .paragraph, containers: [], range: 0..<3),
            Block(kind: .code(language: "swift"), containers: [], range: 5..<19),
        ])
    }

    @Test func linkDefinitions() {
        #expect(BlockParser.parse("[a]: http://x.y\n") == [
            Block(kind: .linkDefinitions, containers: [], range: 0..<15),
        ])
    }

    @Test(arguments: ["", "\n", " \n\t\n"])
    func blankSourceHasNoBlocks(source: String) {
        #expect(BlockParser.parse(source) == [])
    }

    @Test func leafKinds() {
        #expect(slices("## Two\n\nSetext\n===\n\n***\n\n<div>\nx\n</div>\n\n| a |\n|---|\n| b |\n\n    code\n") == [
            Slice(.heading(2), "## Two"),
            Slice(.heading(1), "Setext\n==="),
            Slice(.rule, "***"),
            Slice(.html, "<div>\nx\n</div>"),
            Slice(.table, "| a |\n|---|\n| b |"),
            Slice(.code(language: nil), "    code"),
        ])
    }

    @Test(arguments: [
        ("```\nx\n```", nil),
        ("~~~ swift title=\"x\"\nx\n~~~", "swift"),
        ("```c++\n```", "c++"),
    ])
    func codeLanguageIsTheFirstWord(source: String, language: String?) {
        #expect(slices(source) == [Slice(.code(language: language), source)])
    }
}

@Suite struct BlockParserContainerTests {
    @Test func containersRunFromOutermostToInnermost() {
        #expect(slices("- a\n  - b") == [
            Slice(.paragraph, [.bullet(first: true)], "- a"),
            Slice(.paragraph, [.bullet(first: false), .bullet(first: true)], "  - b"),
        ])
    }

    @Test func onlyTheFirstBlockInAnItemIsFirst() {
        #expect(slices("- a\n\n  b\n- c") == [
            Slice(.paragraph, [.bullet(first: true)], "- a"),
            Slice(.paragraph, [.bullet(first: false)], "  b"),
            Slice(.paragraph, [.bullet(first: true)], "- c"),
        ])
    }

    @Test func orderedItemsCarryTheNumberTheyDisplay() {
        #expect(slices("3. a\n\n   b\n9. c") == [
            Slice(.paragraph, [.ordered(3, first: true)], "3. a"),
            Slice(.paragraph, [.ordered(3, first: false)], "   b"),
            Slice(.paragraph, [.ordered(4, first: true)], "9. c"),
        ])
    }

    @Test(arguments: [
        ("[!NOTE]", Callout.note), ("[!TIP]", .tip), ("[!IMPORTANT]", .important),
        ("[!WARNING]", .warning), ("[!CAUTION]", .caution), ("[!wArNiNg]", .warning),
    ])
    func calloutMarkers(marker: String, callout: Callout) {
        #expect(slices("> \(marker)\n> x") == [Slice(.paragraph, [.callout(callout)], "> \(marker)\n> x")])
    }

    @Test(arguments: ["[!TIP] x", "[!OTHER]", "[!TIP", "x [!TIP]", "\\[!TIP]"])
    func quoteWithoutAnExactMarkerIsNotACallout(firstLine: String) {
        #expect(slices("> \(firstLine)\n> x") == [Slice(.paragraph, [.quote], "> \(firstLine)\n> x")])
    }

    @Test(arguments: ["> [!TIP] ", "> [!TIP]\t ", ">  [!TIP]", ">    [!TIP]  ", ">[!TIP]", ">\t[!TIP]"])
    func calloutMarkerCanHaveSpacesAroundIt(firstLine: String) {
        #expect(slices("\(firstLine)\n> a") == [Slice(.paragraph, [.callout(.tip)], "\(firstLine)\n> a")])
    }

    @Test(arguments: [">      [!TIP]", "> \t\t[!TIP]"])
    func indentedCodeIsNotACalloutMarker(source: String) {
        #expect(slices(source) == [Slice(.code(language: nil), [.quote], source)])
    }

    @Test func markerAfterTheFirstLineIsNotACallout() {
        #expect(slices("> x\n>\n> [!TIP]").map(\.containers) == [[.quote], [.quote], [.quote]])
    }

    @Test func everyBlockInACalloutIsInTheCallout() {
        #expect(slices("> [!note]\n>\n> ```\n> x\n> ```\n> - a\n>   > b") == [
            Slice(.paragraph, [.callout(.note)], "> [!note]"),
            Slice(.paragraph, [.callout(.note)], ">"),
            Slice(.code(language: nil), [.callout(.note)], "> ```\n> x\n> ```"),
            Slice(.paragraph, [.callout(.note), .bullet(first: true)], "> - a"),
            Slice(.paragraph, [.callout(.note), .bullet(first: false), .quote], ">   > b"),
        ])
    }

    @Test func quotesNestWithCallouts() {
        #expect(slices("> a\n> > [!TIP]") == [
            Slice(.paragraph, [.quote], "> a"),
            Slice(.paragraph, [.quote, .callout(.tip)], "> > [!TIP]"),
        ])
    }

    @Test(arguments: ["- ", "-", "* ", "+ "])
    func emptyItemIsAParagraph(item: String) {
        #expect(slices(item) == [Slice(.paragraph, [.bullet(first: true)], item)])
    }

    @Test func emptyItemBetweenItems() {
        #expect(slices("1. a\n2. \n3. b") == [
            Slice(.paragraph, [.ordered(1, first: true)], "1. a"),
            Slice(.paragraph, [.ordered(2, first: true)], "2. "),
            Slice(.paragraph, [.ordered(3, first: true)], "3. b"),
        ])
    }

    @Test func emptyTaskIsAParagraph() {
        #expect(slices("- [ ]\n- [x] ") == [
            Slice(.paragraph, [.task(done: false, first: true)], "- [ ]"),
            Slice(.paragraph, [.task(done: true, first: true)], "- [x] "),
        ])
    }

    @Test func markerOnItsOwnLineBelongsToTheBlockAfterIt() {
        #expect(slices("-\n  a\n\n  b") == [
            Slice(.paragraph, [.bullet(first: true)], "-\n  a"),
            Slice(.paragraph, [.bullet(first: false)], "  b"),
        ])
    }

    @Test func prefixOnlyQuoteLineIsAParagraph() {
        #expect(slices("> a\n>\n> \n> b\n>") == [
            Slice(.paragraph, [.quote], "> a"),
            Slice(.paragraph, [.quote], ">"),
            Slice(.paragraph, [.quote], "> "),
            Slice(.paragraph, [.quote], "> b"),
            Slice(.paragraph, [.quote], ">"),
        ])
    }

    @Test func prefixOnlyLineHasTheContainersAroundIt() {
        #expect(slices("> - a\n>\n>   b\n>\n> - c\n> > d\n> >\n> e") == [
            Slice(.paragraph, [.quote, .bullet(first: true)], "> - a"),
            Slice(.paragraph, [.quote, .bullet(first: false)], ">"),
            Slice(.paragraph, [.quote, .bullet(first: false)], ">   b"),
            Slice(.paragraph, [.quote], ">"),
            Slice(.paragraph, [.quote, .bullet(first: true)], "> - c"),
            Slice(.paragraph, [.quote, .quote], "> > d"),
            Slice(.paragraph, [.quote, .quote], "> >"),
            Slice(.paragraph, [.quote], "> e"),
        ])
    }

    @Test func taskStateComesFromItsOwnCheckbox() {
        #expect(slices("- [ ] see [x]\n- [X] b").map(\.containers) == [
            [.task(done: false, first: true)],
            [.task(done: true, first: true)],
        ])
    }

    @Test(arguments: ["- [ ] # a\n  ---", "- [ ] # a\n  b\n  ---", "- [x] ## a\n  ---"])
    func setextHeadingInATaskCanStartWithANumberSign(source: String) {
        let done = source.contains("x")
        #expect(BlockParser.parse(source) == [
            Block(kind: .heading(2), containers: [.task(done: done, first: true)], range: 0..<source.utf16.count),
        ])
    }

    @Test func tasksWorkInsideQuotes() {
        #expect(slices("> - [x] a") == [
            Slice(.paragraph, [.quote, .task(done: true, first: true)], "> - [x] a"),
        ])
    }

    @Test(arguments: ["- [x](y)", "- [x]a", "-     [x] a", "- \\[x] a"])
    func bracketsThatAreNotACheckbox(source: String) {
        #expect(slices(source).map(\.containers) == [[.bullet(first: true)]])
    }
}

@Suite struct BlockParserFrontMatterTests {
    @Test func endsAtDots() {
        #expect(slices("---\na: b\n...\nx") == [
            Slice(.frontMatter, "---\na: b\n..."),
            Slice(.paragraph, "x"),
        ])
    }

    @Test func isOrdinaryMarkdownWithoutAClosingLine() {
        #expect(slices("---\na: b\n") == [Slice(.rule, "---"), Slice(.paragraph, "a: b")])
    }

    @Test func closingLineMustMatchExactly() {
        #expect(slices("---\na\n--- \nb") == [
            Slice(.rule, "---"),
            Slice(.heading(2), "a\n--- "),
            Slice(.paragraph, "b"),
        ])
    }

    @Test(arguments: ["\n---\na\n---", "--- \na\n---"])
    func mustStartOnLineOneExactly(source: String) {
        #expect(slices(source).map(\.kind) == [.rule, .heading(2)])
    }

    @Test(arguments: ["---\n---", "---\na: b\n---", "---\n\nfoo: 😀\n\n---"])
    func canBeTheWholeFile(source: String) {
        #expect(slices(source) == [Slice(.frontMatter, source)])
        #expect(slices(source + "\n") == [Slice(.frontMatter, source)])
    }

    @Test func laterOffsetsCountIt() {
        #expect(slices("---\nt: 😀\n---\n\n> é\n>\n\n[a]: b") == [
            Slice(.frontMatter, "---\nt: 😀\n---"),
            Slice(.paragraph, [.quote], "> é"),
            Slice(.paragraph, [.quote], ">"),
            Slice(.linkDefinitions, "[a]: b"),
        ])
    }
}

@Suite struct BlockParserImageTests {
    @Test(arguments: ["![a](b)", "![a](b \"c\")  ", "![*a* `b`](c)"])
    func paragraphThatHoldsOnlyAnImage(source: String) {
        #expect(slices(source) == [Slice(.image, source)])
    }

    @Test func imageByReference() {
        #expect(slices("- ![a][b]\n\n[b]: c") == [
            Slice(.image, [.bullet(first: true)], "- ![a][b]"),
            Slice(.linkDefinitions, "[b]: c"),
        ])
    }

    @Test(arguments: ["x ![a](b)", "![a](b) x", "![a](b)\n![c](d)", "[![a](b)](c)", "**![a](b)**"])
    func imageWithAnythingElseStaysAParagraph(source: String) {
        #expect(slices(source) == [Slice(.paragraph, source)])
    }
}

@Suite struct BlockParserRangeTests {
    @Test(arguments: ["\nb", "\n\nb", "\n\n\nb"])
    func setextHeadingEndsAtItsUnderline(rest: String) {
        #expect(slices("A\n===" + rest) == [Slice(.heading(1), "A\n==="), Slice(.paragraph, "b")])
    }

    @Test func setextHeadingBeforeAnotherUnderline() {
        #expect(slices("A\n===\n===") == [Slice(.heading(1), "A\n==="), Slice(.paragraph, "===")])
        #expect(slices("A\n---\n---") == [Slice(.heading(2), "A\n---"), Slice(.rule, "---")])
        #expect(slices("#A\n---\n[a]: b") == [Slice(.heading(2), "#A\n---"), Slice(.linkDefinitions, "[a]: b")])
    }

    @Test func setextHeadingAtTheEndOfAContainer() {
        #expect(slices("> A\n> ---\n---") == [Slice(.heading(2), [.quote], "> A\n> ---"), Slice(.rule, "---")])
        #expect(slices("- A\n  ---\n\nb") == [
            Slice(.heading(2), [.bullet(first: true)], "- A\n  ---"),
            Slice(.paragraph, "b"),
        ])
    }

    @Test(arguments: ["---", "# A", "#"])
    func singleLineBlockLeavesOutBlankLinesAfterIt(line: String) {
        #expect(slices("x\n\n\(line)\n\n\ny").map(\.text) == ["x", line, "y"])
    }

    @Test func emptyHeadingWithoutAReportedRange() {
        #expect(slices("- a\n\n  ##\n\n  ---\n  #\n  [b]: c\n  # #\n  d") == [
            Slice(.paragraph, [.bullet(first: true)], "- a"),
            Slice(.heading(2), [.bullet(first: false)], "  ##"),
            Slice(.rule, [.bullet(first: false)], "  ---"),
            Slice(.heading(1), [.bullet(first: false)], "  #"),
            Slice(.linkDefinitions, [.bullet(first: false)], "  [b]: c"),
            Slice(.heading(1), [.bullet(first: false)], "  # #"),
            Slice(.paragraph, [.bullet(first: false)], "  d"),
        ])
        #expect(slices("> #\n- #\n  a") == [
            Slice(.heading(1), [.quote], "> #"),
            Slice(.heading(1), [.bullet(first: true)], "- #"),
            Slice(.paragraph, [.bullet(first: false)], "  a"),
        ])
    }

    @Test func setextHeadingBeforeTextAboveATable() {
        #expect(slices("A\n===\n===\n| a |\n|---|") == [
            Slice(.heading(1), "A\n==="),
            Slice(.paragraph, "==="),
            Slice(.table, "| a |\n|---|"),
        ])
    }

    @Test(arguments: ["<!-- a\nb -->", "<!-- a\n\nb -->", "<pre>\nx\n</pre>", "<!-- a -->", "<?a\n?>"])
    func htmlIncludesItsClosingLine(html: String) {
        #expect(slices(html + "\nc") == [Slice(.html, html), Slice(.paragraph, "c")])
        #expect(slices(html + "\n\nc") == [Slice(.html, html), Slice(.paragraph, "c")])
    }

    @Test func textAboveATableIsItsOwnBlock() {
        #expect(slices("one\ntwo\n| a |\n|---|\n| b |\n\nc") == [
            Slice(.paragraph, "one\ntwo"),
            Slice(.table, "| a |\n|---|\n| b |"),
            Slice(.paragraph, "c"),
        ])
        #expect(slices("> one\n> | a |\n> |---|") == [
            Slice(.paragraph, [.quote], "> one"),
            Slice(.table, [.quote], "> | a |\n> |---|"),
        ])
    }

    @Test func unclosedFenceEndsWithItsContainer() {
        #expect(slices("> ```\n> x\ny") == [
            Slice(.code(language: nil), [.quote], "> ```\n> x"),
            Slice(.paragraph, "y"),
        ])
        #expect(slices("> ```\n> x\n\n[a]: b") == [
            Slice(.code(language: nil), [.quote], "> ```\n> x"),
            Slice(.linkDefinitions, "[a]: b"),
        ])
        #expect(slices("- ```\n  x\n[a]: b") == [
            Slice(.code(language: nil), [.bullet(first: true)], "- ```\n  x"),
            Slice(.linkDefinitions, "[a]: b"),
        ])
    }

    @Test func unclosedFenceRunsToTheEndOfTheFile() {
        #expect(BlockParser.parse("```\nx\n\n") == [Block(kind: .code(language: nil), containers: [], range: 0..<6)])
    }

    @Test func closedFenceLeavesOutWhatFollows() {
        #expect(slices("```\nx\n```\n\n[a]: b").map(\.text) == ["```\nx\n```", "[a]: b"])
        #expect(slices("````\n```\n````\n```").map(\.text) == ["````\n```\n````", "```"])
    }

    @Test func fenceWithContentThatStartsLikeTheFence() {
        #expect(slices("```\n```` a\nb\n```\nc").map(\.text) == ["```\n```` a\nb\n```", "c"])
    }

    @Test func indentedCodeLeavesOutBlankLinesAfterIt() {
        #expect(slices("    x\n\n    y\n\n\nz") == [
            Slice(.code(language: nil), "    x\n\n    y"),
            Slice(.paragraph, "z"),
        ])
        #expect(slices(">     x\n>\n> y") == [
            Slice(.code(language: nil), [.quote], ">     x"),
            Slice(.paragraph, [.quote], ">"),
            Slice(.paragraph, [.quote], "> y"),
        ])
        #expect(slices("    ```\n\n\nz").map(\.text) == ["    ```", "z"])
    }

    @Test(arguments: [
        "[a]: b", "[a]:\n  b", "[a]: b\n[c]: d", "[a]: b 'c'", "[a]: b\n\"c\nd\"", "[a]: <b c> (d)", "[\\]a\nb]: c(d)",
    ])
    func definitionsAboveTextAreTheirOwnBlock(definitions: String) {
        #expect(slices(definitions + "\ntext") == [
            Slice(.linkDefinitions, definitions),
            Slice(.paragraph, "text"),
        ])
        #expect(slices(definitions + "\ntext\n---") == [
            Slice(.linkDefinitions, definitions),
            Slice(.heading(2), "text\n---"),
        ])
    }

    @Test func textThatLooksLikeATitleStaysText() {
        #expect(slices("[a]: b\n\"c\" d") == [Slice(.linkDefinitions, "[a]: b"), Slice(.paragraph, "\"c\" d")])
    }

    @Test(arguments: ["[a]: b c", "[a] : b", "[a](b)\n[c]: d", "[]: a", "[a]: <b\nc>"])
    func textThatLooksLikeADefinitionStaysText(source: String) {
        #expect(slices(source) == [Slice(.paragraph, source)])
    }

    @Test func underlineIsNotADestination() {
        #expect(slices("[a]:\n---\nb") == [Slice(.heading(2), "[a]:\n---"), Slice(.paragraph, "b")])
    }

    @Test func definitionsInContainers() {
        #expect(slices("- [a]: b\n  c\n\n  [d]: e\n- > [f]: g\n  > h") == [
            Slice(.linkDefinitions, [.bullet(first: true)], "- [a]: b"),
            Slice(.paragraph, [.bullet(first: false)], "  c"),
            Slice(.linkDefinitions, [.bullet(first: false)], "  [d]: e"),
            Slice(.linkDefinitions, [.bullet(first: true), .quote], "- > [f]: g"),
            Slice(.paragraph, [.bullet(first: false), .quote], "  > h"),
        ])
    }

    @Test func lazyContinuationBelongsToItsParagraph() {
        #expect(slices("> a\nb\n- c\nd") == [
            Slice(.paragraph, [.quote], "> a\nb"),
            Slice(.paragraph, [.bullet(first: true)], "- c\nd"),
        ])
    }

    @Test func strayCarriageReturnEndsALine() {
        #expect(slices("# a\rb\n\n> c\r>\r> d") == [
            Slice(.heading(1), "# a"),
            Slice(.paragraph, "b"),
            Slice(.paragraph, [.quote], "> c"),
            Slice(.paragraph, [.quote], ">"),
            Slice(.paragraph, [.quote], "> d"),
        ])
    }

    @Test(arguments: ["\r", "\r\n", "a\r", "\ra", "a\r\n\r\nb", "\0", "a\0\n\nb", "\u{FEFF}", "\u{FEFF}# a\n\nb"])
    func controlCharactersKeepCoverage(source: String) {
        #expect(coverageProblem(source) == nil)
    }
}

@Suite struct LineIndexTests {
    @Test func convertsLinesAndColumns() {
        let index = LineIndex("aé😀b\n\ncd\re")
        #expect(index.count == 4)
        #expect((0..<4).map(index.range(ofLine:)) == [0..<5, 6..<6, 7..<9, 10..<11])
        #expect([1, 2, 4, 8, 9].map { index.offset(line: 1, column: $0) } == [0, 1, 2, 4, 5])
        #expect(index.offset(line: 3, column: 2) == 8)
        #expect(index.offset(line: 4, column: 1) == 10)
    }

    @Test func clampsColumnsToTheLine() {
        #expect(LineIndex("ab\nc").offset(line: 1, column: 99) == 2)
    }

    @Test(arguments: [("", 0), ("a", 1), ("a\n", 1), ("a\n\n", 2), ("\r\n", 1)])
    func countsLinesAsCmarkDoes(source: String, count: Int) {
        #expect(LineIndex(source).count == count)
    }
}

@Suite struct BlockParserPropertyTests {
    @Test(arguments: Fixture.names)
    func fixtureIsCovered(name: String) throws {
        #expect(coverageProblem(try Fixture.text(name)) == nil)
    }

    @Test(arguments: Fixture.names)
    func fixtureMatchesTheLeaves(name: String) throws {
        #expect(leafProblem(try Fixture.text(name)) == nil)
    }

    @Test(arguments: Fixture.names)
    func topLevelBlockParsesTheSameAlone(name: String) throws {
        let selfContained = slices(try Fixture.text(name)).filter { slice in
            switch slice.kind {
            case .heading, .code, .table, .html, .rule: slice.containers.isEmpty
            default: false
            }
        }
        #expect(!selfContained.isEmpty)
        for slice in selfContained {
            #expect(slices(slice.text) == [slice])
        }
    }

    @Test(arguments: 0..<10)
    func mutatedFixturesAreCoveredAndMatchTheLeaves(batch: UInt64) async throws {
        let texts = try Fixture.names.map(Fixture.text)
        for seed in (batch * 50)..<(batch * 50 + 50) {
            var random = SeededGenerator(seed: seed)
            let source = excerpt(of: texts[Int(seed) % texts.count], using: &random)
            let mutated = mutate(source, using: &random)
            let problem = coverageProblem(mutated) ?? leafProblem(mutated)
            #expect(problem == nil, "seed \(seed): \(mutated.debugDescription)")
        }
    }

    @Test(arguments: [
        (">", 79_000), ("*a ", 79_000), ("*a **a ", 26_000), ("![", 79_000), ("[", 79_000), ("^[", 79_000),
        ("- ", 79_000), ("> - ", 79_000), ("~a ~~a ", 26_000), ("(", 79_000),
    ])
    func deepNestingDoesNotCrash(opener: String, count: Int) {
        #expect(coverageProblem(String(repeating: opener, count: count) + "x") == nil)
    }

    @Test(arguments: [("*a ", " a*", 39_000), ("**a ", " a**", 19_000), ("![", "](b)", 79_000), ("^[", "](b)", 79_000)])
    func deepBalancedNestingDoesNotCrash(opener: String, closer: String, count: Int) {
        let source = String(repeating: opener, count: count) + "x" + String(repeating: closer, count: count)
        #expect(coverageProblem(source) == nil)
    }

    @Test(arguments: [">", "*", "**a ", "![", "> a\n> "])
    func nestingPastTheLimitKeepsTheRestOfTheDocument(opener: String) {
        let source = "---\na: b\n---\n" + String(repeating: opener, count: 300_000) + "x\n\n# y\nz\n"
        let kinds = BlockParser.parse(source).map(\.kind)
        #expect(coverageProblem(source) == nil)
        #expect(kinds.first == .frontMatter)
        #expect(kinds.dropFirst().dropLast(2).allSatisfy { $0 == .paragraph })
        #expect(kinds.suffix(2) == [.heading(1), .paragraph])
    }

    @Test(arguments: [("[a](b) [c] ", "](d)"), ("*a ", " a*"), ("![a ", "](b)")])
    func balancedNestingPastTheLimitDoesNotCrash(opener: String, closer: String) {
        let source = String(repeating: opener, count: 150_000) + "x" + String(repeating: closer, count: 150_000) + "\n\n# y"
        #expect(coverageProblem(source) == nil)
        #expect(BlockParser.parse(source).map(\.kind) == [.paragraph, .heading(1)])
    }

    @Test(arguments: [
        ("```json\n", "\"user_id\": [1, 2],\n", 40_500, "```", Block.Kind.code(language: "json")),
        ("```html\n", "<li><a href=\"x\">y</a></li>\n", 20_100, "```", .code(language: "html")),
        ("```c_d\n", "*a **b _c\n", 100_000, "```", .code(language: "c_d")),
        ("| a | b |\n|---|---|\n", "| [x_y](http://a.b/c_d) | `foo_bar` |\n", 20_100, "", .table),
        ("| a | b |\n|---|---|\n", "| **a** [b](c) | _d_ |\n", 100_000, "", .table),
        ("a\n", "*b* _c_ [d](e)\n", 100_000, "", .paragraph),
        ("<div>\n", "*b* _c_ [d](e)\n", 100_000, "", .html),
    ])
    func largeBlockKeepsTheDocumentStructure(opener: String, line: String, count: Int, closer: String, kind: Block.Kind) {
        let large = opener + String(repeating: line, count: count) + closer
        let expected = [
            Slice(.heading(1), "# Title"),
            Slice(kind, large.trimmingCharacters(in: .newlines)),
            Slice(.heading(2), "## After"),
            Slice(.paragraph, [.task(done: false, first: true)], "- [ ] todo"),
        ]
        #expect(slices("# Title\n\n\(large)\n\n## After\n\n- [ ] todo") == expected)
    }

    @Test(arguments: [
        ("> a\n>\n", 80_200, [Block.Container.quote]),
        ("> **a**\n>\n", 80_200, [.quote]),
        ("- **a** [b](c) _d\n", 100_000, [.bullet(first: true)]),
        ("- [x] *a* _b_ [c](d)\n", 100_000, [.task(done: true, first: true)]),
    ])
    func largeContainerKeepsTheDocumentStructure(lines: String, blockCount: Int, containers: [Block.Container]) {
        let large = String(repeating: lines, count: lines.hasPrefix(">") ? blockCount / 2 : blockCount)
        let blocks = slices("# Title\n\n\(large)\n## After\n\n- [ ] todo")
        #expect(blocks.count == blockCount + 3)
        #expect(blocks.first == Slice(.heading(1), "# Title"))
        #expect(blocks.dropFirst().dropLast(2).allSatisfy { $0.kind == .paragraph && $0.containers == containers })
        #expect(blocks.suffix(2) == [
            Slice(.heading(2), "## After"),
            Slice(.paragraph, [.task(done: false, first: true)], "- [ ] todo"),
        ])
    }

    @Test func manyDelimitersInSeparateParagraphsAreParsed() {
        let source = String(repeating: "**a** [b](c)\n\n", count: 60_000) + "# d"
        #expect(BlockParser.parse(source).last?.kind == .heading(1))
    }

    @Test func deepIndentedListDoesNotCrash() {
        let source = (0..<1_000).map { String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n")
        #expect(coverageProblem(source) == nil)
    }
}

private func depth(of markup: any Markup) -> Int {
    1 + (markup.children.map { depth(of: $0) }.max() ?? 0)
}

private let depthOfALinkInATable = 7

private func inlineDepth(of markup: any Markup) -> Int {
    if markup is Paragraph || markup is Heading || markup is Table.Cell { return depth(of: markup) - 1 }
    return markup.children.map { inlineDepth(of: $0) }.max() ?? 0
}

private func nestingSoup(using random: inout SeededGenerator) -> String {
    let fragments = [
        "*", "**", "***", "_", "__", "~", "~~", "~~~", "[", "![", "^[", "]", "](a)", "][b]", "](", ")", "`", "\\", "<", ">",
        "> ", "- ", "1. ", "\t", " ", " ", "    ", "a", "a", "é", "1", "\n", "\n", "\n\n", "|", "|---|\n", "#", "[b]: c\n", ":", "!", "\0",
    ]
    let count = Int.random(in: 1...60, using: &random)
    return "[b]: c\n\n" + (0..<count).map { _ in fragments.randomElement(using: &random)! }.joined()
}

@Suite struct DocumentParsingTests {
    @Test func runsTheClosureOnTheDocument() {
        #expect(withDocument(parsing: "# a\n\nb") { $0.childCount } == 2)
    }

    @Test func returnsNilForTextThatIsTooDeep() {
        #expect(withDocument(parsing: String(repeating: ">", count: 100_000)) { $0.childCount } == nil)
        #expect(withDocument(parsing: String(repeating: "*a ", count: 100_000)) { $0.childCount } == nil)
    }

    @Test func leavesRoomForARecursiveClosure() {
        let text = String(repeating: ">", count: 75_000) + "x"
        #expect(withDocument(parsing: text) { depth(of: $0) } == 75_003)
    }

    @Test(arguments: 0..<10)
    func nestingIsNeverUnderestimated(batch: UInt64) throws {
        for seed in (batch * 200)..<(batch * 200 + 200) {
            var random = SeededGenerator(seed: seed)
            let text = nestingSoup(using: &random)
            let actual = try #require(withDocument(parsing: text) { depth(of: $0) })
            #expect(actual <= Nesting(text).depth + depthOfALinkInATable, "seed \(seed): \(text.debugDescription)")
        }
    }

    @Test(arguments: 0..<10)
    func flattenedTextHasNoInlineNesting(batch: UInt64) throws {
        for seed in (batch * 200)..<(batch * 200 + 200) {
            var random = SeededGenerator(seed: seed)
            let text = nestingSoup(using: &random)
            let flattened = Nesting(text).flattened(inlineLimit: 0)
            let actual = try #require(withDocument(parsing: flattened) { inlineDepth(of: $0) })
            #expect(actual <= 3, "seed \(seed): \(text.debugDescription)")
        }
    }

    @Test func flattenedTextKeepsEscapesAndIntrawordUnderscores() {
        let flattened = Nesting("\\*a \\\\*b a_b _c_ [d](e) [f]: g\n***\n~~~ x").flattened(inlineLimit: 0)
        #expect(flattened == "\\*a \\\\\\*b a_b \\_c_ [d\\](e) [f]: g\n***\n~~~ x")
    }

    @Test func flattenedTextKeepsStretchesUnderTheLimit() {
        #expect(Nesting("*a* *b*\n\n*c*").flattened(inlineLimit: 1) == "\\*a* \\*b*\n\n*c*")
        #expect(Nesting(">>>a\n>b").flattened(containerLimit: 2) == "\\>>>a\n>b")
    }
}
