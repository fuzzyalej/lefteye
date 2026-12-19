@MainActor public final class PageModel {
    private(set) var page: Page
    private var version = 0
    private var latestParse: Parse?

    struct Parse {
        let task: Task<Page?, Never>
        let version: Int
    }

    public var source: String { page.buffer.text }
    public var blocks: [RenderedBlock] { page.blocks }
    public var activeIndex: Int? { page.activeIndex }
    public var cursor: Int? { page.cursor }
    public var editCount: Int { version }

    public init(source: String) {
        page = Page(source)
    }

    public func activate(at sourceOffset: Int?) -> [PageChange] {
        page.activate(at: sourceOffset)
    }

    public func apply(_ edits: [SourceEdit], cursor: Int?) -> EditResult {
        version += edits.isEmpty ? 0 : 1
        return page.apply(edits, cursor: cursor)
    }

    public func restore(_ inverse: [SourceEdit], cursor: Int?) -> EditResult {
        version += inverse.isEmpty ? 0 : 1
        return page.apply(inverse, cursor: cursor, keepingLineEndings: true)
    }

    public func reparse(beforeAdopting prepare: () -> Void = {}) async -> [PageChange] {
        await finish(startParse(), beforeAdopting: prepare)
    }

    var holdsParse: Bool { latestParse != nil }

    func startParse() -> Parse {
        let snapshot = page
        if let latestParse, latestParse.version != version { latestParse.task.cancel() }
        let parse = Parse(task: Task.detached(priority: .userInitiated) { snapshot.reparsedUnlessCancelled() }, version: version)
        latestParse = parse
        return parse
    }

    func finish(_ parse: Parse, beforeAdopting prepare: () -> Void = {}) async -> [PageChange] {
        let parsed = await parse.task.value
        if latestParse?.task == parse.task { latestParse = nil }
        guard let parsed, parse.version == version else { return [] }
        prepare()
        return page.adopt(parsed)
    }

    public func position(forSource offset: Int) -> DisplayPosition? {
        guard let index = page.block(at: offset) else { return nil }
        let block = page.blocks[index]
        return DisplayPosition(block: index, offset: block.map.display(forSource: offset - block.block.range.lowerBound))
    }

    public func edits(
        replacing start: DisplayPosition, _ end: DisplayPosition, with text: String
    ) -> (edits: [SourceEdit], cursor: Int) {
        SelectionEditor.edits(in: page, replacing: start, end, with: text)
    }

    public func markdown(from start: DisplayPosition, to end: DisplayPosition) -> String {
        SelectedMarkdown(page, from: start, to: end).text
    }
}
