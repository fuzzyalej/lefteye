import Testing

@testable import LefteyeCore

@MainActor @Suite struct PageLoadingTests {
    private static func document(_ name: String, bytes: Int = 60_000) throws -> String {
        let piece = try Fixture.text(name)
        var text = ""
        while text.utf8.count < bytes { text += piece + "\n\n" }
        return text
    }

    private static func open(_ source: String) -> PageModel {
        PageModel(opening: source, smallest: 8_000, head: 2_000, chunkLength: 4_000)
    }

    private static func loadAll(_ model: PageModel) async -> Int {
        var parts = 0
        while await model.prepareNextPart() {
            _ = model.appendNextPart()
            parts += 1
        }
        return parts
    }

    @Test(arguments: Fixture.names) func loadingInPartsGivesTheSameBlocksAsOneParse(name: String) async throws {
        let source = try Self.document(name)
        let model = Self.open(source)
        #expect(model.isLoading)
        #expect(model.source.utf16.count < source.utf16.count)
        #expect(model.wholeSource == source)
        let parts = await Self.loadAll(model)
        #expect(parts > 10)
        #expect(!model.isLoading)
        #expect(model.source == source)
        if model.loadedLinkDefinitions { _ = await model.reparse() }
        #expect(problem(comparing: model, to: fresh(model)) == nil)
    }

    @Test func smallFilesOpenWhole() throws {
        let source = try Fixture.text("agent-plan")
        #expect(!PageModel(opening: source).isLoading)
        #expect(!Self.open(String(source.prefix(7_000))).isLoading)
    }

    @Test func editsWhileLoadingKeepTheRestOfTheFile() async throws {
        let source = try Self.document("nested-lists")
        let model = Self.open(source)
        _ = model.apply([SourceEdit(range: 0..<0, replacement: "# Added\n\n")], cursor: 2)
        #expect(model.wholeSource == "# Added\n\n" + source)
        _ = await Self.loadAll(model)
        #expect(model.source == "# Added\n\n" + source)
        #expect(problem(comparing: model, to: fresh(model)) == nil)
    }

    @Test func eachPartAddsBlocksAtTheEnd() async throws {
        let source = try Self.document("tables")
        let model = Self.open(source)
        var blocks = model.blocks
        while await model.prepareNextPart() {
            let changes = try #require(model.appendNextPart())
            #expect(changes.allSatisfy { $0.replaced == blocks.count..<blocks.count })
            blocks = replay(changes, on: blocks)
        }
        #expect(blocks == model.blocks)
    }

    @Test func pausingKeepsTheWholeSource() async throws {
        let source = try Self.document("commonmark-spec")
        let model = Self.open(source)
        #expect(await model.prepareNextPart())
        _ = model.appendNextPart()
        model.pauseLoading()
        #expect(model.isLoading)
        #expect(model.wholeSource == source)
        _ = await Self.loadAll(model)
        #expect(model.source == source)
    }

    @Test func stoppingDropsTheRest() async throws {
        let source = try Self.document("agent-plan")
        let model = Self.open(source)
        let head = model.source
        model.stopLoading()
        #expect(!model.isLoading)
        #expect(!(await model.prepareNextPart()))
        #expect(model.wholeSource == head)
    }

    @Test func definitionsLaterInTheFileAskForAReparse() async throws {
        let body = try Self.document("agent-plan")
        let source = "See [the plan][plan].\n\n" + body + "\n\n[plan]: https://example.com/plan\n"
        let model = Self.open(source)
        _ = await Self.loadAll(model)
        #expect(model.loadedLinkDefinitions)
        _ = await model.reparse()
        #expect(problem(comparing: model, to: fresh(model)) == nil)
        #expect(model.blocks[0].linkDestinations == [Array("https://example.com/plan".utf8)])
    }
}
