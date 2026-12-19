import Foundation
import LefteyeCore
import Testing

@Suite struct SourceTextTests {
    @Test(arguments: [
        "", "a", "a\n", "a\r\nb\r\n", "a\nb\r\nc", "\u{FEFF}# Hi\n",
        "a\r\nb\nc\r\n\r\n\nd", "a\rb\r", "a\r\r\nb\n", "\r", "\n\r", "e\u{301}\r\n\u{E9}\n",
        "\u{FEFF}", "\u{FEFF}\u{FEFF}a",
    ])
    func unchangedTextRoundTrips(_ s: String) throws {
        let data = Data(s.utf8)
        let source = SourceText(data: data)
        #expect(try source.encode(source.text) == data)
    }

    @Test(arguments: [
        Data((0...255).map { UInt8($0) }),
        Data((0...255).map { UInt8($0) }.filter { ![0x81, 0x8D, 0x8F, 0x90, 0x9D].contains($0) }),
        Data([0xEF, 0xBB, 0xBF, 0x61, 0xE9, 0x0D, 0x0A]),
        Data([0xFF, 0xFE, 0x61, 0x00, 0x62]),
        Data([0xFF, 0xFE, 0x00, 0xD8]),
        Data([0xFE, 0xFF]),
    ])
    func unchangedBytesRoundTrip(_ data: Data) throws {
        let source = SourceText(data: data)
        #expect(try source.encode(source.text) == data)
    }

    @Test func editKeepsOtherLineEndings() throws {
        let source = SourceText(data: Data("a\r\nb\nc\r\nd\n".utf8))
        #expect(source.text == "a\nb\nc\nd\n")
        #expect(try source.encode("A\nb\nc\nD\n") == Data("A\r\nb\nc\r\nD\r\n".utf8))
    }

    @Test func linesBetweenTwoEditsKeepTheirEndings() throws {
        let source = SourceText(data: Data("one\r\ntwo\nthree\r\nfour\nfive\n".utf8))
        let edited = "ONE\ntwo\nthree\nfour\nFIVE\n"
        #expect(try source.encode(edited) == Data("ONE\ntwo\nthree\r\nfour\nFIVE\n".utf8))
    }

    @Test func insertedAndDeletedLinesDoNotShiftEndings() throws {
        let source = SourceText(data: Data("a\r\nb\nc\r\nd\ne\n".utf8))
        #expect(try source.encode("new\na\nc\nd\ne\n") == Data("new\na\r\nc\r\nd\ne\n".utf8))
    }

    @Test func aLargeMixedFileKeepsEveryUnchangedEndingAfterAFewEdits() throws {
        let lines = (0..<120_000).map { "line \($0 % 7 == 0 ? "same" : String($0))" }
        let endings = lines.indices.map { $0 % 3 == 0 ? "\r\n" : "\n" }
        let source = SourceText(data: Data(zip(lines, endings).map { $0 + $1 }.joined().utf8))
        var edited = lines
        edited[60_000] = "changed"
        edited.insert("inserted", at: 60_010)
        edited.remove(at: 60_020)
        var expected = zip(lines, endings).map { $0 + $1 }
        expected[60_000] = "changed\n"
        expected.insert("inserted\n", at: 60_010)
        expected.remove(at: 60_020)
        #expect(try source.encode(edited.map { $0 + "\n" }.joined()) == Data(expected.joined().utf8))
    }

    @Test func aMixedFileWithEveryLineChangedKeepsEachLinesEnding() throws {
        let endings = (0..<50_000).map { $0 % 3 == 0 ? "\r\n" : "\n" }
        let source = SourceText(data: Data(endings.enumerated().map { "line \($0.offset)" + $0.element }.joined().utf8))
        let edited = endings.indices.map { "LINE \($0)\n" }.joined()
        let expected = endings.enumerated().map { "LINE \($0.offset)" + $0.element }.joined()
        #expect(try source.encode(edited) == Data(expected.utf8))
    }

    @Test func aMixedFileWithManyLinesAddedUsesTheMostCommonEndingForChangedLines() throws {
        let endings = (0..<20_000).map { $0 % 3 == 0 ? "\n" : "\r\n" }
        let source = SourceText(data: Data(endings.enumerated().map { "line \($0.offset)" + $0.element }.joined().utf8))
        let edited = "first\n" + endings.indices.map { "LINE \($0)\n" }.joined() + "last\n"
        let expected = "first\r\n" + endings.indices.map { "LINE \($0)\r\n" }.joined() + "last\r\n"
        #expect(try source.encode(edited) == Data(expected.utf8))
    }

    @Test func identicalLinesAroundAnEditKeepTheirOwnEndings() throws {
        let endings = (0..<1_000).map { $0.isMultiple(of: 2) || $0.isMultiple(of: 7) ? "\r\n" : "\n" }
        let source = SourceText(data: Data(endings.map { "same" + $0 }.joined().utf8))
        var edited = Array(repeating: "same\n", count: 1_000)
        edited[500] = "other\n"
        var expected = endings.map { "same" + $0 }
        expected[500] = "other\r\n"
        #expect(try source.encode(edited.joined()) == Data(expected.joined().utf8))
    }

