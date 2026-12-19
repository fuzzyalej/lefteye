import AppKit
import LefteyeCore

struct MainActorResult<Value>: @unchecked Sendable {
    let value: Value
}

func onMain<Value>(_ body: @MainActor () -> Value) -> Value {
    MainActor.assumeIsolated { MainActorResult(value: body()) }.value
}

class PageElement: NSAccessibilityElement, NSAccessibilityElementProtocol {
    struct Key: Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            case checkbox
            case link(String)
            case object(ObjectIdentifier)
            case inlineImage(ObjectIdentifier)
            case htmlImage(ObjectIdentifier, Int)
        }

        let kind: Kind
        let location: Int
    }

    let key: Key
    weak var owner: PageAccessibility?

    init(key: Key, owner: PageAccessibility, parent: NSView, role: NSAccessibility.Role) {
        self.key = key
        self.owner = owner
        super.init()
        setAccessibilityRole(role)
        setAccessibilityParent(parent)
    }

    var location: Int { key.location }

    override func accessibilityIdentifier() -> String {
        super.accessibilityIdentifier() ?? ""
    }

    override func accessibilityFrame() -> NSRect {
        let owner = owner
        let key = key
        return onMain { owner?.screenFrame(of: key) ?? .zero }
    }
}

final class CheckboxElement: PageElement {
    override func accessibilityValue() -> Any? {
        let owner = owner
        let location = location
        return onMain { owner?.checkboxValue(at: location).map { NSNumber(value: $0 ? 1 : 0) } }
    }

    override func accessibilityLabel() -> String? {
        let owner = owner
        let location = location
        return onMain { owner?.checkboxLabel(at: location) }
    }

    override func accessibilityPerformPress() -> Bool {
        let owner = owner
        let location = location
        return onMain { owner?.toggleTask(at: location) ?? false }
    }
}

final class LinkElement: PageElement {
    override func accessibilityLabel() -> String? {
        let owner = owner
        let key = key
        return onMain { owner?.linkLabel(key) }
    }

    override func accessibilityURL() -> URL? {
        let owner = owner
        let key = key
        return onMain { owner?.linkURL(key) }
    }

    override func accessibilityPerformPress() -> Bool {
        let owner = owner
        let key = key
        return onMain { owner?.openLink(key) ?? false }
    }
}

final class TableElement: PageElement {
    let texts: [[String]]
    private(set) var rows: [TableRowElement] = []
    private(set) var columns: [TableColumnElement] = []

    init(key: Key, owner: PageAccessibility, parent: NSView, texts: [[String]]) {
        self.texts = texts
        super.init(key: key, owner: owner, parent: parent, role: .table)
        setAccessibilityLabel("Table")
        rows = texts.indices.map { TableRowElement(table: self, index: $0) }
        columns = (0..<(texts.first?.count ?? 0)).map { TableColumnElement(table: self, index: $0) }
        setAccessibilityRows(rows)
        setAccessibilityVisibleRows(rows)
        setAccessibilityColumns(columns)
        setAccessibilityVisibleColumns(columns)
        setAccessibilityChildren(rows)
        setAccessibilityColumnHeaderUIElements(header)
        setAccessibilityVisibleCells(rows.flatMap(\.cells))
        setAccessibilityRowCount(rows.count)
        setAccessibilityColumnCount(columns.count)
    }

    var cells: [TableCellElement] { rows.flatMap(\.cells) }
    var header: [TableCellElement] { rows.first?.cells ?? [] }

    override func accessibilityCell(forColumn column: Int, row: Int) -> Any? {
        guard rows.indices.contains(row), rows[row].cells.indices.contains(column) else { return nil }
        return rows[row].cells[column]
    }

    func cellFrame(row: Int, column: Int) -> NSRect {
        let owner = owner
        let key = key
        return onMain { owner?.screenFrame(ofCellInTable: key, row: row, column: column) ?? .zero }
    }
}

final class TableRowElement: NSAccessibilityElement {
    private(set) var cells: [TableCellElement] = []

    init(table: TableElement, index: Int) {
        super.init()
        setAccessibilityRole(.row)
        setAccessibilityParent(table)
        setAccessibilityIndex(index)
        cells = table.texts[index].indices.map { TableCellElement(table: table, row: self, index: index, column: $0) }
        setAccessibilityChildren(cells)
    }

    override func accessibilityFrame() -> NSRect {
        cells.map { $0.accessibilityFrame() }.reduce(NSRect.null) { $0.union($1) }
    }
}

final class TableColumnElement: NSAccessibilityElement {
    private weak var table: TableElement?
    private let index: Int

    init(table: TableElement, index: Int) {
        self.table = table
        self.index = index
        super.init()
        setAccessibilityRole(.column)
        setAccessibilityParent(table)
        setAccessibilityIndex(index)
    }

