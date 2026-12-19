import Foundation
import Testing

@testable import LefteyeCore

@MainActor @Suite struct SourceDifferenceTests {
    private static let page = "# Title\n\nFirst paragraph.\n\n- one\n- two\n\nLast paragraph.\n"

    private static func applied(_ difference: SourceDifference, to old: String) -> String {
        String(decoding: applying(difference.edits, to: Array(old.utf16)), as: UTF16.self)
    }

    private static func offset(of text: String, in source: String) -> Int {
        source.utf16.distance(from: source.startIndex, to: source.range(of: text)!.lowerBound)
    }

    private static func expectWellFormed(_ difference: SourceDifference, old: String, new: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(applied(difference, to: old) == new, sourceLocation: sourceLocation)
        for (first, second) in zip(difference.hunks, difference.hunks.dropFirst()) {
            #expect(first.old.upperBound <= second.old.lowerBound, sourceLocation: sourceLocation)
            #expect(first.new.upperBound <= second.new.lowerBound, sourceLocation: sourceLocation)
        }
        for (hunk, edit) in zip(difference.hunks, difference.edits) {
            #expect(hunk.old == edit.range, sourceLocation: sourceLocation)
            #expect(hunk.new.count == edit.replacement.utf16.count, sourceLocation: sourceLocation)
        }
    }

    @Test func anUnchangedFileHasNoHunks() {
        let difference = SourceDifference(from: Self.page, to: Self.page)
        #expect(difference.isEmpty)
        #expect(difference.edits.isEmpty)
        #expect(!difference.isRewrite)
        #expect(difference.newOffset(forOld: 12) == 12)
    }

    @Test func anEditedBlockIsOneHunkOverItsLine() {
        let new = Self.page.replacingOccurrences(of: "First paragraph.", with: "First paragraph, edited.")
        let difference = SourceDifference(from: Self.page, to: new)
        let start = Self.offset(of: "First", in: Self.page)
        #expect(difference.hunks == [SourceDifference.Hunk(old: start..<(start + 17), new: start..<(start + 25))])
        #expect(difference.edits == [SourceEdit(range: start..<(start + 17), replacement: "First paragraph, edited.\n")])
        #expect(!difference.isRewrite)
        Self.expectWellFormed(difference, old: Self.page, new: new)
    }

    @Test func anInsertedBlockIsAnEmptyOldRange() {
        let new = Self.page.replacingOccurrences(of: "- one", with: "New paragraph.\n\n- one")
        let difference = SourceDifference(from: Self.page, to: new)
        let start = Self.offset(of: "- one", in: Self.page)
        #expect(difference.hunks == [SourceDifference.Hunk(old: start..<start, new: start..<(start + 16))])
        #expect(!difference.changes(old: Self.blockRange(of: "First paragraph.", in: Self.page)))
        #expect(difference.changes(new: Self.blockRange(of: "New paragraph.", in: new)))
        #expect(!difference.changes(new: Self.blockRange(of: "- one", in: new)))
        #expect(difference.newOffset(forOld: start) == start + 16)
        Self.expectWellFormed(difference, old: Self.page, new: new)
    }

    @Test func aDeletedBlockIsAnEmptyNewRange() {
        let new = Self.page.replacingOccurrences(of: "First paragraph.\n\n", with: "")
        let difference = SourceDifference(from: Self.page, to: new)
        let start = Self.offset(of: "First", in: Self.page)
        #expect(difference.hunks == [SourceDifference.Hunk(old: start..<(start + 18), new: start..<start)])
        #expect(difference.changes(old: Self.blockRange(of: "First paragraph.", in: Self.page)))
        #expect(!difference.changes(old: Self.blockRange(of: "# Title", in: Self.page)))
        #expect(difference.newOffset(forOld: Self.offset(of: "Last", in: Self.page)) == Self.offset(of: "Last", in: new))
        #expect(difference.newOffset(forOld: start + 3) == start)
        Self.expectWellFormed(difference, old: Self.page, new: new)
    }

