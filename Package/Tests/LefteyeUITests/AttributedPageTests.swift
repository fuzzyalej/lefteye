import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct AttributedPageTests {
    @Test func textUsesTheFontsOfTheTheme() throws {
        let page = AttributedPage(model: PageModel(source: "# Hi\n\na **b** `c` *d*"), theme: .plain)
        let text = try #require(page.storage.textStorage)
        #expect(text.string == "Hi\na b c d")
        let theme = Theme.plain
        expect(font(text, "Hi"), family: theme.fonts.heading, size: theme.headings[0].size, weight: theme.headings[0].weight)
        expect(font(text, "a"), family: theme.fonts.body, size: theme.body.size, weight: theme.body.weight)
        expect(font(text, "b"), family: theme.fonts.body, size: theme.body.size, weight: theme.strong.weight)
        expect(font(text, "c"), family: theme.fonts.code, size: theme.inlineCode.size, weight: theme.inlineCode.weight)
        #expect(font(text, "d").fontDescriptor.symbolicTraits.contains(.italic))
    }

    @Test(arguments: [UInt64(1), 2, 3, 4, 5, 6], ["plain", "manual"])
    func everyChangeLeavesThePageAsIfBuiltFromScratch(seed: UInt64, theme: String) async throws {
        var random = Random(seed: seed)
        let theme = Theme.all.first { $0.id == theme }!
        let model = PageModel(
            source: "---\nt: u\nv: [w, x]\n---\n\n# A\n\n> a\n>\n> b\n\n> [!TIP]\n> - c `d`\n>\n> # e\n\n- f\n  - g\n\n> \u{5D0}\n> > h\n\n```\ni\n```\n\n***\n\n> | j | k |\n> |---|:-:|\n> | [l] | m |\n\n![n](o.png) p\n\n![q](r.png)\n\n[l]: s")
        let page = AttributedPage(model: model, theme: theme)
        let pieces = [
            "a", "\n", "\n", "\n", "\n\n", "\n>", "# ", "> ", "\n>\n> ", "- ", "**", "`", "```\n", "", "", "", "---\n", "> [!NOTE]\n> ",
            "> [!NOTE]\n", "\u{1F389}",
            "\u{5D0}\u{5D1}", "\u{645}", "[x](y)", "|", " | ", "\n| a | b |\n|---|---|\n| [l] | d |\n", "![a](b.png)", "\n\n![a](b.png)\n\n", "\n\n<p align=\"center\"><img src=\"b.png\"><br><img src=\"c.png\"></p>\n\n", "<img src=x>", "[l]: z\n", ": ",
        ]
        for step in 0..<60 {
            let length = model.source.utf16.count
            let lineEnds = model.source.utf16.enumerated().filter { $0.element == 0x0A }.map(\.offset)
            let start = step % 2 == 0 ? lineEnds.randomElement(using: &random) ?? 0 : Int.random(in: 0...length, using: &random)
            switch Int.random(in: 0..<5, using: &random) {
            case 0: page.apply(model.activate(at: Bool.random(using: &random) ? start : nil))
            case 1: page.apply(await model.reparse(), around: 0..<length)
            default:
                let end = min(length, start + [0, 0, 1, 1, 2, 6].randomElement(using: &random)!)
                let text = pieces.randomElement(using: &random)!
                let result = model.apply(
                    [SourceEdit(range: start..<end, replacement: text)], cursor: Bool.random(using: &random) ? start : nil)
                page.apply(result.changes, around: start..<(start + text.utf16.count))
            }
            let expected = AttributedPage(model: model, theme: theme)
            try #require(page.storage.textStorage?.string == model.blocks.map(\.text).joined(separator: "\n"), "step \(step)")
            let difference = Look(page).firstDifference(from: Look(expected))
            try #require(difference == nil, "step \(step) in \(model.source.debugDescription)")
        }
    }

    @Test(arguments: [("> a\n>\n> b", 3), ("> [!TIP]\n> a\n>\n> b", 12), ("> a\n> - b", 3)])
    func splittingAndJoiningBoxesRefreshesTheirNeighbors(source: String, offset: Int) {
        let model = PageModel(source: source)
        let page = AttributedPage(model: model, theme: .plain)
        let before = Look(page)
        let split = model.apply([SourceEdit(range: offset..<offset, replacement: "\n")], cursor: nil)
        page.apply(split.changes, around: offset..<(offset + 1))
        #expect(Look(page).firstDifference(from: Look(AttributedPage(model: model, theme: .plain))) == nil)
        #expect(Look(page).firstDifference(from: before) != nil)
        page.apply(model.apply(split.inverse, cursor: nil).changes, around: offset..<offset)
        #expect(Look(page).firstDifference(from: before) == nil)
    }

    @Test(arguments: ["", "\n\nafter"]) func removingTheTextThatSetsTheDirectionRefreshesTheWholeBox(rest: String) {
        let hebrew = "\u{5E2}\u{5D1}\u{5E8}\u{5D9}\u{5EA}"
        let source = "> [!NOTE]\n> ```\n> a\n> ```\n>\n> ***\n>\n> ***\n>\n> \(hebrew)" + rest
        let start = source.utf16.distance(from: source.startIndex, to: source.range(of: "\n>\n> \(hebrew)")!.lowerBound)
        let model = PageModel(source: source)
        let page = AttributedPage(model: model, theme: .plain)
        let edit = SourceEdit(range: start..<(start + 5 + hebrew.utf16.count), replacement: "")
        page.apply(model.apply([edit], cursor: nil).changes)
        #expect(Look(page).firstDifference(from: Look(AttributedPage(model: model, theme: .plain))) == nil)
    }

    @Test func applyTouchesOnlyChangedBlocks() throws {
        let model = PageModel(source: "one\n\ntwo\n\nthree\n\nfour\n\nfive")
        let page = AttributedPage(model: model, theme: .plain)
        let text = try #require(page.storage.textStorage)
        let recorder = EditRecorder()
        text.delegate = recorder
        page.apply(model.apply([SourceEdit(range: 10..<15, replacement: "THREE!")], cursor: nil).changes)
        #expect(text.string == "one\ntwo\nTHREE!\nfour\nfive")
        #expect(recorder.edited == (8..<14))
    }

    @Test func positionsMapBothWays() {
        let source = "# Hi\n\na **b** c\n\n- item"
        let page = AttributedPage(model: PageModel(source: source), theme: .plain)
        #expect(page.sourceOffset(at: 0) == 2)
        #expect(page.sourceOffset(at: 5) == 10)
        #expect(page.location(ofSource: 10) == 5)
        #expect(page.location(ofSource: 19) == 9)
        #expect(page.sourceOffset(at: 9) == 19)
        #expect(page.location(ofSource: 1000) == 13)
        let empty = AttributedPage(model: PageModel(source: ""), theme: .plain)
        #expect(empty.sourceOffset(at: 3) == 0)
        #expect(empty.location(ofSource: 3) == 0)
    }

    private func font(_ text: NSAttributedString, _ word: String) -> NSFont {
        text.attribute(.font, at: (text.string as NSString).range(of: word).location, effectiveRange: nil) as! NSFont
    }

    private func expect(_ font: NSFont, family: String, size: CGFloat, weight: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        let expected = FontBook().font(.init(family: family, size: size, weight: weight))
        #expect(font.fontName == expected.fontName, sourceLocation: sourceLocation)
        #expect(font.pointSize == size, sourceLocation: sourceLocation)
    }
}

private final class EditRecorder: NSObject, NSTextStorageDelegate {
    private(set) var edited: Range<Int>?

    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        let range = editedRange.location..<(editedRange.location + editedRange.length)
        edited = edited.map { min($0.lowerBound, range.lowerBound)..<max($0.upperBound, range.upperBound) } ?? range
    }
}

struct Random: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
