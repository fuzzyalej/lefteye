import Foundation
import Testing

@testable import LefteyeCore

typealias EditCommand = @Sendable (String, Range<Int>) -> (edit: SourceEdit, selection: Range<Int>)?

enum Marked {
    static func parse(_ text: String) -> (source: String, selection: Range<Int>) {
        var source = ""
        var bars: [Int] = []
        for character in text {
            if character == "¦" { bars.append(source.utf16.count) } else { source.append(character) }
        }
        precondition(bars.count == 1 || bars.count == 2, "mark the caret or the selection with ¦")
        return (source, bars[0]..<(bars.last ?? bars[0]))
    }

    static func show(_ source: String, _ selection: Range<Int>) -> String {
        var units = Array(source.utf16)
        let bar = Array("¦".utf16)
        units.insert(contentsOf: bar, at: selection.upperBound)
        if !selection.isEmpty { units.insert(contentsOf: bar, at: selection.lowerBound) }
        return String(decoding: units, as: UTF16.self)
    }

    static func run(_ command: EditCommand, _ text: String) -> String? {
        let (source, selection) = parse(text)
        guard let result = command(source, selection) else { return nil }
        let edited = applying([result.edit], to: Array(source.utf16))
        return show(String(decoding: edited, as: UTF16.self), result.selection)
    }
}

enum Commands {
    static let newline: EditCommand = { EditCommands.newline(source: $0, selection: $1) }
    static let lineBreak: EditCommand = { EditCommands.lineBreak(source: $0, selection: $1) }
    static let deleteBackward: EditCommand = { EditCommands.deleteBackward(source: $0, selection: $1) }
    static let toggleTask: EditCommand = { EditCommands.toggleTask(source: $0, selection: $1) }
    static let toggleStrong: EditCommand = { EditCommands.toggleStrong(source: $0, selection: $1) }
    static let toggleEmphasis: EditCommand = { EditCommands.toggleEmphasis(source: $0, selection: $1) }
    static let insertLink: EditCommand = { EditCommands.insertLink(source: $0, selection: $1) }
    static let indent: EditCommand = { EditCommands.indent(source: $0, selection: $1) }
    static let outdent: EditCommand = { EditCommands.outdent(source: $0, selection: $1) }

    static let all: [(name: String, command: EditCommand)] = [
        ("newline", newline), ("lineBreak", lineBreak), ("deleteBackward", deleteBackward), ("toggleTask", toggleTask),
        ("toggleStrong", toggleStrong), ("toggleEmphasis", toggleEmphasis), ("insertLink", insertLink), ("indent", indent),
        ("outdent", outdent),
    ]
}

struct EditCommandsBriefTests {
    @Test(arguments: [
        ("a¦b", "a\n\n¦b"),
        ("- a¦", "- a\n- ¦"),
        ("2. a¦", "2. a\n3. ¦"),
        ("- [x] a¦", "- [x] a\n- [ ] ¦"),
        ("- a\n- ¦", "- a\n\n¦"),
        ("> a¦", "> a\n> ¦"),
        ("```\na¦\n```", "```\na\n¦\n```"),
    ])
    func newline(input: String, expected: String) {
        #expect(Marked.run(Commands.newline, input) == expected)
    }

    @Test func toggleTaskChecksAndUnchecks() {
        #expect(Marked.run(Commands.toggleTask, "- [ ] a¦") == "- [x] a¦")
        #expect(Marked.run(Commands.toggleTask, "- [x] a¦") == "- [ ] a¦")
    }

    @Test func toggleStrongWrapsAndUnwraps() {
        #expect(Marked.run(Commands.toggleStrong, "¦a¦") == "**¦a¦**")
        #expect(Marked.run(Commands.toggleStrong, "**¦a¦**") == "¦a¦")
    }

    @Test func toggleEmphasisWrapsAndUnwraps() {
        #expect(Marked.run(Commands.toggleEmphasis, "¦a¦") == "*¦a¦*")
        #expect(Marked.run(Commands.toggleEmphasis, "*¦a¦*") == "¦a¦")
    }

