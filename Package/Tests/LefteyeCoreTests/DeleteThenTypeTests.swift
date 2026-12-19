import Foundation
import Testing

@testable import LefteyeCore

@MainActor private struct Typing {
    static let text = "Zed"

    let model: PageModel

    init(_ source: String, active: Int? = nil) {
        model = PageModel(source: source)
        _ = model.activate(at: active)
    }

    func replace(_ start: Place, _ end: Place, with text: String) -> Int {
        let places = [start, end].map { DisplayPosition(block: $0.block, offset: $0.offset) }
        let result = model.edits(replacing: places[0], places[1], with: text)
        _ = model.apply(result.edits, cursor: result.cursor)
        return result.cursor
    }

    func type(_ text: String = Typing.text) {
        let cursor = model.cursor ?? 0
        let place = model.position(forSource: cursor) ?? DisplayPosition(block: 0, offset: 0)
        let result = model.edits(replacing: place, place, with: text)
        _ = model.apply(result.edits, cursor: result.cursor)
    }

    static func shape(of source: String) -> [String] {
        PageModel(source: source).blocks.filter { !$0.isBlankLine }.map { "\($0.block.kind) \($0.block.containers) \($0.text.debugDescription)" }
    }
}

@MainActor private func typedOver(_ source: String, _ start: Place, _ end: Place, active: Int? = nil) -> String {
    let typing = Typing(source, active: active)
    _ = typing.replace(start, end, with: Typing.text)
    return typing.model.source
}

@MainActor private func deletedThenTyped(_ source: String, _ start: Place, _ end: Place, active: Int? = nil) -> (deleted: String, typed: String) {
    let typing = Typing(source, active: active)
    _ = typing.replace(start, end, with: "")
    let deleted = typing.model.source
    typing.type()
    return (deleted, typing.model.source)
}

@MainActor private func texts(_ source: String) -> [String] {
    PageModel(source: source).blocks.filter { !$0.isBlankLine && !$0.text.isEmpty }.map(\.text)
}

@MainActor @Suite struct TypingOnABlankCalloutLineTests {
    @Test func typingAfterTheHeaderKeepsTheParagraphBelowApart() {
        let typing = Typing("> [!NOTE]\n>\n> two", active: 11)
        typing.type()
        #expect(typing.model.source == "> [!NOTE]\n>\n> Zed\n>\n> two")
        #expect(texts(typing.model.source) == ["Zed", "two"])
    }

    @Test func typingOnTheSecondBlankLineKeepsTheParagraphBelowApart() {
        let typing = Typing("> [!WARNING]\n>\n>\n> two", active: 16)
        typing.type()
        let blocks = PageModel(source: typing.model.source).blocks.filter { !$0.text.isEmpty }
        #expect(blocks.map(\.text) == ["Zed", "two"])
        #expect(blocks.allSatisfy { $0.block.containers == [.callout(.warning)] })
    }

    @Test func retypingTheFirstCalloutParagraphKeepsTheParagraphBelowApart() {
        let source = "> [!NOTE]\n> one\n>\n> two"
        let result = deletedThenTyped(source, (0, 12), (1, 0), active: 0)
        #expect(result.deleted == "> [!NOTE]\n> \n>\n> two")
        #expect(texts(result.typed) == ["Zed", "two"])
        #expect(Typing.shape(of: result.typed) == Typing.shape(of: typedOver(source, (0, 12), (1, 0), active: 0)))
    }
}

@MainActor @Suite struct SelectAllFromAnActiveFirstBlockTests {
    @Test(arguments: ["# Notes\n\n- milk\n- ", "# Notes\n\n- [ ] milk\n- [ ] ", "Intro\n\n> quoted\n>", "Intro\n\n#", "Intro\n\n> [!NOTE]"])
    func emptiesTheFile(source: String) {
        let typing = Typing(source, active: 0)
        let last = typing.model.blocks.count - 1
        let cursor = typing.replace((0, 0), (last, typing.model.blocks[last].text.utf16.count), with: "")
        #expect(typing.model.source == "")
        #expect(cursor == 0)
        typing.type()
        #expect(typing.model.source == "Zed")
    }

    @Test func typingOverGivesOnlyTheText() {
        let typing = Typing("# Notes\n\n- milk\n- ", active: 0)
        _ = typing.replace((0, 0), (2, 0), with: "Hello")
        #expect(typing.model.source == "Hello")
    }
}

