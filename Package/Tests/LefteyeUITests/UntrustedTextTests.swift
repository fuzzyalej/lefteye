import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct UntrustedTextTests {
    private static let html = [
        "<img src=\"logo.png\" alt=\"Logo\" width=\"120\">", "<a href=\"x\"><img src='a.png' height=40px /></a>",
        "<p align=\"center\">\n  <!-- logo -->\n  <img src=\"logo.png\" width=\"200\"><br>\n  <a href=\"b\"><img src=\"b.svg\" alt=\"Build\"></a>&nbsp;<img src=\"c.svg\">\n</p>",
        "<img src=\"a&#47;b&amp;c&#x1F600;.png\" alt=\"&#65;\" width=\"50%\">", "<!-- a -->", "<!---->", "<div align=center><img src=x></div>",
    ]
    private static let htmlPieces = [
        "<", ">", "/", "/>", "!", "-", "--", "<!--", "-->", "<img", "<p", "<a", "<br", "</p>", "</a>", "</div>", " ", "\n", "\t", "src", "alt",
        "=", "\"", "'", "a.png", "&", "&amp;", "&#", "&#x", "&#1", "&#xFFFFFFFFFF", ";", "&nbsp;", "width", "height", "%", "px", "9", ".",
        "99999999999999999999", "1" + String(repeating: "0", count: 400), "é", "😀", "\u{0}", "\r", "align=center", "align",
    ]
    private static let frontMatter = [
        "title: \"Plan 😀\"\ntags: [a, \"b, c\", '👍🏽']\ndate: 2026-03-04T10:00:00+01:00\nlist:\n  - one  # note\n  - 'two''s'\n# comment\nurl: https://a.b/c",
        "a: 'it''s'\nb: \"say \\\"hi\\\"\"\nc: Issue#12\nd: 2026-12-09",
    ]
    private static let frontMatterPieces = [
        "a", "key", ":", ": ", " ", "  ", "\t", "\n", "\r\n", "-", "- ", "#", " #", "\"", "'", "''", "\\", "\\\"", "[", "]", ",", "{", "}", "|", ">",
        "&", "*", "😀", "👍🏽", "é", "2026-03-04", "T10:00", ":00Z", "+99:99", "---", "...",
    ]
    private static let tablePieces = ["|", "|", "\\|", "\\", "`", "a", " ", "é", "😀", "-", ":", "---", "\n", "**", "[x]", "<br>", "&amp;"]
    private static let locationPieces = [
        "data:", ";base64,", "image/png", "%", "%2F", "%00", "%zz", "//", "http://", "https://", "file://", "/", "..", ".", "?", "#", "a", "\u{0}",
        "😀", ":", "@", "[", "]", " ", "/net", "/tmp", "~", "javascript:", "AAAA", "=",
    ]

    @Test func randomAndCutTextIsReadSafely() throws {
        html()
        frontMatterText()
        try tables()
        imageLocations()
    }

    private func html() {
        var random = Random(seed: 23)
        var samples = Self.html.flatMap(Self.cuts)
        for _ in 0..<4000 { samples.append(Self.random(Self.htmlPieces, &random)) }
        for _ in 0..<500 { samples.append(contentsOf: Self.cuts(Self.random(Self.htmlPieces, &random))) }
        for html in samples {
            inlineImages(in: "a \(html) b")
            guard let images = HTMLImages(html) else { continue }
            for image in Self.all(images) { expectSaneSizes(image, html) }
        }
    }

    private func inlineImages(in source: String) {
        let model = PageModel(source: source)
        for block in model.blocks {
            let length = block.source.utf16.count
            for run in block.runs {
                for case .htmlImage(let image) in run.styles {
                    expectSaneSizes(image, source)
                    #expect(run.range.count == 1, "\(source)")
                    #expect(block.map.sourceRange(forDisplay: run.range).upperBound <= length, "\(source)")
                }
            }
        }
    }

    private func expectSaneSizes(_ image: HTMLImage, _ html: String) {
        let size = CGSize(width: image.width?.resolved(in: 680) ?? 100, height: image.height?.resolved(in: 680) ?? 100)
        for natural in [CGSize(width: 100, height: 100), CGSize(width: 1, height: 1e300), CGSize(width: 1e300, height: 1)] {
            #expect(ImageHeader(size: natural, format: .svg).longestSide(drawnAt: size, scale: 2) >= 1, "\(html)")
            let shown = image.size(natural: natural, available: 680, limit: 10)
            #expect(shown.width.isFinite && shown.height.isFinite && shown.width >= 1 && shown.height >= 1, "\(html)")
        }
    }

    private func frontMatterText() {
        var random = Random(seed: 29)
        var samples = Self.frontMatter.flatMap(Self.cuts)
        for _ in 0..<3000 { samples.append(Self.random(Self.frontMatterPieces, &random)) }
        for _ in 0..<300 { samples.append(contentsOf: Self.cuts(Self.random(Self.frontMatterPieces, &random))) }
        for text in samples {
            for source in ["---\n\(text)\n---", "---\n\(text)", "---\(text)"] {
                let length = source.utf16.count
                let pieces: [MappedText] =
                    switch FrontMatterSource(source, locale: Locale(identifier: "en_GB"), timeZone: .gmt) {
                    case .pairs(let pairs): pairs.flatMap { [$0.label, $0.value] }
                    case .code(let lines): lines
                    }
                for piece in pieces {
                    let offsets = (0...piece.text.utf16.count).map(piece.sourceOffset(at:))
                    #expect(offsets.allSatisfy { (0...length).contains($0) }, "\(source)")
                    #expect(source.contains("\u{FFFD}") || !piece.text.contains("\u{FFFD}"), "\(source)")
                }
            }
        }
    }

    private func tables() throws {
        var random = Random(seed: 31)
        let table = "| a | b 😀 | `c \\| d` |\n|:--|:-:|--:|\n| \\\\ | x\\\\\\|y | é |\n| [x] **y** | <br> |"
        var samples = Self.cuts(table).filter { $0.contains("\n|") }
        for _ in 0..<600 { samples.append("| h | i |\n|---|---|\n" + Self.random(Self.tablePieces, &random)) }
        for source in samples {
            let model = PageModel(source: source)
            for block in model.blocks where block.block.kind == .table {
                let table = TableSource(block)
                let length = block.source.utf16.count
                for row in [table.header] + table.rows {
                    #expect((0...length).contains(table.sourceOffset(ofEndOf: row)), "\(source)")
                    for cell in row.cells {
                        for offset in 0...cell.text.utf16.count {
                            #expect((0...length).contains(table.sourceOffset(of: offset, in: cell)), "\(source)")
                        }
                    }
                }
            }
        }
    }

    private func imageLocations() {
        var random = Random(seed: 37)
        let folder = FileManager.default.temporaryDirectory
        for _ in 0..<500 {
            let source = Self.random(Self.locationPieces, &random)
            for text in Self.cuts(source) {
                _ = ImageLocation(text, relativeTo: folder)
                _ = ImageLocation(text, relativeTo: nil)
                _ = text.shortImageSource
            }
        }
    }

    private static func random(_ pieces: [String], _ random: inout Random) -> String {
        (0..<Int.random(in: 1...14, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
    }

    private static func cuts(_ text: String) -> [String] {
        let units = Array(text.utf16)
        return (0...units.count).map { String(decoding: units[..<$0], as: UTF16.self) } + (0..<units.count).map {
            String(decoding: units[$0...], as: UTF16.self)
        }
    }

    private static func all(_ images: HTMLImages) -> [HTMLImage] {
        switch images {
        case .single(let image): [image]
        case .lines(let lines, _): lines.flatMap { $0 }
        }
    }
}