    @Test func aMovedBlockIsADeletionAndAnInsertion() {
        let old = "# Title\n\nAlpha.\n\nBeta.\n\nGamma.\n\nDelta.\n"
        let new = "# Title\n\nBeta.\n\nGamma.\n\nDelta.\n\nAlpha.\n"
        let difference = SourceDifference(from: old, to: new)
        #expect(difference.hunks.count == 2)
        #expect(difference.hunks.first?.new.isEmpty == true)
        #expect(difference.hunks.last?.old.isEmpty == true)
        for kept in ["Beta.", "Gamma.", "Delta."] {
            #expect(!difference.changes(old: Self.blockRange(of: kept, in: old)))
            #expect(!difference.changes(new: Self.blockRange(of: kept, in: new)))
            #expect(difference.newOffset(forOld: Self.offset(of: kept, in: old)) == Self.offset(of: kept, in: new))
        }
        #expect(difference.changes(new: Self.blockRange(of: "Alpha.", in: new)))
        Self.expectWellFormed(difference, old: old, new: new)
    }

    @Test func aWholeRewriteIsARewrite() {
        let new = "Completely different.\n\nNothing is the same here.\n"
        let difference = SourceDifference(from: Self.page, to: new)
        #expect(difference.isRewrite)
        Self.expectWellFormed(difference, old: Self.page, new: new)
    }

    @Test func aSmallEditIsNotARewriteEvenInAShortFile() {
        let old = "a\n\nb\n\nc\n\nd\n"
        let new = "a\n\nB\n\nc\n\nd\n"
        #expect(!SourceDifference(from: old, to: new).isRewrite)
        #expect(SourceDifference(from: "", to: new).isRewrite)
        #expect(SourceDifference(from: old, to: "").isRewrite)
    }

    @Test func crlfFilesCompareByTheirNormalizedText() throws {
        let lf = SourceText(data: Data(Self.page.utf8))
        let crlf = SourceText(data: Data(Self.page.replacingOccurrences(of: "\n", with: "\r\n").utf8))
        #expect(SourceDifference(from: lf.text, to: crlf.text).isEmpty)
        let edited = SourceText(data: Data(Self.page.replacingOccurrences(of: "two", with: "three").replacingOccurrences(of: "\n", with: "\r\n").utf8))
        let difference = SourceDifference(from: crlf.text, to: edited.text)
        let start = Self.offset(of: "- two", in: Self.page)
        #expect(difference.hunks == [SourceDifference.Hunk(old: start..<(start + 6), new: start..<(start + 8))])
        #expect(difference.edits.allSatisfy { !$0.replacement.contains("\r") })
        Self.expectWellFormed(difference, old: crlf.text, new: edited.text)
    }

    @Test func offsetsCountUTF16UnitsAfterWideCharacters() {
        let old = "# Café 😀\n\nOne 😀😀.\n\nTwo.\n"
        let new = "# Café 😀\n\nOne 😀😀.\n\nTwo 🎉.\n"
        let difference = SourceDifference(from: old, to: new)
        let start = Self.offset(of: "Two", in: old)
        #expect(difference.hunks == [SourceDifference.Hunk(old: start..<(start + 5), new: start..<(start + 8))])
        Self.expectWellFormed(difference, old: old, new: new)
    }

    @Test func aChangedLastLineWithoutANewlineIsOneHunk() {
        let old = "First.\n\nLast"
        let difference = SourceDifference(from: old, to: old + " line\n\nMore.\n")
        #expect(difference.hunks == [SourceDifference.Hunk(old: 8..<12, new: 8..<25)])
        Self.expectWellFormed(difference, old: old, new: old + " line\n\nMore.\n")
        let appended = SourceDifference(from: "First.\n", to: "First.\n\n")
        #expect(appended.hunks == [SourceDifference.Hunk(old: 7..<7, new: 7..<8)])
    }

    @Test func aRepeatedLineDoesNotConfuseTheSuffix() {
        let old = "a\nx\nx\nb\n"
        let new = "a\nx\nb\n"
        let difference = SourceDifference(from: old, to: new)
        #expect(difference.hunks.count == 1)
        #expect(difference.hunks[0].new.isEmpty)
        Self.expectWellFormed(difference, old: old, new: new)
        let joined = SourceDifference(from: "ab\ncd\n", to: "ab cd\n")
        Self.expectWellFormed(joined, old: "ab\ncd\n", new: "ab cd\n")
    }

    @Test func mutatedFixturesApplyToTheNewText() throws {
        var random = SeededGenerator(seed: 7)
        for (seed, text) in try mutatedFixtures(batch: 0) {
            let old = text.withUnixLineEndings
            let new = mutate(old, using: &random).withUnixLineEndings
            let difference = SourceDifference(from: old, to: new)
            #expect(Self.applied(difference, to: old) == new, "seed \(seed)")
        }
    }