    @Test func newLinesUseTheMostCommonEnding() throws {
        let source = SourceText(data: Data("a\r\nb\r\nc\nd".utf8))
        #expect(try source.encode("a\nb\nc\nd\ne") == Data("a\r\nb\r\nc\nd\r\ne".utf8))
    }

    @Test func uniformEndingsApplyToEditedLines() throws {
        let crlf = SourceText(data: Data("a\r\nb\r\n".utf8))
        #expect(try crlf.encode("a\nx\nb") == Data("a\r\nx\r\nb".utf8))
        let lf = SourceText(data: Data("a\nb\n".utf8))
        #expect(try lf.encode("a\nx\nb") == Data("a\nx\nb".utf8))
    }

    @Test(arguments: ["", "a"])
    func fileWithoutEndingsGetsLineFeeds(_ s: String) throws {
        let source = SourceText(data: Data(s.utf8))
        #expect(try source.encode("a\nb\n") == Data("a\nb\n".utf8))
    }

    @Test func loneCarriageReturnIsAnOrdinaryCharacter() throws {
        let source = SourceText(data: Data("a\rb\r\nc\r\r\nd\n".utf8))
        #expect(Array(source.text.utf8) == Array("a\rb\nc\r\nd\n".utf8))
        #expect(try source.encode("a\rb\nc\r\nD\n") == Data("a\rb\r\nc\r\r\nD\r\n".utf8))
    }

    @Test func canonicallyEquivalentEditIsWritten() throws {
        let source = SourceText(data: Data("\u{E9}\n".utf8))
        #expect(try source.encode("e\u{301}\n") == Data([0x65, 0xCC, 0x81, 0x0A]))
    }

    @Test func utf8ByteOrderMarkIsHiddenAndKept() throws {
        let source = SourceText(data: Data([0xEF, 0xBB, 0xBF, 0x61, 0x0A]))
        #expect(Array(source.text.utf8) == [0x61, 0x0A])
        #expect(try source.encode("b\n") == Data([0xEF, 0xBB, 0xBF, 0x62, 0x0A]))
    }

    @Test func utf16LittleEndianKeepsEncodingAndMark() throws {
        let data = Data([0xFF, 0xFE, 0xE9, 0x00, 0x0D, 0x00, 0x0A, 0x00, 0x3D, 0xD8, 0x00, 0xDE])
        let source = SourceText(data: data)
        #expect(Array(source.text.utf16) == [0xE9, 0x0A, 0xD83D, 0xDE00])
        #expect(try source.encode(source.text) == data)
        #expect(try source.encode("日\nb") == Data([0xFF, 0xFE, 0xE5, 0x65, 0x0D, 0x00, 0x0A, 0x00, 0x62, 0x00]))
    }

    @Test func utf16BigEndianKeepsEncodingAndMark() throws {
        let data = Data([0xFE, 0xFF, 0x00, 0xE9, 0x00, 0x0D, 0x00, 0x0A, 0xD8, 0x3D, 0xDE, 0x00])
        let source = SourceText(data: data)
        #expect(Array(source.text.utf16) == [0xE9, 0x0A, 0xD83D, 0xDE00])
        #expect(try source.encode(source.text) == data)
        #expect(try source.encode("日\nb") == Data([0xFE, 0xFF, 0x65, 0xE5, 0x00, 0x0D, 0x00, 0x0A, 0x00, 0x62]))
    }

    @Test func windows1252KeepsEncoding() throws {
        let source = SourceText(data: Data([0x63, 0x61, 0x66, 0xE9]))
        #expect(source.text == "café")
        #expect(try source.encode("cafés") == Data([0x63, 0x61, 0x66, 0xE9, 0x73]))
        #expect(throws: SourceTextError.notRepresentable) { try source.encode("日本") }
    }

    @Test func latin1DecodesBytesWindows1252LeavesUndefined() throws {
        let source = SourceText(data: Data([0x81, 0xE9, 0x0D, 0x0A]))
        #expect(source.text == "\u{81}é\n")
        #expect(try source.encode("é\n") == Data([0xE9, 0x0D, 0x0A]))
        #expect(throws: SourceTextError.notRepresentable) { try source.encode("“\n") }
    }

    @Test func convertingToUTF8KeepsLineEndingsAndOnlyAUTF8Mark() throws {
        let windows = SourceText(data: Data([0x63, 0x61, 0x66, 0xE9, 0x0D, 0x0A]))
        #expect(throws: SourceTextError.self) { try windows.encode("café😀\n") }
        #expect(try windows.convertedToUTF8().encode("café😀\n") == Data("café😀\r\n".utf8))
        let utf16 = SourceText(data: Data([0xFF, 0xFE, 0x61, 0x00, 0x0D, 0x00, 0x0A, 0x00]))
        #expect(try utf16.convertedToUTF8().encode("ab\n") == Data("ab\r\n".utf8))
        let marked = SourceText(data: Data([0xEF, 0xBB, 0xBF, 0x61]))
        #expect(try marked.convertedToUTF8().encode("ab") == Data([0xEF, 0xBB, 0xBF, 0x61, 0x62]))
    }

    @Test func dataSliceDecodes() {
        #expect(SourceText(data: Data("xxab\n".utf8).dropFirst(2)).text == "ab\n")
    }
}
