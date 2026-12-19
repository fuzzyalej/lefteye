import AppKit
import Testing

@MainActor
struct MainMenuTests {
    @Test func fileMenuHasNoPrintItem() throws {
        let file = try #require(MainMenu.make().items.first { $0.submenu?.title == "File" }?.submenu)
        #expect(!file.items.contains { $0.title.hasPrefix("Print") })
        #expect(!file.items.contains { $0.action == #selector(NSDocument.printDocument(_:)) })
        #expect(!file.items.contains { $0.keyEquivalent == "p" })
    }
}