    @Test func insertLinkPutsTheCaretInTheDestination() {
        #expect(Marked.run(Commands.insertLink, "¦a¦") == "[a](¦)")
    }

    @Test func indentAndOutdentReverseEachOther() {
        #expect(Marked.run(Commands.indent, "- a\n- ¦b") == "- a\n  - ¦b")
        #expect(Marked.run(Commands.outdent, "- a\n  - ¦b") == "- a\n- ¦b")
    }
}

struct NewlineTests {
    @Test(arguments: [
        ("- a¦b", "- a\n- ¦b"),
        ("* a¦", "* a\n* ¦"),
        ("+   a¦", "+   a\n+   ¦"),
        ("1) a¦", "1) a\n2) ¦"),
        ("9. a¦", "9. a\n10. ¦"),
        ("- [X] a¦", "- [X] a\n- [ ] ¦"),
        ("- [ ] a¦", "- [ ] a\n- [ ] ¦"),
        ("  - a¦", "  - a\n  - ¦"),
        ("> - a¦", "> - a\n> - ¦"),
        ("- ¦a", "- \n- ¦a"),
        ("- a¦b¦c", "- a\n- ¦c"),
        ("> a¦b", "> a\n> ¦b"),
        ("> > a¦", "> > a\n> > ¦"),
        ("# a¦", "# a\n\n¦"),
        ("a\n\n¦\n\nb", "a\n\n\n¦\n\nb"),
        ("  more¦", "  more\n\n  ¦"),
        ("| a | b |¦", "| a | b |\n\n¦"),
    ])
    func continuesTheBlock(input: String, expected: String) {
        #expect(Marked.run(Commands.newline, input) == expected)
    }

    @Test(arguments: [
        ("- a\n- ¦", "- a\n\n¦"),
        ("- [ ] a\n- [ ] ¦", "- [ ] a\n\n¦"),
        ("1. a\n2. ¦", "1. a\n\n¦"),
        ("- a\n-¦", "- a\n\n¦"),
        ("> - a\n> - ¦", "> - a\n>\n> ¦"),
        ("- a\n  - b\n  - ¦", "- a\n  - b\n- ¦"),
        ("1. a\n   1. b\n   2. ¦", "1. a\n   1. b\n2. ¦"),
    ])
    func emptyItemEndsTheList(input: String, expected: String) {
        #expect(Marked.run(Commands.newline, input) == expected)
    }

    @Test(arguments: [
        ("> a\n> ¦", "> a\n\n¦"),
        ("> a\n>¦", "> a\n\n¦"),
        ("> > a\n> > ¦", "> > a\n>\n> ¦"),
    ])
    func emptyQuoteLineEndsTheQuote(input: String, expected: String) {
        #expect(Marked.run(Commands.newline, input) == expected)
    }

    @Test(arguments: [
        ("```swift¦\n```", "```swift\n¦\n```"),
        ("~~~\n- a¦\n~~~", "~~~\n- a\n¦\n~~~"),
        ("> ```\n> a¦\n> ```", "> ```\n> a\n> ¦\n> ```"),
        ("- ```\n  a¦\n  ```", "- ```\n  a\n  ¦\n  ```"),
        ("```\n    a¦\n```", "```\n    a\n    ¦\n```"),
        ("---\ntitle: x¦\n---\n\nbody", "---\ntitle: x\n¦\n---\n\nbody"),
        ("```\na\n```¦", "```\na\n```\n¦"),
        ("````\n```\n- a¦\n````", "````\n```\n- a\n¦\n````"),
        ("```\n- ```\n- a¦", "```\n- ```\n- a\n¦"),
        ("> ```\n> - ```\n> - a¦", "> ```\n> - ```\n> - a\n> ¦"),
        ("    code¦", "    code\n    ¦"),
        ("```\na\n¦```", "```\na\n\n¦```"),
        ("<div>\nhtml¦\n</div>", "<div>\nhtml\n¦\n</div>"),
        ("```\n> a¦\n```", "```\n> a\n¦\n```"),
        ("```\n> > a¦", "```\n> > a\n¦"),
        ("> ```\n> > a¦\n> ```", "> ```\n> > a\n> ¦\n> ```"),
        ("    > a¦", "    > a\n    ¦"),
        ("<div>\n> a¦\n</div>", "<div>\n> a\n¦\n</div>"),
        ("- ```\n  > a¦\n  ```", "- ```\n  > a\n  ¦\n  ```"),
    ])
    func codeAndFrontMatterGetAPlainLine(input: String, expected: String) {
        #expect(Marked.run(Commands.newline, input) == expected)
    }

