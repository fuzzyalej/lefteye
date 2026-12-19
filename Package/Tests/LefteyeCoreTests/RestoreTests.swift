import Foundation
import Testing

@testable import LefteyeCore

@MainActor @Suite struct RestoreTests {
    @Test func restoringAnInverseKeepsALoneCarriageReturn() {
        let source = "line two\n\rmore"
        let model = PageModel(source: source)
        let result = model.apply([SourceEdit(range: 5..<11, replacement: "")], cursor: 5)
        #expect(model.source == "line ore")
        let back = model.restore(result.inverse, cursor: 5)
        #expect(Array(model.source.utf8) == Array(source.utf8))
        _ = model.restore(back.inverse, cursor: 5)
        #expect(model.source == "line ore")
    }

    @Test func restoringMatchesAFreshParse() async {
        let model = PageModel(source: "a\r\rb\n\n\rc")
        let result = model.apply([SourceEdit(range: 0..<model.source.utf16.count, replacement: "x")], cursor: nil)
        _ = model.restore(result.inverse, cursor: nil)
        _ = await model.reparse()
        #expect(model.blocks == PageModel(source: "a\r\rb\n\n\rc").blocks)
    }

    @Test func applyingStillConvertsLineEndings() {
        let model = PageModel(source: "a")
        _ = model.apply([SourceEdit(range: 1..<1, replacement: "\rb")], cursor: nil)
        #expect(model.source == "a\nb")
    }
}