    private var cells: [TableCellElement] {
        table?.rows.compactMap { $0.cells.indices.contains(index) ? $0.cells[index] : nil } ?? []
    }

    override func accessibilityChildren() -> [Any]? { cells }

    override func accessibilityFrame() -> NSRect {
        cells.map { $0.accessibilityFrame() }.reduce(NSRect.null) { $0.union($1) }
    }
}

final class TableCellElement: NSAccessibilityElement {
    let text: TextElement
    private weak var table: TableElement?
    private let row: Int
    private let column: Int

    init(table: TableElement, row parent: TableRowElement, index row: Int, column: Int) {
        self.table = table
        self.row = row
        self.column = column
        text = TextElement(table.texts[row][column])
        super.init()
        setAccessibilityRole(.cell)
        setAccessibilityParent(parent)
        setAccessibilityRowIndexRange(NSRange(location: row, length: 1))
        setAccessibilityColumnIndexRange(NSRange(location: column, length: 1))
        setAccessibilityChildren([text])
        text.setAccessibilityParent(self)
        text.container = self
    }

    var spokenText: String { text.value }

    override func accessibilityColumnHeaderUIElements() -> [Any]? {
        guard row > 0, let header = table?.header, header.indices.contains(column) else { return nil }
        return [header[column]]
    }

    override func accessibilityFrame() -> NSRect {
        table?.cellFrame(row: row, column: column) ?? .zero
    }
}

final class TextElement: NSAccessibilityElement {
    let value: String
    weak var container: NSAccessibilityElement?

    init(_ value: String, label: String? = nil) {
        self.value = value
        super.init()
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(label)
    }

    override func accessibilityValue() -> Any? { value }
    override func accessibilityFrame() -> NSRect { container?.accessibilityFrame() ?? .zero }
}

final class FrontMatterElement: PageElement {
    private(set) var items: [TextElement] = []

    init(key: Key, owner: PageAccessibility, parent: NSView, pairs: [(label: String, value: String)]) {
        super.init(key: key, owner: owner, parent: parent, role: .group)
        setAccessibilityLabel("Front matter")
        items = pairs.map { TextElement($0.value, label: $0.label.isEmpty ? nil : $0.label) }
        for item in items {
            item.setAccessibilityParent(self)
            item.container = self
        }
        setAccessibilityChildren(items)
    }
}

final class ImageElement: PageElement {
    enum Press: Sendable {
        case one, all
    }

    let source: String
    let alt: String
    let press: Press
    private lazy var loadAction = [NSAccessibilityCustomAction(name: "Load image", target: self, selector: #selector(load))]

    init(key: Key, owner: PageAccessibility, parent: NSView, source: String, alt: String, press: Press) {
        self.source = source
        self.alt = alt
        self.press = press
        super.init(key: key, owner: owner, parent: parent, role: .image)
    }

    override func accessibilityLabel() -> String? {
        let owner = owner
        let source = source
        let name = alt.isEmpty ? "Image" : alt
        return onMain {
            guard let note = owner?.imageState(of: source).spokenNote else { return name }
            return "\(name), \(note)"
        }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        isLoadable ? loadAction : []
    }

    override func accessibilityPerformPress() -> Bool {
        load()
    }

    private var isLoadable: Bool {
        let owner = owner
        let key = key
        let source = source
        return onMain { owner?.isCurrent(key) == true && owner?.imageState(of: source).isClickable == true }
    }

    @objc private func load() -> Bool {
        guard isLoadable else { return false }
        let owner = owner
        let sources = press == .one ? [source] : nil
        onMain { owner?.loadImages(sources) }
        return true
    }
}

extension ImageState {
    var spokenNote: String? {
        switch self {
        case .ready: nil
        case .missing: "missing"
        case .remote(let host, let phase):
            switch phase {
            case .waiting: host.isEmpty ? "not loaded" : "not loaded, from \(host)"
            case .loading: "loading"
            case .failed: "couldn’t load"
            }
        }
    }
}

extension ImageContent {
    var altText: String { caption.text.string.trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension FrontMatterContent {
    var pairs: [(label: String, value: String)] {
        items.map { ($0.labelSource.text, $0.valueSource.text) }
    }
}

extension CodeContent {
    var plainText: String { lines.map(\.text.string).joined(separator: "\n") }
}

extension TableContent {
    var spokenTexts: [[String]] {
        rows.map { row in row.cells.map(\.spokenText) }
    }
}

extension TableContent.Cell {
    var spokenText: String {
        var spoken = ""
        text.text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.text.length)) { value, run, _ in
            let piece = text.text.attributedSubstring(from: run).string
            guard let image = value as? InlineImage else { return spoken += piece }
            spoken += piece.replacingOccurrences(of: "\u{FFFC}", with: image.key.alt.isEmpty ? "image" : image.key.alt)
        }
        return spoken.replacingOccurrences(of: "\u{2028}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
