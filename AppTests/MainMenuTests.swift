import AppKit
import Testing

@MainActor
struct MainMenuTests {
    @Test func fileMenuEndsWithPageSetupAndPrint() throws {
        let file = try #require(MainMenu.make().items.first { $0.submenu?.title == "File" }?.submenu)
        let items = file.items.suffix(3)
        #expect(items.first?.isSeparatorItem == true)
        let pageSetup = try #require(items.dropFirst().first)
        #expect(pageSetup.title == "Page Setup…")
        #expect(pageSetup.action == #selector(NSDocument.runPageLayout(_:)))
        #expect(pageSetup.keyEquivalent == "P")
        #expect(pageSetup.keyEquivalentModifierMask == .command)
        let print = try #require(items.last)
        #expect(print.title == "Print…")
        #expect(print.action == #selector(NSDocument.printDocument(_:)))
        #expect(print.keyEquivalent == "p")
        #expect(print.keyEquivalentModifierMask == .command)
    }
}
