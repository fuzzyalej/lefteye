import Foundation
import Testing

@testable import LefteyeCore

private func run(_ range: Range<Int>, _ styles: Run.Style...) -> Run {
    Run(range: range, styles: Set(styles))
}

private func image(_ source: String, _ alt: String = "", width: HTMLLength? = nil, height: HTMLLength? = nil) -> Run.Style {
    .htmlImage(HTMLImage(source: source, alt: alt, width: width, height: height))
}

@MainActor private func edit(_ source: String, _ start: Int, _ end: Int, _ text: String) -> (source: String, cursor: Int) {
    let model = PageModel(source: source)
    let result = model.edits(replacing: DisplayPosition(block: 0, offset: start), DisplayPosition(block: 0, offset: end), with: text)
    _ = model.apply(result.edits, cursor: result.cursor)
    return (model.source, result.cursor)
}

@Suite struct InlineHTMLImageRenderingTests {
    @Test func anImageTagInAParagraphIsOneObjectCharacter() {
        let rendered = rendered("Text <img src=\"a.png\" alt=\"A &amp; B\" width=\"40\" height=\"20px\"> more")
        #expect(rendered.text == "Text \u{FFFC} more")
        #expect(rendered.runs == [run(5..<6, image("a.png", "A & B", width: .points(40), height: .points(20)))])
        #expect(mapProblem(rendered) == nil)
    }

    @Test(arguments: [
        ("a <IMG SRC=x.png> b", "x.png", ""), ("a <img src='y.svg' alt='Y'/> b", "y.svg", "Y"), ("<img src=z.png> b", "z.png", ""),
        ("a <img src=\"data:image/png;base64,AAAA\"> b", "data:image/png;base64,AAAA", ""),
        ("a <img src=\"https://e.example/b.png\" alt=\"web\"> b", "https://e.example/b.png", "web"),
        ("a <img src=\"file:///tmp/c.png\"> b", "file:///tmp/c.png", ""),
    ])
    func everyKindOfSourceIsKept(source: String, imageSource: String, alt: String) {
        let rendered = rendered(source)
        #expect(rendered.text.contains("\u{FFFC}"))
        #expect(rendered.runs.flatMap(\.styles) == [image(imageSource, alt)])
        #expect(mapProblem(rendered) == nil)
    }

    @Test(arguments: [
        "a <img alt=x> b", "a <img src=\"\"> b", "a <img src=x b", "a <imgx src=x> b", "a <b>c</b> d",
        "a <a href=x>c</a> d", "a <!-- <img src=x> --> b",
    ])
    func otherInlineHTMLStaysVisible(source: String) {
        let rendered = rendered(source)
        #expect(!rendered.text.contains("\u{FFFC}"))
        #expect(rendered.runs.allSatisfy { !$0.styles.contains(where: \.isHTMLImage) })
        #expect(mapProblem(rendered) == nil)
    }

    @Test func aClosingTagAfterAnImageStaysASymbol() {
        let rendered = rendered("a <img src=x></img> b")
        #expect(rendered.text == "a \u{FFFC}</img> b")
        #expect(rendered.runs == [run(2..<3, image("x")), run(3..<9, .symbol)])
    }

    @Test func aLineBreakTagIsStillALineBreak() {
        #expect(rendered("a<br><img src=x>b").text == "a\u{2028}\u{FFFC}b")
    }

    @Test func anActiveBlockShowsTheTag() {
        let source = "a <img src=x.png> b"
        let rendered = rendered(source, active: true)
        #expect(rendered.text == source)
        #expect(rendered.runs == [run(2..<17, .symbol)])
        #expect(mapProblem(rendered) == nil)
    }

    @Test func anImageTagInALinkIsALinkedImage() {
        let rendered = rendered("[<img src=x alt=y>](u) z")
        #expect(rendered.text == "\u{FFFC} z")
        #expect(rendered.runs == [run(0..<1, .link("u"), image("x", "y"))])
    }

    @Test func anImageTagInMarkdownAltTextIsDropped() {
        let rendered = rendered("a ![b <img src=x> c](d) e")
        #expect(rendered.runs == [run(2..<3, .image(source: "d", alt: "b  c"))])
    }

    @Test func aTagAcrossLinesInAQuoteCoversItsPrefixes() {
        let source = "> a <img\n> src=\"x.png\"\n> alt=\"y\"> b"
        let rendered = rendered(source)
        #expect(rendered.text == "a \u{FFFC} b")
        #expect(rendered.runs == [run(2..<3, image("x.png", "y"))])
        #expect(rendered.map.sourceRange(forDisplay: 2..<3) == 4..<(source.utf16.count - 2))
        #expect(mapProblem(rendered) == nil)
    }

    @Test func aParagraphOfOnlyAnImageTagStaysAParagraph() {
        let source = "<img\nsrc=x.png>"
        let blocks = BlockParser.parse(source)
        #expect(blocks.map(\.kind) == [.paragraph])
        #expect(BlockRenderer.render(blocks, in: source, active: nil)[0].text == "\u{FFFC}")
    }

