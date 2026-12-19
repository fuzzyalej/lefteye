import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct FrontMatterTests {
    private static let british = Locale(identifier: "en_GB")

    @Test(arguments: [
        ("title: X", [["title", "X"]]), ("a: \"b: c\"\nd: 'it''s'", [["a", "b: c"], ["d", "it's"]]), ("a: \"say \\\"hi\\\"\"", [["a", "say \"hi\""]]),
        ("tags: [a, b]", [["tags", "a, b"]]), ("tags: [\"a, b\", 'c' , d]", [["tags", "a, b, c, d"]]), ("tags: []", [["tags", ""]]),
        ("date: 2026-12-09", [["date", "9 December 2026"]]), ("date: \"2027-02-26\"", [["date", "26 February 2027"]]),
        ("date: 2026-02-30", [["date", "2026-02-30"]]), ("url: https://a.b/c", [["url", "https://a.b/c"]]), ("a:\n\nb: 2", [["a", ""], ["b", "2"]]),
        ("My key: a\r\nc: d", [["My key", "a"], ["c", "d"]]), ("שם: ערך", [["שם", "ערך"]]), ("a: -1", [["a", "-1"]]),
        ("tags:\n  - a\n  - 'b c'\nd: e", [["tags", "a, b c"], ["d", "e"]]), ("tags:\n- a\n- \"b, c\"", [["tags", "a, b, c"]]),
        ("# note\na: b", [["a", "b"]]), ("a: b # comment\nc: 'd # e'", [["a", "b"], ["c", "d # e"]]), ("a: Issue#12", [["a", "Issue#12"]]),
        ("tags:  # list\n  - a  # first", [["tags", "a"]]),
        ("d: 2026-03-04T10:00:00Z", [["d", "4 March 2026 at 10:00"]]), ("d: 2026-03-04 10:00", [["d", "4 March 2026 at 10:00"]]),
        ("d: 2026-03-04T10:00:00+01:00", [["d", "4 March 2026 at 9:00"]]), ("d: 2026-03-04T25:00:00Z", [["d", "2026-03-04T25:00:00Z"]]),
        ("a: \"😀 é\"\nb: '👍🏽'", [["a", "😀 é"], ["b", "👍🏽"]]), ("tags: [\"😀\", b]\nlist:\n  - '🎉'", [["tags", "😀, b"], ["list", "🎉"]]),
    ])
    func simpleLinesBecomePairs(text: String, expected: [[String]]) throws {
        guard case .pairs(let pairs) = FrontMatterSource("---\n\(text)\n---", locale: Self.british, timeZone: .gmt) else {
            Issue.record("\(text) is shown as code")
            return
        }
        #expect(pairs.map { [$0.label.text, $0.value.text] } == expected)
    }

    @Test(arguments: [
        "a:\n  b: c", "- a", "a: |\n  b", "a: >\n  b", "a: {b: c}", "a: [[b], c]", "a: &x b", "just text", "a: \"b", "a:b",
        "a: x\n  - b", "a:\n  - b: c", "a:\n  - [b]", "a:\n  -", "a:\n  - b\n    c",
        "\"a\": b", "a: 'b' c", "a: [b", "", "a: [b, , c]", "a: - b",
    ])
    func anythingElseIsCode(text: String) {
        guard case .code(let lines) = FrontMatterSource("---\n\(text)\n---", locale: Self.british, timeZone: .gmt) else {
            Issue.record("\(text) is shown as pairs")
            return
        }
        #expect(lines.map(\.text).joined(separator: "\n") == text)
    }

    @Test func datesFollowTheLocale() {
        guard case .pairs(let pairs) = FrontMatterSource("---\nd: 2026-12-09\n---", locale: Locale(identifier: "en_US")) else { return }
        #expect(pairs[0].value.text == "December 9, 2026")
    }

    @Test func thePageShowsALabelAndAValue() throws {
        let page = OpenPage("---\ntitle: X\n---\n\n# One")
        let matter = try #require(page.fragments[0].placedObject?.content as? FrontMatterContent)
        #expect(matter.items[0].whole.text.string == "titleX")
        #expect(page.hasInk(from: page.column.lowerBound, to: page.column.lowerBound + 60, beside: page.fragments[0]))
        let code = OpenPage("---\na:\n  b: c\n---\n\n# One")
        #expect(code.fragments[0].placedObject?.content is CodeContent)
        let image = code.capture()
        let frame = code.fragments[0].layoutFragmentFrame.offsetBy(dx: 0, dy: code.textView.textContainerOrigin.y)
        #expect(image.shows(code.theme.colors.light[.codeFill], at: CGPoint(x: code.column.upperBound - 20, y: frame.midY)))
    }

    @Test(arguments: Theme.all.map(\.id), [CGFloat(1100), 500, 360]) func clicksFindTheirSource(theme: String, width: CGFloat) throws {
        let source = "---\nstatus: \"In review\"\ntags: [one, two]\nsummary: \(String(repeating: "many words ", count: 20))\n---\n\nText"
        let page = OpenPage(source, width: width, theme: Theme.all.first { $0.id == theme }!)
        let fragment = page.fragments[0]
        let (_, frame) = try #require(fragment.placedObject)
        let origin = page.textView.textContainerOrigin
        let corner = CGPoint(x: frame.minX + fragment.layoutFragmentFrame.minX + origin.x, y: frame.minY + origin.y)
        var found: Set<Int> = []
        for y in stride(from: CGFloat(1), to: frame.height, by: 3) {
            for x in stride(from: CGFloat(1), to: frame.width, by: 3) {
                found.insert(try #require(page.textView.sourceOffset(at: CGPoint(x: corner.x + x, y: corner.y + y))))
            }
        }
        for word in ["tatus", "n review", "wo]", "any words"] {
            let offset = (source as NSString).range(of: word).location
            #expect(found.contains(offset), "\(word)")
        }
        #expect(found.min()! >= 4 && found.max()! <= source.utf16.count - 10)
    }
}
