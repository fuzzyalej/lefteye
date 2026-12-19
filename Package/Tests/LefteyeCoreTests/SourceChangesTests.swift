import Foundation
import Testing

@testable import LefteyeCore

@MainActor @Suite struct SourceChangesTests {
    private static func mixed(_ lines: [String], crlf: (Int) -> Bool) -> (data: Data, endings: [String]) {
        let endings = lines.indices.map { crlf($0) ? "\r\n" : "\n" }
        return (Data(zip(lines, endings).map { $0 + $1 }.joined().utf8), endings)
    }

    private static func offset(ofLine line: Int, in text: String) -> Int {
        var count = 0
        var offset = 0
        for unit in text.utf16 {
            if count == line { return offset }
            offset += 1
            if unit == 0x0A { count += 1 }
        }
        return offset
    }

    @Test func twoEditsFiftyThousandLinesApartKeepEveryOtherEnding() throws {
        let lines = (0..<60_000).map { "line \($0 % 5 == 0 ? "same" : String($0))" }
        let (data, endings) = Self.mixed(lines) { $0 % 3 == 0 }
        let source = SourceText(data: data)
        let model = PageModel(source: source.text)
        let top = Self.offset(ofLine: 5_000, in: model.source)
        _ = model.apply([SourceEdit(range: top..<top, replacement: "inserted\n")], cursor: nil)
        let bottom = Self.offset(ofLine: 55_001, in: model.source)
        _ = model.apply([SourceEdit(range: bottom..<bottom, replacement: "word ")], cursor: nil)
        var expected = zip(lines, endings).map { $0 + $1 }
        expected[55_000] = "word " + lines[55_000] + "\n"
        expected.insert("inserted\n", at: 5_000)
        let start = Date()
        let saved = try source.encode(model.source, changes: model.changes)
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(saved == Data(expected.joined().utf8))
    }

    @Test func manyChangedLinesAndAnInsertedLineKeepTheUntouchedEndings() throws {
        let lines = (0..<40_000).map { "line \($0)" }
        let (data, endings) = Self.mixed(lines) { $0 % 3 == 0 }
        let source = SourceText(data: data)
        let model = PageModel(source: source.text)
        var edits: [SourceEdit] = []
        var offset = 0
        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 2) { edits.append(SourceEdit(range: offset..<(offset + 4), replacement: "LINE")) }
            offset += line.utf16.count + 1
        }
        _ = model.apply(edits, cursor: nil)
        let middle = Self.offset(ofLine: 20_001, in: model.source)
        _ = model.apply([SourceEdit(range: middle..<middle, replacement: "inserted\n")], cursor: nil)
        let saved = try #require(String(data: try source.encode(model.source, changes: model.changes), encoding: .utf8))
        var savedLines = saved.components(separatedBy: "\n").dropLast().map { $0 + "\n" }
        #expect(savedLines.remove(at: 20_001) == "inserted\n")
        #expect(savedLines.count == lines.count)
        for index in lines.indices where !index.isMultiple(of: 2) {
            guard savedLines[index] == lines[index] + endings[index] else {
                Issue.record("Line \(index) is \(savedLines[index].debugDescription)")
                return
            }
        }
    }

    @Test func undoingEveryEditWritesTheOriginalBytes() throws {
        let lines = (0..<3_000).map { $0 % 4 == 0 ? "same" : "line \($0)" }
        let (data, _) = Self.mixed(lines) { $0 % 3 == 0 || $0 % 7 == 0 }
        let source = SourceText(data: data)
        let model = PageModel(source: source.text)
        var undo: [[SourceEdit]] = []
        var generator = SeededGenerator(seed: 11)
        for _ in 0..<40 {
            let count = model.source.utf16.count
            let start = Int.random(in: 0...count, using: &generator)
            let end = min(count, start + Int.random(in: 0...200, using: &generator))
            let text = ["", "x", "\n", "same\n", "new line\nand more\n"].randomElement(using: &generator)!
            undo.append(model.apply([SourceEdit(range: start..<end, replacement: text)], cursor: nil).inverse)
        }
        for inverse in undo.reversed() { _ = model.restore(inverse, cursor: nil) }
        #expect(model.source == source.text)
        #expect(try source.encode(model.source, changes: model.changes) == data)
    }

    @Test func changesMapEveryUnchangedStretchToTheOriginal() {
        var generator = SeededGenerator(seed: 5)
        for _ in 0..<200 {
            let original = String((0..<Int.random(in: 0...60, using: &generator)).map { _ in "ab\ncd".randomElement(using: &generator)! })
            var current = Array(original.utf16)
            var changes = SourceChanges()
            for _ in 0..<Int.random(in: 1...6, using: &generator) {
                var edits: [SourceEdit] = []
                var position = 0
                while position <= current.count, edits.count < 4, Bool.random(using: &generator) || edits.isEmpty {
                    let start = Int.random(in: position...current.count, using: &generator)
                    let end = Int.random(in: start...min(current.count, start + 5), using: &generator)
                    edits.append(SourceEdit(range: start..<end, replacement: String(repeating: "z", count: Int.random(in: 0...3, using: &generator))))
                    position = end + 1
                }
                var inverse: [SourceEdit] = []
                var growth = 0
                var next: [UInt16] = []
                var copied = 0
                for edit in edits {
                    next += current[copied..<edit.range.lowerBound]
                    let new = (edit.range.lowerBound + growth)..<(edit.range.lowerBound + growth + edit.replacement.utf16.count)
                    inverse.append(SourceEdit(range: new, replacement: String(decoding: current[edit.range], as: UTF16.self)))
                    next += Array(edit.replacement.utf16)
                    copied = edit.range.upperBound
                    growth += edit.replacement.utf16.count - edit.range.count
                }
                next += current[copied...]
                current = next
                changes.record(inverse)
            }
            let old = Array(original.utf16)
            var oldEnd = 0
            var newEnd = 0
            for segment in changes.segments + [SourceChanges.Segment(old: old.count..<old.count, new: current.count..<current.count)] {
                #expect(segment.old.lowerBound >= oldEnd && segment.new.lowerBound >= newEnd)
                #expect(segment.old.lowerBound - oldEnd == segment.new.lowerBound - newEnd)
                guard segment.old.lowerBound - oldEnd == segment.new.lowerBound - newEnd, segment.old.lowerBound >= oldEnd else { return }
                #expect(old[oldEnd..<segment.old.lowerBound] == current[newEnd..<segment.new.lowerBound])
                oldEnd = segment.old.upperBound
                newEnd = segment.new.upperBound
            }
        }
    }
}
