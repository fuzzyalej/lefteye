import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct TextDirectionTests {
    nonisolated static let arabic = "هذه فقرة عربية طويلة تحتوي على `search-api` وكلمات كثيرة حتى تلتف إلى السطر التالي ثم `code` و[رابط مهم](a.md) وكلمة **عريضة** ثم ~~نص محذوف~~ في النهاية مع Latin words وأيضا `products`"
    nonisolated static let hebrew = "זו פסקה ארוכה בעברית עם `search-api` והרבה מילים כדי שהטקסט יעבור לשורה הבאה ואז `code` ו[קישור חשוב](a.md) ומילה **מודגשת** ואז ~~טקסט מחוק~~ בסוף עם Latin words וגם `products`"
    nonisolated static let mixed = "English with `code` and عربي `رمز` then [a link עם עברית](a.md) and more words so that the line wraps around `here` at the end ~~gone~~"

    @Test(arguments: [arabic, hebrew, mixed], [CGFloat(808), 700, 560, 420, 360])
    func fillsAndLinesBelongToTheirOwnText(source: String, width: CGFloat) {
        let page = OpenPage(source, width: width)
        let text = page.storage
        var checked = 0
        for key in [NSAttributedString.Key.inlineCode, .drawnLines] {
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard value != nil else { return }
                let expected = segments(range, page)
                let drawn = extents(range, page)
                #expect(drawn.count == expected.count, "\(text.mutableString.substring(with: range))")
                for (one, two) in zip(drawn, expected) {
                    #expect(abs(one.lowerBound - two.lowerBound) < 5 && abs(one.upperBound - two.upperBound) < 5)
                    checked += 1
                }
            }
        }
        #expect(checked >= 5)
    }

    @Test(arguments: ["عنصر قائمة", "פריט ברשימה", "عنصر with Latin `code`"], ["- ", "1. ", "- [ ] ", "- [x] "])
    func markersAreNextToRightToLeftText(text: String, marker: String) {
        let page = OpenPage(marker + text)
        let indent = page.theme.list.indent
        let fragment = page.fragments[0]
        #expect(page.hasInk(from: page.column.upperBound - indent, to: page.column.upperBound, beside: fragment))
        #expect(!page.hasInk(from: page.column.lowerBound - 20, to: page.column.lowerBound + indent, beside: fragment))
        #expect(page.frame(of: String(text.prefix(1))).maxX <= page.column.upperBound - indent + 1)
    }

    @Test(arguments: ["- item", "1. item", "- [x] item"]) func markersOfEnglishItemsStayOnTheLeft(source: String) {
        let page = OpenPage(source)
        let fragment = page.fragments[0]
        #expect(page.hasInk(from: page.column.lowerBound, to: page.column.lowerBound + page.theme.list.indent, beside: fragment))
        #expect(!page.hasInk(from: page.column.upperBound - page.theme.list.indent, to: page.column.upperBound, beside: fragment))
    }

    @Test func aQuoteTakesTheDirectionOfItsFirstText() {
        let page = OpenPage("> اقتباس\n>\n> English inside\n>\n> ```\n> code\n> ```\n\n> English\n>\n> عربي")
        let image = page.capture()
        let line = page.theme.colors.light[.quoteLine]
        let middle = page.theme.quote.barWidth / 2
        for (index, fragment) in page.fragments.enumerated() {
            let y = fragment.layoutFragmentFrame.maxY - 1 + page.textView.textContainerOrigin.y
            let isMirrored = index < 5
            #expect(image.shows(line, at: CGPoint(x: page.column.upperBound - middle, y: y)) == isMirrored, "\(index)")
            #expect(image.shows(line, at: CGPoint(x: page.column.lowerBound + middle, y: y)) == !isMirrored, "\(index)")
        }
    }

    @Test(arguments: ["عنصر [رابط](a.md)", "פריט"]) func activatingKeepsRightToLeftTextInPlace(text: String) {
        for source in ["- \(text)", "- [x] \(text)", "## \(text)", "> \(text)"] {
            let page = OpenPage("before\n\n\(source)")
            let word = String(text.prefix(4))
            let before = page.frame(of: word)
            page.activate(text)
            #expect(page.model.activeIndex != nil)
            #expect(abs(page.frame(of: word).maxX - before.maxX) < 1, "\(source)")
            #expect(abs(page.frame(of: word).minY - before.minY) < 1, "\(source)")
        }
    }

    @Test(arguments: ["链接", "リンク先", "한국어 링크", "連結です。"]) func linksInEastAsianTextHaveOneUnderline(text: String) {
        let page = OpenPage("[\(text)](a.md)")
        #expect(underlines(page).count == 1)
    }

    @Test func linksInLatinTextSkipDescenders() {
        #expect(underlines(OpenPage("[a guide](a.md)")).count > 1)
    }

    @Test func codeInALinkKeepsTheLinkColorAndEndsWithItsText() {
        let page = OpenPage("[see `code`](a.md) ~~old `code`~~")
        let colors = [0, 9].map { offset -> NSColor? in
            let code = (page.storage.string as NSString).range(of: "code", range: NSRange(location: offset, length: 8))
            return page.storage.attribute(.foregroundColor, at: code.location, effectiveRange: nil) as? NSColor
        }
        #expect(colors == [page.controller.page.color(.link), page.controller.page.color(page.theme.strike.color)])
        let line = page.drawnLines[0]
        let end = line.segments(below: 3, width: 1, in: NSRange(location: 0, length: 8)).last!.maxX
        let fill = line.extents(of: NSRange(location: 4, length: 4))[0].upperBound
        #expect(abs(fill - end - page.theme.inlineCode.padX) < 0.01)
    }

    @Test(arguments: [CGFloat(360), 420, 500, 808]) func longCodeStaysInsideTheColumn(width: CGFloat) {
        let code = Array(repeating: "some-long-code words", count: 12).joined(separator: " ")
        let page = OpenPage("Text and `\(code)` and more.", width: width)
        let left = page.fragments[0].layoutFragmentFrame.minX + page.textView.textContainerOrigin.x
        let whole = NSRange(location: 0, length: page.storage.length)
        var run = NSRange()
        let style = page.storage.attribute(.inlineCode, at: 20, longestEffectiveRange: &run, in: whole) as! InlineCodeStyle
        for (line, text) in zip(page.drawnLines, page.fragments[0].textLineFragments) {
            guard let piece = run.intersection(text.characterRange), piece.length > 0 else { continue }
            for fill in line.fills(of: style, in: piece) {
                #expect(left + fill.lowerBound >= page.column.lowerBound - 0.01)
                #expect(left + fill.upperBound <= page.column.upperBound + 0.01)
            }
        }
    }

    private func underlines(_ page: OpenPage) -> [CGRect] {
        page.drawnLines[0].segments(
            below: page.theme.link.underlineOffset, width: page.theme.link.underline, in: NSRange(location: 0, length: page.storage.length))
    }

    private func extents(_ range: NSRange, _ page: OpenPage) -> [Range<CGFloat>] {
        let fragment = page.fragments[0]
        return zip(page.drawnLines, fragment.textLineFragments).flatMap { line, text -> [Range<CGFloat>] in
            guard let piece = range.intersection(text.characterRange), piece.length > 0 else { return [] }
            return line.extents(of: piece, trimsPadding: true).map {
                ($0.lowerBound + fragment.layoutFragmentFrame.minX)..<($0.upperBound + fragment.layoutFragmentFrame.minX)
            }
        }
    }

    private func segments(_ range: NSRange, _ page: OpenPage) -> [Range<CGFloat>] {
        let contents = page.controller.page.storage
        let start = contents.location(contents.documentRange.location, offsetBy: range.location)!
        let end = contents.location(start, offsetBy: range.length)!
        var lines: [(y: CGFloat, extents: [Range<CGFloat>])] = []
        page.layoutManager.enumerateTextSegments(in: NSTextRange(location: start, end: end)!, type: .standard) { _, frame, _, _ in
            guard frame.width > 0.5 else { return true }
            if lines.last?.y != frame.minY { lines.append((frame.minY, [])) }
            lines[lines.count - 1].extents.append(frame.minX..<frame.maxX)
            return true
        }
        return lines.flatMap { line in
            line.extents.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: [Range<CGFloat>]()) { merged, next in
                if let last = merged.last, next.lowerBound - last.upperBound < 1 {
                    merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, next.upperBound)
                } else {
                    merged.append(next)
                }
            }
        }
    }
}