@MainActor @Suite struct EmptyingLooseItemsFromAnActiveMarkerTests {
    @Test(arguments: [
        ("- a\n\n- b\n\n    more\n\n- d", ["Zed", "more", "d"]),
        ("- a\n\n- b\n\n    2. c\n\n- d", ["Zed", "c", "d"]),
    ])
    func retypingEqualsTypingOver(source: String, expected: [String]) {
        let result = deletedThenTyped(source, (0, 0), (1, 1), active: 0)
        #expect(texts(result.typed) == expected)
        #expect(Typing.shape(of: result.typed) == Typing.shape(of: typedOver(source, (0, 0), (1, 1), active: 0)))
    }
}

@MainActor @Suite struct SelectingThroughTheClosingFenceTests {
    private static let source = "Intro\n\n```swift\nlet x = 1\n```\n\nAfter"

    @Test(arguments: [(9, "", "Intro\n\n```swift\n\n```\n\nAfter", 16), (13, "y", "Intro\n\n```swift\nlet y\n```\n\nAfter", 21)])
    func keepsTheClosingFence(start: Int, text: String, expected: String, cursor: Int) {
        let typing = Typing(Self.source, active: 7)
        let end = typing.model.blocks[1].text.utf16.count
        #expect(typing.replace((1, start), (1, end), with: text) == cursor)
        #expect(typing.model.source == expected)
    }
}

@MainActor @Suite struct BlocksBelowAnEmptiedStepTests {
    @Test func paragraphOfTheLastItemStaysApartAfterTyping() {
        let source = "- a\n\n- b\n\n  more\n\n- d"
        let result = deletedThenTyped(source, (0, 0), (1, 1))
        #expect(texts(result.typed) == ["Zed", "more", "d"])
        #expect(Typing.shape(of: result.typed) == Typing.shape(of: typedOver(source, (0, 0), (1, 1))))
    }

    @Test func linkDefinitionKeepsItsIndentation() {
        let source = "- one\n\n  [a]: http://x\n- two"
        let result = deletedThenTyped(source, (0, 0), (0, 3))
        #expect(result.deleted == "- \n\n  [a]: http://x\n- two")
        #expect(Typing.shape(of: result.typed) == Typing.shape(of: typedOver(source, (0, 0), (0, 3))))
    }
}

@MainActor @Suite struct PrefixesOfActiveBlocksTests {
    @Test func selectionFromInsideAnActiveMarkerKeepsTheMarker() {
        let typing = Typing("- a\n\n    - kiwi and lime\n\n    - bold plum", active: 5)
        _ = typing.replace((1, 5), (2, 1), with: "")
        #expect(typing.model.source == "- a\n\n    - old plum")
    }

    @Test func typingOnAnActiveBlankLineKeepsTheItemBelow() {
        let source = "> - [ ] apple\n>\n>   - [ ] a fig\n>\n>       1. apple\n>\n>          kiwi and lime\n>\n>\n>     -  [ ] long text\n>        in two lines"
        let typing = Typing(source, active: 81)
        typing.type()
        #expect(texts(typing.model.source) == ["apple", "a fig", "apple", "kiwi and lime", "Zed", "long text in two lines"])
    }

    @Test func typingOverTwoCalloutsKeepsTheTextBelowApart() {
        let source = "> [!NOTE]\n>\n> fig\n>\n> pear\n\n- plum\n\n  > [!WARNING]\n  >\n  > kiwi"
        #expect(texts(typedOver(source, (3, 0), (7, 0))) == ["fig", "Zed", "kiwi"])
    }
}

@MainActor private func containers(of text: String, in source: String) -> [Block.Container]? {
    PageModel(source: source).blocks.first { $0.text == text }?.block.containers
}

struct HeaderRow: Sendable {
    let source: String
    let active: Int
    let end: Place
    let deleted: String
    let header: String
    let text: String
    let containers: [Block.Container]
}

