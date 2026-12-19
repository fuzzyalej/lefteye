import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
struct MenuValidationTests {
    static let findActions: [NSTextFinder.Action] = [.showFindInterface, .showReplaceInterface, .nextMatch, .previousMatch, .setSearchString]

    @Test func oneValidationCoversFormatFindAndSearchMarkdownSource() throws {
        let page = EditingPage("some **strong** words\n\n- [ ] task\n")
        defer { page.finish() }
        let view = page.textView
        let finder = try #require(view.finder)
        let format = WritingMenu.make().items.filter { !$0.isSeparatorItem }
        #expect(format.map(\.title) == ["Bold", "Italic", "Link", "Toggle Checkbox"])
        for item in format { #expect(view.validateUserInterfaceItem(item), "\(item.title)") }
        for selector in [#selector(NSTextView.performTextFinderAction(_:)), #selector(NSTextView.performFindPanelAction(_:))] {
            for action in Self.findActions {
                let item = NSMenuItem(title: "", action: selector, keyEquivalent: "")
                item.tag = action.rawValue
                #expect(view.validateUserInterfaceItem(item) == finder.validate(action), "\(selector) \(action.rawValue)")
            }
        }
        let showFind = NSMenuItem(title: "", action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: "")
        showFind.tag = NSTextFinder.Action.showFindInterface.rawValue
        #expect(view.validateUserInterfaceItem(showFind))
        let source = NSMenuItem(title: "Search Markdown Source", action: #selector(FindCommands.toggleSearchingMarkdownSource(_:)), keyEquivalent: "")
        let validator = sequence(first: view as NSResponder, next: \.nextResponder).first { $0.responds(to: source.action) }
        #expect(validator === page.open.controller)
        #expect(page.open.controller.validateMenuItem(source))
        #expect(source.state == (finder.searchesSource ? .on : .off))
        page.caret(atSource: 2)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        for item in format { #expect(!view.validateUserInterfaceItem(item), "\(item.title) while composing") }
        #expect(view.validateUserInterfaceItem(showFind))
        view.unmarkText()
        for item in format { #expect(view.validateUserInterfaceItem(item), "\(item.title) after composing") }
        page.expectInStep()
    }
}