    @Test func aSelectionOverSeveralLinesIsLeftToTheEditor() {
        #expect(Marked.run(Commands.newline, "¦a\nb¦") == nil)
    }
}

struct LineBreakTests {
    @Test(arguments: [
        ("a¦b", "a\\\n¦b"),
        ("- a¦b", "- a\\\n  ¦b"),
        ("1. a¦", "1. a\\\n   ¦"),
        ("- [ ] a¦", "- [ ] a\\\n  ¦"),
        ("> a¦", "> a\\\n> ¦"),
        ("```\na¦\n```", "```\na\n¦\n```"),
        ("# a¦", "# a\n\n¦"),
    ])
    func insertsABackslashAndANewline(input: String, expected: String) {
        #expect(Marked.run(Commands.lineBreak, input) == expected)
    }
}

struct DeleteBackwardTests {
    @Test(arguments: [
        ("# ¦Title", "¦Title"),
        ("###   ¦Title", "¦Title"),
        ("# ¦", "¦"),
        ("> ## ¦a", "> ¦a"),
        ("Title\n¦\n# ¦Next", "Title\n\n¦Next"),
        ("¦Title\n=====\n\nbody", "¦Title\n\nbody"),
        ("intro\n\n¦Title\n---", "intro\n\n¦Title"),
    ])
    func removesTheHeadingMarker(input: String, expected: String) {
        let (source, selection) = Marked.parse(input)
        let caret = selection.upperBound
        #expect(Marked.run(Commands.deleteBackward, Marked.show(source, caret..<caret)) == expected)
    }

    @Test(arguments: [
        ("- ¦a", "¦a"),
        ("1. ¦a", "¦a"),
        ("- [ ] ¦a", "¦a"),
        ("- [x] ¦a", "¦a"),
        ("- x\n- ¦a", "- x\n\n¦a"),
        ("- x\n\n- ¦a", "- x\n\n¦a"),
        ("- x\n  - ¦a", "- x\n\n  ¦a"),
        ("> - x\n> - ¦a", "> - x\n>\n> ¦a"),
        ("- ¦a\n- y", "¦a\n\n- y"),
        ("- ¦a\n  more", "¦a\n  more"),
    ])
    func removesTheItemMarkerAndKeepsTheText(input: String, expected: String) {
        #expect(Marked.run(Commands.deleteBackward, input) == expected)
    }

    @Test(arguments: [
        ("- a\n- ¦", "- a¦"),
        ("- a\n- [ ] ¦", "- a¦"),
        ("- ¦\n- a", "¦- a"),
        ("- ¦", "¦"),
        ("- a\n  - ¦\n- b", "- a¦\n- b"),
    ])
    func removesAnEmptyItem(input: String, expected: String) {
        #expect(Marked.run(Commands.deleteBackward, input) == expected)
    }

    @Test(arguments: ["# T¦itle", "- a¦", "a¦", "¦- a", "-¦ a", "#¦ a", "¦# a", "> ¦a", "a\n¦b\n---"])
    func leavesOtherPositionsToTheEditor(input: String) {
        #expect(Marked.run(Commands.deleteBackward, input) == nil)
    }

    @Test func leavesSelectionsToTheEditor() {
        #expect(Marked.run(Commands.deleteBackward, "# ¦Ti¦tle") == nil)
    }
}

