import AppKit
import Testing
import UniformTypeIdentifiers

@testable import LefteyeUI

@MainActor @Suite(.serialized) struct DocumentControllerTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentControllerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func file(_ name: String, _ bytes: [UInt8]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    @Test func markdownAcceptsPlainText() {
        #expect(MarkdownDocument.readableTypes == ["net.daringfireball.markdown", "public.plain-text"])
        #expect(MarkdownDocument.canRead(type: "net.daringfireball.markdown"))
        #expect(MarkdownDocument.canRead(type: "public.plain-text"))
        #expect(MarkdownDocument.canRead(type: UTType.utf8PlainText.identifier))
        #expect(MarkdownDocument.canRead(type: UTType.swiftSource.identifier))
        #expect(!MarkdownDocument.canRead(type: UTType.png.identifier))
        #expect(!MarkdownDocument.canRead(type: UTType.data.identifier))
    }

    @Test func readsPlainTextAsMarkdown() throws {
        let document = MarkdownDocument()
        try document.read(from: Data("# Notes\n\ntext".utf8), ofType: "public.plain-text")
        #expect(document.model.blocks.map(\.text) == ["Notes", "text"])
    }

    @Test func textFileWithoutExtensionIsPlainText() throws {
        let readme = try file("README", Array("# Read me\n".utf8))
        #expect(try DocumentController.contentType(of: readme) == "public.plain-text")
    }

    @Test func textFileWithUnknownExtensionIsPlainText() throws {
        let notes = try file("notes.lefteye-unknown", Array("words".utf8))
        #expect(try DocumentController.contentType(of: notes) == "public.plain-text")
    }

    @Test func readableTypeIsKept() throws {
        let notes = try file("notes.txt", Array("words".utf8))
        #expect(try DocumentController.contentType(of: notes) == UTType.plainText.identifier)
    }

    @Test func binaryFileKeepsItsOwnType() throws {
        let blob = try file("blob", [0x89, 0x50, 0x4E, 0x47, 0, 0])
        let type = try DocumentController.contentType(of: blob)
        #expect(type != "public.plain-text")
        #expect(!MarkdownDocument.canRead(type: type))
    }

    @Test func missingFileThrows() {
        #expect(throws: (any Error).self) {
            try DocumentController.contentType(of: folder.appendingPathComponent("gone"))
        }
    }
}