let headerRows = [
    HeaderRow(source: "Intro\n\n> [!WARNING]\n>\n> body", active: 7, end: (1, 1), deleted: "> [!WARNING]\n>\n> body", header: "[!WARNING]", text: "body", containers: [.callout(.warning)]),
    HeaderRow(source: "- a\n- b\n\n  > [!WARNING]\n  >\n  > body", active: 9, end: (2, 1), deleted: "> [!WARNING]\n  >\n  > body", header: "[!WARNING]", text: "body", containers: [.callout(.warning)]),
    HeaderRow(source: "- a\n- b\n\n  > [!WARNING]\n  >\n  > body", active: 9, end: (2, 2), deleted: "> [!WARNING]\n  >\n  > body", header: "[!WARNING]", text: "body", containers: [.callout(.warning)]),
    HeaderRow(source: "- a\n- b\n\n  > [!WARNING]\n  >\n  > body", active: 9, end: (2, 3), deleted: "> [!WARNING]\n  >\n  > body", header: "[!WARNING]", text: "body", containers: [.callout(.warning)]),
    HeaderRow(source: "Para\n\n> [!TIP]\n> - item", active: 6, end: (1, 1), deleted: "> [!TIP]\n> - item", header: "[!TIP]", text: "item", containers: [.callout(.tip), .bullet(first: true)]),
    HeaderRow(source: "> a\n>\n> > [!NOTE]\n> >\n> > body", active: 6, end: (2, 1), deleted: "> > [!NOTE]\n> >\n> > body", header: "[!NOTE]", text: "body", containers: [.quote, .callout(.note)]),
]

@MainActor @Suite struct SelectionsEndingInAnActiveCalloutHeaderTests {
    @Test(arguments: headerRows)
    func deletingKeepsTheHeader(row: HeaderRow) {
        let typing = Typing(row.source, active: row.active)
        _ = typing.replace((0, 0), row.end, with: "")
        #expect(typing.model.source == row.deleted)
        #expect(containers(of: row.text, in: typing.model.source) == row.containers)
    }

    @Test(arguments: headerRows)
    func typingAfterDeletingKeepsTheHeader(row: HeaderRow) {
        let result = deletedThenTyped(row.source, (0, 0), row.end, active: row.active)
        #expect(result.typed.contains(row.header))
        #expect(result.typed.contains("Zed"))
        #expect(texts(result.typed).last == row.text)
    }

    @Test(arguments: headerRows)
    func typingOverKeepsTheHeader(row: HeaderRow) {
        let typed = typedOver(row.source, (0, 0), row.end, active: row.active)
        #expect(typed.contains(row.header))
        #expect(typed.contains("Zed"))
        #expect(texts(typed).last == row.text)
    }
}

@MainActor @Suite struct SelectionsStartingInAnActiveCalloutHeaderTests {
    private static let source = "> [!WARNING]\n>\n> body\n\nNext"

    @Test(arguments: [1, 2])
    func deletingRemovesTheSelectedHeader(start: Int) {
        let typing = Typing(Self.source, active: 0)
        _ = typing.replace((0, start), (3, 2), with: "")
        #expect(typing.model.source == "> xt")
    }

    @Test(arguments: [1, 2])
    func typingAfterDeletingRemovesTheSelectedHeader(start: Int) {
        #expect(deletedThenTyped(Self.source, (0, start), (3, 2), active: 0).typed == "> Zedxt")
    }

    @Test(arguments: [1, 2])
    func typingOverRemovesTheSelectedHeader(start: Int) {
        #expect(typedOver(Self.source, (0, start), (3, 2), active: 0) == "> Zedxt")
    }
}

@MainActor @Suite struct SelectionsStartingAfterAnActiveCalloutHeaderTests {
    private static let source = "> [!NOTE]\n> body\n\nNext"

    @Test(arguments: [9, 10, 11])
    func deletingKeepsTheCallout(start: Int) {
        let typing = Typing(Self.source, active: 0)
        _ = typing.replace((0, start), (1, 2), with: "")
        #expect(typing.model.source == "> [!NOTE]\n> xt")
    }

    @Test(arguments: [9, 10, 11])
    func typingOverKeepsTheCallout(start: Int) {
        #expect(typedOver(Self.source, (0, start), (1, 2), active: 0) == "> [!NOTE]\n> Zedxt")
    }

    @Test(arguments: [9, 10, 11])
    func typingAfterDeletingKeepsTheCallout(start: Int) {
        let result = deletedThenTyped(Self.source, (0, start), (1, 2), active: 0)
        #expect(result.typed == "> [!NOTE]\n> Zedxt")
        #expect(PageModel(source: result.typed).blocks.map(\.block) == PageModel(source: typedOver(Self.source, (0, start), (1, 2), active: 0)).blocks.map(\.block))
    }
}