struct ToggleTaskTests {
    @Test(arguments: [
        ("- [X] a¦", "- [ ] a¦"),
        ("¦  - [ ] a", "¦  - [x] a"),
        ("> 1. [ ] a¦", "> 1. [x] a¦"),
        ("- a¦", "- [ ] a¦"),
        ("1. ¦a", "1. [ ] ¦a"),
        ("¦- [x] a\n- [ ] b¦", "¦- [x] a\n- [x] b¦"),
        ("¦- [x] a\n- [x] b¦", "¦- [ ] a\n- [ ] b¦"),
        ("¦- [x] a\ntext\n- b¦", "¦- [ ] a\ntext\n- b¦"),
        ("¦- a\n- b¦", "¦- [ ] a\n- [ ] b¦"),
    ])
    func togglesCheckboxes(input: String, expected: String) {
        #expect(Marked.run(Commands.toggleTask, input) == expected)
    }

    @Test(arguments: ["a¦", "# a¦", "```\n- [ ] a¦\n```", "---¦"])
    func ignoresLinesThatAreNotItems(input: String) {
        #expect(Marked.run(Commands.toggleTask, input) == nil)
    }
}

struct InlineMarkerTests {
    @Test(arguments: [
        ("he¦llo world", "**he¦llo** world"),
        ("**he¦llo** world", "he¦llo world"),
        ("hello¦ world", "**hello¦** world"),
        ("a ¦ b", "a **¦** b"),
        ("a **¦** b", "a ¦ b"),
        ("¦", "**¦**"),
        ("*¦a¦*", "***¦a¦***"),
        ("***¦a¦***", "*¦a¦*"),
        ("¦**a**¦", "¦a¦"),
        ("__¦a¦__", "¦a¦"),
        ("h¦ell¦o", "h**¦ell¦**o"),
        ("¦a\nb¦", "**¦a**\n**b¦**"),
        ("- ¦a\n- b¦", "- **¦a**\n- **b¦**"),
        ("¦**a**\n**b**¦", "¦a\nb¦"),
        ("don¦'t", "**don¦'t**"),
        ("¦ a ¦", " **¦a¦** "),
    ])
    func toggleStrong(input: String, expected: String) {
        #expect(Marked.run(Commands.toggleStrong, input) == expected)
    }

    @Test(arguments: [
        ("he¦llo", "*he¦llo*"),
        ("*he¦llo*", "he¦llo"),
        ("a ¦", "a *¦*"),
        ("a *¦*", "a ¦"),
        ("**¦a¦**", "***¦a¦***"),
        ("***¦a¦***", "**¦a¦**"),
        ("_¦a¦_", "¦a¦"),
        ("¦*a*¦", "¦a¦"),
    ])
    func toggleEmphasis(input: String, expected: String) {
        #expect(Marked.run(Commands.toggleEmphasis, input) == expected)
    }

    @Test(arguments: [
        ("he¦llo world", "[hello](¦) world"),
        ("a ¦", "a [¦]()"),
        ("¦", "[¦]()"),
        ("¦https://example.com¦", "[¦](https://example.com)"),
        ("¦mailto:a@b.c¦", "[¦](mailto:a@b.c)"),
        ("¦two words¦", "[two words](¦)"),
    ])
    func insertLink(input: String, expected: String) {
        #expect(Marked.run(Commands.insertLink, input) == expected)
    }

    @Test func linkAcrossLinesLinksEachLine() {
        #expect(Marked.run(Commands.insertLink, "¦a\nb¦") == "¦[a]()\n[b]()¦")
        #expect(Marked.run(Commands.insertLink, "¦[a]()\n[b]()¦") == "¦a\nb¦")
    }
}

struct TextOnlyFormattingTests {
    static let fixture = """
        ---
        title: x
        ---

        # Title #

        Setext
        ======

        para one
        para two

        ```swift
        let x
        - ```
        ```

            indented code

        | a | b \\| c |
        |---|:-:|
        | 1 | two |

        ---

        <div>
        html
        </div>

        [ref]: https://example.com
        ![picture](p.png)

        - item
        - [ ] task

        > quote
        """

    static func wrapped(_ open: String, _ close: String) -> String {
        let text = { (text: String) in open + text + close }
        return """
            ---
            title: x
            ---

            # \(text("Title")) #

            \(text("Setext"))
            ======

            \(text("para one"))
            \(text("para two"))

            ```swift
            let x
            - ```
            ```

                indented code

            | \(text("a")) | \(text("b \\| c")) |
            |---|:-:|
            | \(text("1")) | \(text("two")) |

            ---

            <div>
            html
            </div>

            [ref]: https://example.com
            ![picture](p.png)

            - \(text("item"))
            - [ ] \(text("task"))

            > \(text("quote"))
            """
    }

