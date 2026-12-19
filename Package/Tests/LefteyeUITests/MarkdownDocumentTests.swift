import AppKit
import Testing

@testable import LefteyeUI

@MainActor @Suite struct MarkdownDocumentTests {
    private static let type = "net.daringfireball.markdown"

    @Test func readsThroughSourceText() throws {
        let document = MarkdownDocument()
        try document.read(from: Data("\u{FEFF}# Hi\r\n\r\nthere".utf8), ofType: Self.type)
        #expect(document.model.source == "# Hi\n\nthere")
        #expect(document.model.blocks.map(\.text) == ["Hi", "there"])
    }

    @Test func refusesFilesThatAreNotText() {
        let document = MarkdownDocument()
        let error = #expect(throws: UnreadableFile.self) {
            try document.read(from: Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13, 0xFF, 0xD8]), ofType: Self.type)
        }
        #expect(error?.errorDescription == "This file isn’t text.")
    }

    @Test func theWindowBlendsIntoThePage() throws {
        let document = MarkdownDocument()
        try document.read(from: Data("# Hi".utf8), ofType: Self.type)
        document.makeWindowControllers()
        let window = try #require(document.windowControllers.first?.window)
        #expect(window.titlebarAppearsTransparent)
        #expect(window.toolbar == nil)
        #expect(window.styleMask.contains(.resizable))
        document.close()
    }
}

@MainActor @Suite struct PageSnapshotTests {
    @Test func writesAnImageAtRealSize() async throws {
        let data = try await PageSnapshot().png(of: "# Hi\n\nthere", title: "hi.md", mode: .dark)
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsWide == 1616)
        #expect(image.shows(Theme.plain.colors.dark[.page], at: CGPoint(x: 400, y: 60)))
    }
}
