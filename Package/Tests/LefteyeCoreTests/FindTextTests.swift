import Foundation
import Testing

@testable import LefteyeCore

@MainActor @Suite struct FindTextTests {
    private func ranges(of query: String, in text: String, wholeWord: Bool = false, isPattern: Bool = false) -> [Range<Int>] {
        let escaped = isPattern ? query : NSRegularExpression.escapedPattern(for: query)
        let pattern = wholeWord ? "(?<![\\p{L}\\p{N}_])\(escaped)(?![\\p{L}\\p{N}_])" : escaped
        let expression = try! NSRegularExpression(pattern: pattern)
        let string = text as NSString
        return expression.matches(in: text, range: NSRange(location: 0, length: string.length)).map {
            $0.range.location..<NSMaxRange($0.range)
        }
    }

    private func wordExpression(_ word: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_])\(NSRegularExpression.escapedPattern(for: word))(?![\\p{L}\\p{N}_])")
    }

    private func replacingAll(_ query: String, with replacement: String, in model: PageModel, wholeWord: Bool = false) -> String {
        let find = model.findText(.display)
        let found = ranges(of: query, in: find.string, wholeWord: wholeWord)
        let matches = found.compactMap(find.match)
        let texts = Array(repeating: replacement, count: matches.count)
        let plan = model.replacements(of: matches, with: texts)
        model.perform(plan, of: matches, with: texts) { _ = model.apply($0, cursor: nil) }
        return model.source
    }

    private func matched(_ find: FindText, _ range: Range<Int>?) throws -> FindMatch {
        let range = try #require(range)
        return try #require(find.match(range))
    }

    private func source(_ model: PageModel, _ range: Range<Int>) -> String {
        String(decoding: Array(model.source.utf16)[range], as: UTF16.self)
    }

    @Test func boldTextIsFoundAsDisplayed() throws {
        let model = PageModel(source: "a **bold** b")
        let find = model.findText(.display)
        #expect(find.string == "a bold b")
        let match = try #require(find.match(2..<6))
        #expect(match.display == 2..<6)
        #expect(match.source == 4..<8)
    }

    @Test func markdownSymbolsAreFoundOnlyInTheSource() throws {
        let model = PageModel(source: "intro\n\na **bold** b")
        #expect(ranges(of: "**", in: model.findText(.display).string).isEmpty)
        let find = model.findText(.source)
        let found = ranges(of: "**", in: find.string)
        #expect(found.count == 2)
        let match = try #require(find.match(found[0]))
        #expect(match.display == nil)
        #expect(match.block == 1)
        #expect(match.source == 9..<11)
    }

    @Test func tableCellsAreFoundInTheTableSource() throws {
        let text = "x\n\n| name | size |\n|---|---|\n| moon | 3 |\n"
        let model = PageModel(source: text)
        let find = model.findText(.display)
        let found = ranges(of: "moon", in: find.string)
        #expect(found.count == 1)
        let match = try #require(find.match(found[0]))
        #expect(match.block == 1)
        #expect(match.display == nil)
        #expect(source(model, match.source) == "moon")
        #expect(match.source.lowerBound == (text as NSString).range(of: "moon").location)
    }

    @Test func frontMatterIsFoundWithoutItsFences() throws {
        let text = "---\ntitle: Moon\n---\n\ntext"
        let model = PageModel(source: text)
        let find = model.findText(.display)
        #expect(find.texts.first == "title: Moon")
        let match = try matched(find, ranges(of: "Moon", in: find.string).first)
        #expect(match.source == 11..<15)
        #expect(match.display == nil)
    }

    @Test func imageAltTextIsFound() throws {
        let text = "![a moon](m.png)\n\nsee ![the sun](s.png) here"
        let model = PageModel(source: text)
        let find = model.findText(.display)
        #expect(find.string == "a moon\nsee the sun here")
        for (query, expected) in [("moon", "moon"), ("sun", "sun")] {
            let match = try matched(find, ranges(of: query, in: find.string).first)
            #expect(source(model, match.source) == expected)
            #expect(match.source.lowerBound == (text as NSString).range(of: expected).location)
            #expect(match.display == nil)
        }
        let here = try matched(find, ranges(of: "here", in: find.string).first)
        #expect(source(model, here.source) == "here")
        #expect(here.display != nil)
    }

    @Test func anActiveBlockIsSearchedAsItReads() throws {
        let model = PageModel(source: "first\n\na **bold** [link](u) b")
        let before = model.findText(.display)
        _ = model.activate(at: 10)
        #expect(model.blocks[1].text.contains("**"))
        let after = model.findText(.display)
        #expect(after.string == before.string)
        let match = try matched(after, ranges(of: "bold", in: after.string).first)
        #expect(match.source == 11..<15)
    }

    @Test func replacingPartOfAnElementKeepsItsSymbols() {
        #expect(replacingAll("bold", with: "big", in: PageModel(source: "a **bold text** b")) == "a **big text** b")
        #expect(replacingAll("link", with: "page", in: PageModel(source: "see [my link](link.md)")) == "see [my page](link.md)")
        #expect(replacingAll("code", with: "x", in: PageModel(source: "a `code y` b")) == "a `x y` b")
        #expect(replacingAll("a & b", with: "c", in: PageModel(source: "**a &amp; b d**")) == "**c d**")
    }

    @Test(arguments: [
        ("a **bold** b", "bold", "big", "a **big** b"),
        ("a __bold__ b", "bold", "big", "a __big__ b"),
        ("see [link](url) now", "link", "page", "see [page](url) now"),
        ("a `x` b", "x", "y", "a `y` b"),
        ("a ***both*** b", "both", "it", "a ***it*** b"),
        ("a *em* b", "em", "it", "a *it* b"),
        ("a ~~gone~~ b", "gone", "back", "a ~~back~~ b"),
        ("a **x *both* y** b", "both", "it", "a **x *it* y** b"),
        ("a ~~**both**~~ b", "both", "it", "a ~~**it**~~ b"),
        ("**a &amp; b**", "a & b", "c", "**c**"),
        ("> a **bold** b", "bold", "big", "> a **big** b"),
        ("- [link](url)", "link", "page", "- [page](url)"),
        ("a **bold** b", "bold", "", "a  b"),
        ("see [link](url) now", "link", "", "see  now"),
        ("a ***both*** b", "both", "", "a  b"),
        ("a **bold** b", "a bold", "Q", "Q b"),
        ("a **bold** b", "bold b", "Q", "a Q"),
    ])
    func replacingTheWholeTextOfAnElementKeepsItUnlessTheReplacementIsEmpty(source: String, query: String, replacement: String, expected: String) {
        let model = PageModel(source: source)
        let find = model.findText(.display)
        let matches = ranges(of: query, in: find.string).compactMap(find.match)
        #expect(matches.count == 1)
        let plan = model.replacements(of: matches, with: [replacement])
        #expect(plan.later.isEmpty)
        let inverse = model.apply(plan.edits, cursor: nil).inverse
        #expect(model.source == expected)
        _ = model.apply(inverse, cursor: nil)
        #expect(model.source.utf8.elementsEqual(source.utf8))
        let single = PageModel(source: source)
        _ = single.apply(single.edits(replacing: matches[0], with: replacement), cursor: nil)
        #expect(single.source == expected)
    }

    @Test func anActiveBlockKeepsTheElementAroundTheReplacement() throws {
        let model = PageModel(source: "intro\n\na **bold** b")
        _ = model.activate(at: 9)
        #expect(model.activeIndex == 1)
        let find = model.findText(.display)
        let match = try matched(find, ranges(of: "bold", in: find.string).first)
        _ = model.apply(model.replacements(of: [match], with: ["big"]).edits, cursor: nil)
        #expect(model.source == "intro\n\na **big** b")
    }

    @Test(arguments: [
        ("**TODO**\n\nnext", "TODO", "", "\n\nnext"),
        ("- **TODO** buy milk", "TODO", "", "-  buy milk"),
        ("x `TODO` y", "TODO", "", "x  y"),
        ("x ~~gone~~ y", "gone", "", "x  y"),
        ("see [link](u.md) now", "link", "", "see  now"),
        ("x ***em*** y", "em", "", "x  y"),
        ("x **a *b* c** y", "b", "", "x **a  c** y"),
        ("x **big cat** z", "x big", "the", "the **cat** z"),
        ("x **big cat** z", "cat z", "", "x **big** "),
        ("x **big cat** z", "cat", "", "x **big**  z"),
        ("x **big cat** z", "big", "", "x  **cat** z"),
        ("a __bold__ text", " b", "Q", "aQ**old** text"),
        ("a __bold__ text", "d t", "Q", "a **bolQ**ext"),
        ("> one **two\n> three** four", "e two", "Q", "> onQ\n> **three** four"),
        ("x ~~big cat~~ z", "x big", "the", "the ~~cat~~ z"),
        ("x [big cat](u.md) z", "x big", "the", "the[ cat](u.md) z"),
        ("x `big cat` z", "x big", "the", "the` cat` z"),
        ("x ***big cat*** z", "big", "", "x  ***cat*** z"),
        ("x **big *cat dog*** z", "cat dog", "", "x **big**  z"),
        ("x **big *cat* dog** z", "big cat", "", "x  **dog** z"),
        ("x **big *cat* dog** z", "x big c", "the", "the***at* dog** z"),
        ("- **big cat** x", "big", "", "-  **cat** x"),
    ])
    func replacingKeepsTheMarkdownValid(source: String, query: String, replacement: String, expected: String) {
        let model = PageModel(source: source)
        let display = model.findText(.display).string
        #expect(replacingAll(query, with: replacement, in: model) == expected)
        let shown = model.findText(.display).string.filter { !$0.isWhitespace }
        #expect(shown == display.replacingOccurrences(of: query, with: replacement).filter { !$0.isWhitespace })
        #expect(!model.blocks.contains { $0.block.kind == .rule })
        #expect(model.blocks.allSatisfy { $0.map.elements.isEmpty || !$0.text.contains("*") && !$0.text.contains("~") })
    }

    @Test func aMatchAcrossBlocksIsReplacedWhole() throws {
        let model = PageModel(source: "alpha beta\n\ngamma delta\n\nend")
        let find = model.findText(.display)
        let match = try matched(find, ranges(of: "beta\ngamma", in: find.string).first)
        #expect(match.block == 0)
        #expect(match.endBlock == 1)
        #expect(!match.isInOneBlock)
        #expect(source(model, match.source) == "beta\n\ngamma")
        #expect(replacingAll("beta\ngamma", with: "X", in: model) == "alpha X delta\n\nend")
        #expect(replacingAll("o\nb", with: "X", in: PageModel(source: "foo\n\nbar")) == "foXar")
        #expect(replacingAll("\n", with: "", in: PageModel(source: "foo\n\nbar\n\nbaz")) == "foobarbaz")
        #expect(replacingAll("a b\nc d", with: "Q", in: PageModel(source: "x a **b**\n\n**c** d y")) == "x Q y")
        let table = PageModel(source: "intro end\n\n| a | b |\n|---|---|\n| 1 | 2 |")
        let tableFind = table.findText(.display)
        let intoTable = try matched(tableFind, ranges(of: "end\n| a", in: tableFind.string).first)
        #expect(intoTable.block == 0)
        #expect(intoTable.endBlock == 1)
        #expect(!intoTable.end.isDisplayed)
        #expect(source(table, intoTable.source) == "end\n\n| a")
    }

    @Test func overlappingEditsAreAppliedOneAtATimeFromTheEnd() throws {
        let model = PageModel(source: "x **ab ab** y\n\nkeep **this**")
        let find = model.findText(.display)
        let matches = ranges(of: "ab", in: find.string).compactMap(find.match)
        let plan = model.replacements(of: matches, with: ["", ""])
        #expect(plan.later == [1, 0])
        #expect(plan.edits.isEmpty)
        #expect(replacingAll("ab", with: "", in: model) == "x   y\n\nkeep **this**")
        let other = PageModel(source: "x **a a a** y")
        #expect(replacingAll("a", with: "", in: other) == "x    y")
    }

    @Test func replacingAcrossAnElementEdgeKeepsTheSymbols() {
        #expect(replacingAll("old te", with: "X", in: PageModel(source: "a **bold** text")) == "a **bX**xt")
    }

    @Test func replacingTableFrontMatterAndAltTextEditsTheSource() {
        let text = "---\ntitle: moon\n---\n\n| moon | b |\n|---|---|\n| 1 | 2 |\n\n![moon](moon.png)\n"
        #expect(replacingAll("moon", with: "sun", in: PageModel(source: text))
            == "---\ntitle: sun\n---\n\n| sun | b |\n|---|---|\n| 1 | 2 |\n\n![sun](moon.png)\n")
    }

    @Test func replaceAllLeavesOtherLinesByteForByte() {
        let text = "keep  *this*  \n\n- one cat\n- two\t**x**\n\n> cat *a cat*\n\n|a|b|\n|-|-|\n|cat|  d  |\n"
        let result = replacingAll("cat", with: "dog", in: PageModel(source: text))
        let before = text.split(separator: "\n", omittingEmptySubsequences: false)
        let after = result.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(after.count == before.count)
        for (old, new) in zip(before, after) {
            #expect(new == (old.contains("cat") ? Substring(old.replacingOccurrences(of: "cat", with: "dog")) : old))
        }
    }

    @Test func rightToLeftEmojiAndCombiningMarksMapExactly() throws {
        let text = "שלום **עולם טוב** 😀 x\n\n**cafe\u{301} au lait** 👩‍👩‍👧 done"
        let model = PageModel(source: text)
        let find = model.findText(.display)
        for query in ["עולם", "😀", "cafe\u{301}", "👩‍👩‍👧", "done"] {
            let found = ranges(of: query, in: find.string)
            #expect(found.count == 1, "\(query)")
            let match = try matched(find, found.first)
            #expect(source(model, match.source) == query)
        }
        #expect(replacingAll("עולם", with: "ארץ", in: PageModel(source: text)).hasPrefix("שלום **ארץ טוב** 😀"))
        #expect(replacingAll("cafe\u{301}", with: "tea", in: PageModel(source: text)).contains("**tea au lait** 👩‍👩‍👧"))
    }

    @Test func offsetsRoundTripThroughTheFindText() throws {
        let model = PageModel(source: "a **bold** ![alt](x.png) b\n\n| t |\n|---|\n| u |")
        let find = model.findText(.display)
        for query in ["bold", "alt", "b", "u"] {
            let range = try #require(ranges(of: query, in: find.string).last)
            let match = try #require(find.match(range))
            #expect(find.offset(inBlock: match.block, source: match.source.lowerBound) == range.lowerBound, "\(query)")
            if let display = match.display {
                #expect(find.offset(inBlock: match.block, display: display.lowerBound) == range.lowerBound)
            }
        }
    }

    @Test(arguments: Fixture.names) func replaceAllMatchesReplacingTheSourceForPlainWords(name: String) throws {
        let text = try Fixture.text(name)
        let display = PageModel(source: text).findText(.display).string
        var counts: [String: Int] = [:]
        for word in ranges(of: "[A-Za-z]{4,}", in: text, isPattern: true).map({ (text as NSString).substring(with: NSRange($0)) }) { counts[word, default: 0] += 1 }
        let words = counts.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(50).map(\.key)
        var compared = 0
        for word in words {
            let inSource = ranges(of: word, in: text, wholeWord: true)
            guard inSource.count == ranges(of: word, in: display, wholeWord: true).count else { continue }
            let replacement = "Zq\(word.count)"
            let model = PageModel(source: text)
            let replaced = replacingAll(word, with: replacement, in: model, wholeWord: true)
            let expectedDisplay = (display as NSString).mutableCopy() as! NSMutableString
            wordExpression(word).replaceMatches(in: expectedDisplay, range: NSRange(location: 0, length: expectedDisplay.length), withTemplate: replacement)
            #expect(model.findText(.display).string == expectedDisplay as String, "\(name): \(word)")
            let before = text.split(separator: "\n", omittingEmptySubsequences: false)
            let after = replaced.split(separator: "\n", omittingEmptySubsequences: false)
            #expect(before.count == after.count, "\(name): \(word)")
            for (old, new) in zip(before, after) where ranges(of: word, in: String(old), wholeWord: true).isEmpty {
                #expect(old == new, "\(name): \(word)")
            }
            compared += 1
        }
        #expect(compared >= 20, "\(name) compared \(compared) words")
    }
}