    static func selectingAll(_ command: EditCommand, _ source: String) -> String? {
        guard let result = command(source, 0..<source.utf16.count) else { return nil }
        return String(decoding: applying([result.edit], to: Array(source.utf16)), as: UTF16.self)
    }

    @Test(arguments: [
        ("toggleStrong", Commands.toggleStrong, "**", "**"),
        ("toggleEmphasis", Commands.toggleEmphasis, "*", "*"),
        ("insertLink", Commands.insertLink, "[", "]()"),
    ] as [(String, EditCommand, String, String)])
    func selectAllFormatsOnlyText(name: String, command: EditCommand, open: String, close: String) throws {
        let result = Self.selectingAll(command, Self.fixture)
        let formatted = try #require(result, "\(name)")
        #expect(formatted == Self.wrapped(open, close), "\(name)")
        #expect(Self.selectingAll(command, formatted) == Self.fixture, "\(name)")
    }

    @Test(arguments: [
        "```\nle¦t x\n```", "---\nti¦tle: x\n---\n\nbody", "| a |\n|-¦--|\n| 1 |", "Setext\n==¦=", "a\n\n--¦-",
        "    co¦de", "<div>\nht¦ml\n</div>", "[ref]: https://exa¦mple.com", "![pic¦ture](p.png)", "- [¦x] a", "#¦ a",
    ])
    func caretOutsideTextDoesNothing(input: String) {
        for (name, command) in [("strong", Commands.toggleStrong), ("emphasis", Commands.toggleEmphasis), ("link", Commands.insertLink)] {
            #expect(Marked.run(command, input) == nil, "\(name)")
        }
    }

    @Test(arguments: [
        ("| a | t¦wo |\n|---|---|", "| a | **t¦wo** |\n|---|---|"),
        ("# Ti¦tle #", "# **Ti¦tle** #"),
        ("# C¦#", "# **C¦**#"),
        ("Set¦ext\n===", "**Set¦ext**\n==="),
        ("> - [ ] ta¦sk", "> - [ ] **ta¦sk**"),
        ("- # Ti¦tle", "- # **Ti¦tle**"),
        ("¦> - # Title #¦", "> - # **¦Title¦** #"),
        ("¦| a | b |\n|---|---|¦", "| **¦a** | **b¦** |\n|---|---|"),
    ])
    func boldInTextAreas(input: String, expected: String) {
        #expect(Marked.run(Commands.toggleStrong, input) == expected)
    }

    @Test(arguments: [
        ("[a¦b](u)", nil),
        ("¦[ab](u)¦", nil),
        ("![a¦b]()", nil),
        ("[ab](¦)", "¦ab¦"),
        ("[¦]()", "¦"),
        ("¦[ab]()¦", "¦ab¦"),
        ("see ¦a\n[b](u)¦", "see [a](¦)\n[b](u)"),
    ] as [(String, String?)])
    func linkInsideALink(input: String, expected: String?) {
        #expect(Marked.run(Commands.insertLink, input) == expected)
    }

    @Test func formattingUndoRestoresTheExactBytes() throws {
        for command in [Commands.toggleStrong, Commands.toggleEmphasis, Commands.insertLink] {
            let found = command(Self.fixture, 0..<Self.fixture.utf16.count)
            let result = try #require(found)
            var buffer = SourceBuffer(Self.fixture)
            let step = buffer.apply([result.edit])
            _ = buffer.apply(step.inverse)
            #expect(buffer.text == Self.fixture)
        }
    }
}

struct MultiLineToggleTests {
    static let sources = [
        "# Title\n- item one",
        "plain\n| a | b |\n|---|---|",
        "## Heading\n- one\n1. two",
        "# Title\n- item one\n- [ ] task two\n\n| a | b |\n|---|---|\n| c | d |\n\nplain text\n## Second #",
    ]

