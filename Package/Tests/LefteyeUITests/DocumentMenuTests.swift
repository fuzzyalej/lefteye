import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct DocumentMenuTests {
    @Test func aNewDocumentIsAnEmptyMarkdownPage() throws {
        let document = MarkdownDocument()
        document.fileType = MarkdownDocument.markdownType
        document.makeWindowControllers()
        defer { document.close() }
        let controller = try #require(document.windowControllers.first?.contentViewController as? PageViewController)
        #expect(document.fileURL == nil)
        #expect(document.model.source.isEmpty)
        controller.textView.insertText("# Notes", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(try document.data(ofType: MarkdownDocument.markdownType) == Data("# Notes".utf8))
    }

    @Test func printingAndPageSetupAreAvailable() throws {
        let document = MarkdownDocument()
        let print = NSMenuItem(title: "Print…", action: #selector(NSDocument.printDocument(_:)), keyEquivalent: "p")
        let pageSetup = NSMenuItem(title: "Page Setup…", action: #selector(NSDocument.runPageLayout(_:)), keyEquivalent: "P")
        #expect(document.validateUserInterfaceItem(print))
        #expect(document.validateUserInterfaceItem(pageSetup))
    }

    @Test func helpOpensTheReadme() {
        let help = HelpLink()
        var opened: [URL] = []
        help.openURL = { opened.append($0) }
        help.showLefteyeHelp(nil)
        #expect(opened.map(\.absoluteString) == ["https://github.com/fuzzyalej/lefteye#readme"])
    }
}