    @Test func appliedThroughTheModelItGivesTheSameBlocksAsAFreshOpen() async throws {
        var random = SeededGenerator(seed: 11)
        for (seed, text) in try mutatedFixtures(batch: 1).prefix(20) {
            let old = text.withUnixLineEndings
            let new = mutate(old, using: &random).withUnixLineEndings
            let model = PageModel(source: old)
            let difference = SourceDifference(from: old, to: new)
            _ = model.apply(difference.edits, cursor: nil)
            #expect(model.source == new, "seed \(seed)")
            _ = await model.reparse()
            #expect(problem(comparing: model, to: fresh(model)) == nil, "seed \(seed)")
        }
    }

    @Test func aLargeFileWithOneEditIsFast() throws {
        let lines = (0..<60_000).map { "Line \($0) has some words in it to make it longer." }
        let old = lines.joined(separator: "\n\n") + "\n"
        var edited = lines
        edited[30_000] = "Changed line."
        let new = edited.joined(separator: "\n\n") + "\n"
        let start = Date()
        let difference = SourceDifference(from: old, to: new)
        #expect(Date().timeIntervalSince(start) < 0.5)
        let line = Self.offset(of: "Line 30000 ", in: old)
        #expect(difference.hunks == [SourceDifference.Hunk(old: line..<(line + lines[30_000].utf16.count + 1), new: line..<(line + 14))])
        #expect(!difference.isRewrite)
    }

    @Test func aLargeFileWithScatteredEditsIsFast() throws {
        let lines = (0..<60_000).map { "Line \($0) has some words in it to make it longer." }
        let old = lines.joined(separator: "\n") + "\n"
        var edited = lines
        for index in stride(from: 500, to: 60_000, by: 1_200) { edited[index] = "Edited \(index)." }
        edited.insert("Inserted.", at: 20_000)
        edited.remove(at: 40_000)
        let new = edited.joined(separator: "\n") + "\n"
        let start = Date()
        let difference = SourceDifference(from: old, to: new)
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(!difference.isRewrite)
        #expect(difference.hunks.count == 52)
        Self.expectWellFormed(difference, old: old, new: new)
    }

    @Test func aDifferenceTooCostlyToFindIsARewrite() {
        let old = (0..<12_000).map { "old \($0)" }.joined(separator: "\n")
        let new = (0..<12_000).map { "new \($0)" }.joined(separator: "\n")
        let start = Date()
        let difference = SourceDifference(from: old, to: new)
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(difference.isRewrite)
        #expect(difference.hunks.count == 1)
        Self.expectWellFormed(difference, old: old, new: new)
    }

    @Test func marksCoverChangedAndInsertedBlocksAndPointAtRemovals() {
        let old = "# Title\n\nAlpha.\n\nBeta.\n\nGamma.\n\nDelta.\n"
        let new = "# Title\n\nAlpha, edited.\n\nBeta.\n\nNew.\n\nDelta.\n"
        let difference = SourceDifference(from: old, to: new)
        let blocks = PageModel(source: new).blocks
        #expect(difference.marks(in: blocks) == [.changed(Self.blockRange(of: "Alpha, edited.", in: new)), .changed(Self.blockRange(of: "New.", in: new))])
        let removed = "# Title\n\nAlpha.\n\nDelta.\n"
        let removal = SourceDifference(from: old, to: removed)
        #expect(removal.marks(in: PageModel(source: removed).blocks) == [.removed(Self.offset(of: "Delta.", in: removed))])
    }

    @Test func marksSkipBlankLinesAndMergeHunksInOneBlock() {
        let old = "Para one\nline two\nline three\n\nNext.\n"
        let new = "Para 1\nline two\nline 3\n\n\nNext.\n"
        let difference = SourceDifference(from: old, to: new)
        #expect(difference.hunks.count == 2)
        #expect(difference.marks(in: PageModel(source: new).blocks) == [.changed(0..<22)])
        let tail = SourceDifference(from: "Text.\n", to: "Text.\n\n\n")
        #expect(tail.marks(in: PageModel(source: "Text.\n\n\n").blocks).isEmpty)
        let list = "- one\n- two\n- three\n"
        let shorter = SourceDifference(from: list, to: "- one\n- three\n")
        #expect(shorter.marks(in: PageModel(source: "- one\n- three\n").blocks) == [.removed(6)])
    }

    private static func blockRange(of text: String, in source: String) -> Range<Int> {
        let start = offset(of: text, in: source)
        return start..<(start + text.utf16.count)
    }
}