    static func lineCount(_ source: String) -> Int {
        source.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    static func lines(_ range: ClosedRange<Int>, of source: String) -> Range<Int> {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map { $0.utf16.count }
        let start = lines[..<range.lowerBound].reduce(0) { $0 + $1 + 1 }
        let end = lines[..<range.upperBound].reduce(0) { $0 + $1 + 1 } + lines[range.upperBound]
        return start..<end
    }

    static func applied(_ result: EditCommands.Result, to source: String) -> String {
        String(decoding: applying([result.edit], to: Array(source.utf16)), as: UTF16.self)
    }

    static let commands: [(String, EditCommand, String)] = [
        ("bold", Commands.toggleStrong, "**"),
        ("italic", Commands.toggleEmphasis, "*"),
    ]

    @Test func sourcesCoverTwoThreeAndTenLines() {
        #expect(Set(Self.sources.map(Self.lineCount)) == [2, 3, 10])
    }

    @Test(arguments: sources)
    func togglingTwiceWithTheReturnedSelectionRestoresTheSource(source: String) throws {
        let lineRanges = [0...(Self.lineCount(source) - 1), 0...1, (Self.lineCount(source) - 2)...(Self.lineCount(source) - 1)]
        for (name, command, marker) in Self.commands {
            for lineRange in lineRanges {
                var text = source
                var selection = Self.lines(lineRange, of: source)
                var formatted: String?
                for round in 1...3 {
                    let on = try #require(command(text, selection), "\(name) on \(round)")
                    let marked = Self.applied(on, to: text)
                    #expect(marked != source, "\(name) on \(round)")
                    #expect(!marked.contains(marker + marker + marker), "\(name) on \(round)")
                    if name == "italic" { #expect(!marked.contains("**"), "\(name) on \(round)") }
                    if let formatted { #expect(marked == formatted, "\(name) on \(round)") }
                    formatted = marked
                    let off = try #require(command(marked, on.selection), "\(name) off \(round)")
                    text = Self.applied(off, to: marked)
                    #expect(text == source, "\(name) off \(round) \(lineRange)")
                    selection = off.selection
                }
            }
        }
    }

    @Test(arguments: sources)
    func togglingTwiceWithAFreshSelectionOfTheSameLinesRestoresTheSource(source: String) throws {
        let count = Self.lineCount(source)
        for (name, command, _) in Self.commands {
            for lineRange in [0...(count - 1), 0...1, (count - 2)...(count - 1)] {
                var text = source
                var formatted: String?
                for round in 1...3 {
                    let on = try #require(command(text, Self.lines(lineRange, of: text)), "\(name) on \(round)")
                    let marked = Self.applied(on, to: text)
                    #expect(marked != source, "\(name) on \(round)")
                    if let formatted { #expect(marked == formatted, "\(name) on \(round)") }
                    formatted = marked
                    let off = try #require(command(marked, Self.lines(lineRange, of: marked)), "\(name) off \(round)")
                    text = Self.applied(off, to: marked)
                    #expect(text == source, "\(name) off \(round) \(lineRange)")
                }
            }
        }
    }

    @Test(arguments: [
        ("¦one\ntwo\nthree¦", "**¦one**\n**two**\n**three¦**", "¦one\ntwo\nthree¦"),
        ("¦- a\n- b¦", "- **¦a**\n- **b¦**", "- ¦a\n- b¦"),
        ("¦# A\n| b | c |\n|---|---|¦", "# **¦A**\n| **b** | **c¦** |\n|---|---|", "# ¦A\n| b | c¦ |\n|---|---|"),
    ])
    func boldTwiceOnSeveralLines(input: String, bold: String, plain: String) throws {
        let once = try #require(Marked.run(Commands.toggleStrong, input))
        #expect(once == bold)
        #expect(Marked.run(Commands.toggleStrong, once) == plain)
    }

    @Test(arguments: [
        ("¦**a¦**", "¦a¦"),
        ("*¦*a**¦", "¦a¦"),
        ("**¦a**\n**b¦**", "¦a\nb¦"),
        ("*¦a¦*", "***¦a¦***"),
    ])
    func boldMarkersOnTheSelectionEdgeCount(input: String, expected: String) {
        #expect(Marked.run(Commands.toggleStrong, input) == expected)
    }
}

struct IndentTests {
    @Test(arguments: [
        ("1. a\n2. ¦b", "1. a\n   2. ¦b"),
        ("- a\n- ¦b\n  - c\n- d", "- a\n  - ¦b\n    - c\n- d"),
        ("- a\n- ¦b\n\n  more\n\nafter", "- a\n  - ¦b\n\n    more\n\nafter"),
        ("> - a\n> - ¦b", "> - a\n>   - ¦b"),
        ("- [ ] a\n- [ ] ¦b", "- [ ] a\n  - [ ] ¦b"),
        ("- a\n  - b\n- ¦c", "- a\n  - b\n  - ¦c"),
        ("- a\n- ¦b\n- c¦", "- a\n  - ¦b\n  - c¦"),
        ("- שלום\n- ¦עולם", "- שלום\n  - ¦עולם"),
        ("- a\n- b¦", "- a\n  - b¦"),
    ])
    func indentsUnderThePreviousItem(input: String, expected: String) {
        #expect(Marked.run(Commands.indent, input) == expected)
    }

    @Test(arguments: ["- ¦a", "a¦", "a\n- ¦b"])
    func cannotIndentWithoutAnItemAbove(input: String) {
        #expect(Marked.run(Commands.indent, input) == nil)
    }

    @Test(arguments: [
        ("- a\n  - ¦b\n    - c", "- a\n- ¦b\n  - c"),
        ("1. a\n   1. ¦b", "1. a\n1. ¦b"),
        ("- a\n\t- ¦b", "- a\n- ¦b"),
        ("- a\n  - b\n    - ¦c", "- a\n  - b\n  - ¦c"),
        ("> - a\n>   - ¦b", "> - a\n> - ¦b"),
        ("  - ¦a", "- ¦a"),
        ("- שלום\n  - ¦עולם", "- שלום\n- ¦עולם"),
    ])
    func outdentsToTheParent(input: String, expected: String) {
        #expect(Marked.run(Commands.outdent, input) == expected)
    }

    @Test(arguments: ["- ¦a", "a¦", "> - ¦a"])
    func cannotOutdentATopLevelItem(input: String) {
        #expect(Marked.run(Commands.outdent, input) == nil)
    }

    @Test func knowsListItems() {
        #expect(EditCommands.isInListItem(source: "- a", selection: 3..<3))
        #expect(EditCommands.isInListItem(source: "> 1. a", selection: 0..<0))
        #expect(!EditCommands.isInListItem(source: "a", selection: 1..<1))
        #expect(!EditCommands.isInListItem(source: "```\n- a\n```", selection: 6..<6))
        #expect(!EditCommands.isInListItem(source: "```\n- ```\n- a", selection: 12..<12))
        #expect(EditCommands.indent(source: "```\n- ```\n- a\n- b", selection: 16..<16) == nil)
        #expect(EditCommands.toggleTask(source: "```\n- ```\n- a", selection: 12..<12) == nil)
        #expect(EditCommands.deleteBackward(source: "<div>\n- a\n</div>", selection: 8..<8) == nil)
    }

    @Test func givenBlocksDecideWhatIsCode() {
        let source = "- a\n- b"
        let code = SourceBlocks([Block(kind: .code(language: nil), containers: [], range: 0..<7)])
        #expect(EditCommands.indent(source: source, selection: 6..<6, blocks: code) == nil)
        #expect(EditCommands.indent(source: source, selection: 6..<6) != nil)
        #expect(EditCommands.toggleStrong(source: source, selection: 0..<7, blocks: code) == nil)
    }
}

struct EditCommandsPropertyTests {
    @MainActor
    @Test(arguments: Fixture.names)
    func undoingRestoresTheSourceAndOnlyTheCommandsLinesChange(name: String) throws {
        let source = try Fixture.text(name)
        let model = PageModel(source: source)
        let units = Array(source.utf16)
        let boundaries = characterBoundaries(of: source)
        var random = SeededGenerator(seed: UInt64(name.utf8.count) &* 7919)
        var checked = 0
        for _ in 0..<150 {
            let start = boundaries.randomElement(using: &random)!
            let isCaret = Bool.random(using: &random)
            let first = boundaries.partitionPoint { $0 < start }
            let end = isCaret ? start : boundaries[first..<min(boundaries.count, first + 60)].randomElement(using: &random)!
            for (commandName, command) in Commands.all {
                guard let result = command(source, start..<end) else { continue }
                checked += 1
                let note = "\(name) \(commandName) at \(start)..<\(end)"
                #expect(result.selection.lowerBound <= result.selection.upperBound, "\(note)")
                let edited = applying([result.edit], to: units)
                #expect(result.selection.upperBound <= edited.count, "\(note)")
                let applied = model.apply([result.edit], cursor: result.selection.upperBound)
                #expect(model.source.utf16.count == edited.count, "apply \(note)")
                _ = model.apply(applied.inverse, cursor: nil)
                #expect(model.source.utf8.elementsEqual(source.utf8), "undo \(note)")
                expectOnlyItsLinesChange(units, edited, result.edit, selection: start..<end, command: commandName, note)
            }
        }
        #expect(checked > 300)
    }

    private func expectOnlyItsLinesChange(
        _ old: [UInt16], _ new: [UInt16], _ edit: SourceEdit, selection: Range<Int>, command: String, _ note: String
    ) {
        let first = lineStart(in: old, at: selection.lowerBound)
        var last = lineEnd(in: old, at: selection.upperBound)
        if command == "indent" || command == "outdent" { last = subtreeEnd(in: old, after: selection) }
        if command == "deleteBackward", last < old.count { last = lineEnd(in: old, at: last + 1) }
        let lower = first == 0 ? 0 : first - 1
        let upper = last == old.count ? last : last + 1
        #expect(edit.range.lowerBound >= lower && edit.range.upperBound <= upper, "edit outside its lines: \(note)")
        #expect(new.prefix(lower).elementsEqual(old[..<lower]), "text above changed: \(note)")
        #expect(new.suffix(old.count - upper).elementsEqual(old[upper...]), "text below changed: \(note)")
        guard command == "indent" || command == "outdent" else { return }
        let words = { (units: ArraySlice<UInt16>) in String(decoding: units, as: UTF16.self).split(whereSeparator: \.isWhitespace) }
        let changed = new.count - old.count
        #expect(words(old[edit.range]) == words(new[edit.range.lowerBound..<(edit.range.upperBound + changed)]), "indenting changed more than spaces: \(note)")
    }

    private func lineStart(in units: [UInt16], at offset: Int) -> Int {
        units[..<offset].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
    }

    private func lineEnd(in units: [UInt16], at offset: Int) -> Int {
        units[offset...].firstIndex(of: 0x0A) ?? units.count
    }

    private func subtreeEnd(in units: [UInt16], after selection: Range<Int>) -> Int {
        let lines = units.split(separator: 0x0A, omittingEmptySubsequences: false)
        var start = 0
        var end = lineEnd(in: units, at: selection.upperBound)
        var column: Int?
        for line in lines {
            let lineEnd = start + line.count
            defer { start = lineEnd + 1 }
            guard start > selection.upperBound || (start <= selection.upperBound && selection.upperBound <= lineEnd) else { continue }
            let text = String(decoding: line, as: UTF16.self)
            let indentation = columns(of: text)
            if start <= selection.upperBound {
                column = indentation
                continue
            }
            if text.allSatisfy({ $0 == " " || $0 == "\t" || $0 == ">" }) { continue }
            guard let column, indentation > column else { break }
            end = lineEnd
        }
        return end
    }

    private func columns(of line: String) -> Int {
        var column = 0
        for character in line {
            switch character {
            case ">", " ": column += 1
            case "\t": column += 4 - column % 4
            default: return column
            }
        }
        return column
    }

    private func characterBoundaries(of source: String) -> [Int] {
        var offsets = [0]
        var offset = 0
        for character in source {
            offset += character.utf16.count
            offsets.append(offset)
        }
        return offsets
    }
}