    @Test func anImageTagRendersTheSameAloneAndInABatch() {
        let source = "a <img src=x> b\n\n- c <img src=\"y\" width=50%>\n\n> <b>d</b> <img src=z alt=w>"
        let blocks = BlockParser.parse(source)
        let batch = BlockRenderer.render(blocks, in: source, active: nil)
        for (block, rendered) in zip(blocks, batch) {
            #expect(BlockRenderer.render(block, in: source, active: false) == rendered)
            #expect(mapProblem(rendered) == nil)
        }
        #expect(batch.map(\.text) == ["a \u{FFFC} b", "c \u{FFFC}", "<b>d</b> \u{FFFC}"])
    }
}

@Suite struct InlineHTMLImagePositionMapTests {
    private let source = "ab <img src=\"x.png\" alt=\"y\"> cd"
    private var tag: Range<Int> { 3..<28 }

    @Test func offsetsInsideTheTagSnapToTheImage() {
        let map = rendered(source).map
        #expect(map.source(forDisplay: 3) == tag.lowerBound)
        #expect(map.source(forDisplay: 4) == tag.upperBound)
        for offset in tag { #expect(map.display(forSource: offset) == 3, "\(offset)") }
        #expect(map.display(forSource: tag.upperBound) == 4)
    }

    @Test func aDisplayOffsetRoundTripsThroughTheSource() {
        let map = rendered(source).map
        for display in 0...rendered(source).text.utf16.count {
            #expect(map.display(forSource: map.source(forDisplay: display)) == display, "\(display)")
        }
    }

    @Test func selectingTheImageSelectsTheWholeTag() {
        let map = rendered(source).map
        #expect(map.sourceRange(forDisplay: 3..<4) == tag)
        #expect(map.sourceRanges(forDisplay: 3..<4) == [tag])
        #expect(map.sourceRange(forDisplay: 1..<6) == 1..<30)
    }
}

@MainActor @Suite struct InlineHTMLImageEditingTests {
    private let source = "ab <img src=\"x.png\"> cd"

    @Test func typingBeforeAndAfterTheImageKeepsTheTag() {
        #expect(edit(source, 3, 3, "X") == ("ab X<img src=\"x.png\"> cd", 4))
        #expect(edit(source, 4, 4, "Y") == ("ab <img src=\"x.png\">Y cd", 21))
    }

    @Test func deletingTheImageDeletesTheWholeTag() {
        #expect(edit(source, 3, 4, "") == ("ab  cd", 3))
        #expect(edit(source, 4, 3, "") == ("ab  cd", 3))
    }

    @Test func typingOverTheImageReplacesTheTag() {
        #expect(edit(source, 3, 4, "pic") == ("ab pic cd", 6))
    }

    @Test func deletingAcrossTheImageRemovesItAndTheText() {
        #expect(edit(source, 1, 6, "") == ("ad", 1))
        #expect(edit(source, 2, 4, "") == ("ab cd", 2))
    }

    @Test func copyingAcrossTheImageGivesTheTag() {
        let model = PageModel(source: "first\n\n" + source)
        #expect(model.markdown(from: DisplayPosition(block: 1, offset: 1), to: DisplayPosition(block: 1, offset: 5)) == "b <img src=\"x.png\"> ")
        #expect(model.markdown(from: DisplayPosition(block: 1, offset: 3), to: DisplayPosition(block: 1, offset: 4)) == "<img src=\"x.png\">")
    }

    @Test func findSearchesTheAltText() throws {
        let text = "a <img src=x.png alt=\"the moon\"> b\n\nc <img src=y.png alt=sun> d"
        let model = PageModel(source: text)
        let find = model.findText(.display)
        #expect(find.string == "a the moon b\nc sun d")
        for word in ["moon", "sun"] {
            let start = (find.string as NSString).range(of: word).location
            let match = try #require(find.match(start..<(start + word.utf16.count)))
            #expect(String(decoding: Array(text.utf16)[match.source], as: UTF16.self) == word)
        }
    }

    @Test func replacingAltTextChangesOnlyTheAttribute() throws {
        let model = PageModel(source: "[<img src=x.png alt=\"a moon\">](u) and <img src=moon.png alt='moon'>")
        let find = model.findText(.display)
        #expect(find.string == "a moon and moon")
        let starts = [2, 11]
        let matches = try starts.map { try #require(find.match($0..<($0 + 4))) }
        let texts = ["sun", "sun"]
        let plan = model.replacements(of: matches, with: texts)
        model.perform(plan, of: matches, with: texts) { _ = model.apply($0, cursor: nil) }
        #expect(model.source == "[<img src=x.png alt=\"a sun\">](u) and <img src=moon.png alt='sun'>")
    }
}
