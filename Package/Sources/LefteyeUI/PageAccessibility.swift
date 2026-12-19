import AppKit
import LefteyeCore

@MainActor
final class PageAccessibility: NSObject {
    struct Speech: Equatable {
        var prefix: [String] = []
        var notes: [String] = []
        var listIndex: Int?
        var listLevel: Int?
    }

    struct RotorItem {
        let location: Int
        let range: NSRange
        let label: String
        let element: (@MainActor () -> PageElement)?
    }

    enum RotorKind: CaseIterable {
        case headings, links, tables, images
    }

    private static let mostBlocksForAllChildren = 2_000
    private static let mostKeptElements = 5_000

    unowned let view: PageTextView
    var voiceOver: Bool?
    private var elements: [PageElement.Key: PageElement] = [:]
    private var generation = 0
    private var cachedChildren: (generation: Int, blocks: Range<Int>, elements: [PageElement])?
    private var searches: [RotorSearch] = []
    private(set) lazy var rotors: [NSAccessibilityCustomRotor] = makeRotors()

    init(view: PageTextView) {
        self.view = view
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(textDidChange), name: NSTextStorage.didProcessEditingNotification, object: view.page.storage.textStorage)
    }

    @objc private func textDidChange(_ notification: Notification) {
        generation += 1
    }

    var readsWithVoiceOver: Bool { voiceOver ?? NSWorkspace.shared.isVoiceOverEnabled }

    private var page: AttributedPage { view.page }
    private var blocks: [RenderedBlock] { view.model.blocks }
    private var text: NSTextStorage? { page.storage.textStorage }

    var isInStep: Bool { page.isInStep(withBlockCount: view.model.blocks.count) }

    func block(at location: Int) -> Int? {
        guard isInStep, let block = page.position(at: location)?.block, block < blocks.count else { return nil }
        return block
    }
}

extension PageAccessibility {
    func children() -> [PageElement] {
        guard isInStep else { return [] }
        let scope = childScope
        if let cached = cachedChildren, cached.generation == generation, cached.blocks == scope { return cached.elements }
        let isNewText = cachedChildren?.generation != generation
        let found = scope.flatMap { elements(inBlock: $0) }
        if isNewText || elements.count > Self.mostKeptElements {
            elements = Dictionary(found.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        }
        cachedChildren = (generation, scope, found)
        return found
    }

    func element(at point: NSPoint) -> Any? {
        let visible = view.viewportCharacters ?? NSRange(location: 0, length: text?.length ?? 0)
        let shown = children().filter { NSLocationInRange($0.location, visible) || $0.location == NSMaxRange(visible) }
        for element in shown where NSPointInRect(point, element.accessibilityFrame()) {
            guard let table = element as? TableElement else { return element }
            return table.cells.first { NSPointInRect(point, $0.accessibilityFrame()) }?.text ?? table
        }
        return nil
    }

    private var childScope: Range<Int> {
        let count = blocks.count
        guard count > Self.mostBlocksForAllChildren, let visible = view.viewportCharacters,
            let first = page.position(at: visible.location)?.block, let last = page.position(at: NSMaxRange(visible))?.block
        else { return 0..<count }
        return first..<min(count, last + 1)
    }

    private func elements(inBlock index: Int) -> [PageElement] {
        let rendered = blocks[index]
        let range = page.range(ofBlock: index)
        var found: [PageElement] = []
        if !rendered.isActive, rendered.block.task != nil {
            found.append(element(PageElement.Key(kind: .checkbox, location: range.location)) { CheckboxElement(key: $0, owner: self, parent: view, role: .checkBox) })
        }
        return found + inlineElements(in: range)
    }

    private func inlineElements(in range: NSRange) -> [PageElement] {
        guard let text, range.length > 0 else { return [] }
        var found: [(location: Int, element: PageElement)] = []
        text.enumerateAttribute(.linkDestination, in: range) { value, run, _ in
            guard let destination = value as? String else { return }
            let start = linkRange(at: run.location)?.location ?? run.location
            found.append((start, link(at: start, destination)))
        }
        for (location, element) in attachmentElements(in: range) { found.append((location, element)) }
        return found.sorted { $0.location < $1.location }.map(\.element)
    }

    private func attachmentElements(in range: NSRange) -> [(Int, PageElement)] {
        guard let text else { return [] }
        let characters = text.string as NSString
        var found: [(Int, PageElement)] = []
        text.enumerateAttribute(.attachment, in: range) { value, run, _ in
            for location in run.location..<NSMaxRange(run) where characters.character(at: location) == 0xFFFC {
                if let element = attachmentElement(value, at: location) { found.append((location, element)) }
            }
        }
        text.enumerateAttribute(.object, in: range) { value, run, _ in
            guard let object = value as? BlockAttachment, let content = object.content as? HTMLLinesContent else { return }
            for (index, image) in content.lines.flatMap({ $0 }).enumerated() {
                found.append((run.location, htmlImage(content, index, image, at: run.location)))
            }
        }
        return found
    }

    func attachmentElement(_ value: Any?, at location: Int) -> PageElement? {
        if let image = value as? InlineImage {
            let key = PageElement.Key(kind: .inlineImage(ObjectIdentifier(image)), location: location)
            return element(key) {
                ImageElement(key: $0, owner: self, parent: view, source: image.source, alt: image.key.alt, press: .all)
            }
        }
        guard let object = value as? BlockAttachment else { return nil }
        let key = PageElement.Key(kind: .object(ObjectIdentifier(object.content)), location: location)
        switch object.content {
        case let table as TableContent:
            return element(key) { TableElement(key: $0, owner: self, parent: view, texts: table.spokenTexts) }
        case let matter as FrontMatterContent:
            return element(key) { FrontMatterElement(key: $0, owner: self, parent: view, pairs: matter.pairs) }
        case let code as CodeContent:
            return element(key) { FrontMatterElement(key: $0, owner: self, parent: view, pairs: [("", code.plainText)]) }
        case let image as ImageContent:
            return element(key) { ImageElement(key: $0, owner: self, parent: view, source: image.source, alt: image.altText, press: .one) }
        default: return nil
        }
    }

    private func htmlImage(_ content: HTMLLinesContent, _ index: Int, _ image: InlineImage, at location: Int) -> PageElement {
        let key = PageElement.Key(kind: .htmlImage(ObjectIdentifier(content), index), location: location)
        return element(key) { ImageElement(key: $0, owner: self, parent: view, source: image.source, alt: image.key.alt, press: .all) }
    }

    func link(at location: Int, _ destination: String) -> PageElement {
        element(PageElement.Key(kind: .link(destination), location: location)) { LinkElement(key: $0, owner: self, parent: view, role: .link) }
    }

    private func element(_ key: PageElement.Key, _ make: (PageElement.Key) -> PageElement) -> PageElement {
        if let known = elements[key] { return known }
        let made = make(key)
        elements[key] = made
        return made
    }

    func linkRange(at location: Int) -> NSRange? {
        guard let text, location < text.length, text.attribute(.linkDestination, at: location, effectiveRange: nil) != nil,
            let block = block(at: location)
        else { return nil }
        var range = NSRange()
        _ = text.attribute(.linkDestination, at: location, longestEffectiveRange: &range, in: page.range(ofBlock: block))
        return range
    }

    func spokenText(in range: NSRange) -> String {
        guard let text, NSMaxRange(range) <= text.length else { return "" }
        var spoken = ""
        text.enumerateAttribute(.attachment, in: range) { value, run, _ in
            let piece = text.mutableString.substring(with: run)
            guard let image = value as? InlineImage else { return spoken += piece }
            spoken += piece.replacingOccurrences(of: "\u{FFFC}", with: image.key.alt.isEmpty ? "image" : image.key.alt)
        }
        return spoken.replacingOccurrences(of: "\u{2028}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension PageAccessibility {
    func decorate(_ base: NSAttributedString, for range: NSRange) -> NSAttributedString {
        guard isInStep, range.length > 0, base.length == range.length, let text, NSMaxRange(range) <= text.length,
            let first = page.position(at: range.location)?.block, let last = page.position(at: NSMaxRange(range) - 1)?.block
        else { return base }
        let output = NSMutableAttributedString(attributedString: base)
        func add(_ key: NSAttributedString.Key, _ value: Any, _ target: NSRange) {
            let shared = NSIntersectionRange(target, range)
            guard shared.length > 0, NSMaxRange(target) > range.location, target.location < NSMaxRange(range) else { return }
            output.addAttribute(key, value: value, range: NSRange(location: shared.location - range.location, length: shared.length))
        }
        let characters = text.string as NSString
        var listIndexes: [ListPosition: Int] = [:]
        for index in first...min(last, blocks.count - 1) {
            let blockRange = page.range(ofBlock: index)
            let withBreak = NSRange(location: blockRange.location, length: min(text.length, NSMaxRange(blockRange) + 1) - blockRange.location)
            let speech = speech(ofBlock: index, listIndexes: &listIndexes)
            if !speech.notes.isEmpty { add(.accessibilityCustomText, speech.notes, withBreak) }
            guard !speech.prefix.isEmpty else { continue }
            let lineEnd = characters.range(of: "\n", options: .literal, range: blockRange).location
            let firstLine =
                blockRange.length == 0
                ? withBreak : NSRange(location: blockRange.location, length: (lineEnd == NSNotFound ? NSMaxRange(blockRange) : lineEnd) - blockRange.location)
            add(.accessibilityListItemPrefix, NSAttributedString(string: speech.prefix.joined(separator: " ")), firstLine)
            if let listIndex = speech.listIndex { add(.accessibilityListItemIndex, listIndex as NSNumber, firstLine) }
            if let listLevel = speech.listLevel { add(.accessibilityListItemLevel, listLevel as NSNumber, firstLine) }
        }
        text.enumerateAttribute(.linkDestination, in: range) { value, run, _ in
            guard let destination = value as? String, let full = linkRange(at: run.location) else { return }
            add(.accessibilityLink, link(at: full.location, destination), run)
        }
        output.removeAttribute(.accessibilityAttachment, range: NSRange(location: 0, length: output.length))
        text.enumerateAttribute(.attachment, in: range) { value, run, _ in
            for location in run.location..<NSMaxRange(run) where characters.character(at: location) == 0xFFFC {
                guard let element = attachmentElement(value, at: location) else { continue }
                add(.accessibilityAttachment, element, NSRange(location: location, length: 1))
            }
        }
        addLanguages(to: output)
        return output
    }

    struct ListPosition: Hashable {
        let block: Int
        let depth: Int
    }

    private func speech(ofBlock index: Int, listIndexes: inout [ListPosition: Int]) -> Speech {
        let blocks = blocks
        let rendered = blocks[index]
        let block = rendered.block
        var speech = Speech()
        let shared = index > 0 ? blocks[index - 1].block.sharedContainers(with: block) : 0
        var level = 0
        for (depth, container) in block.containers.enumerated() {
            switch container {
            case .quote: speech.notes.append("quote")
            case .callout(let kind):
                speech.notes.append("\(kind.title) callout")
                if depth >= shared, !rendered.isActive { speech.prefix.append(kind.title) }
            case .bullet, .ordered, .task:
                if container.isFirst, !rendered.isActive {
                    speech.prefix.append(marker(container, level: level))
                    speech.listIndex = listIndex(ofBlock: index, depth: depth, known: &listIndexes)
                    speech.listLevel = level
                }
                level += 1
            }
        }
        switch block.kind {
        case .heading(let level): speech.notes.append("heading level \(level)")
        case .code(let language): speech.notes.append(language.map { $0.isEmpty ? "code" : "code, \($0)" } ?? "code")
        case .html where !page.isHTMLImage(block: index): speech.notes.append("HTML")
        case .linkDefinitions: speech.notes.append("link definitions")
        case .rule: speech.notes.append("separator")
        case .frontMatter where rendered.isActive: speech.notes.append("front matter")
        case .table where rendered.isActive: speech.notes.append("table")
        case .paragraph, .image, .html, .frontMatter, .table: break
        }
        return speech
    }

    private func marker(_ container: Block.Container, level: Int) -> String {
        switch container {
        case .ordered(let number, _): "\(number)."
        case .task(let isDone, _): isDone ? "Done" : "Not done"
        case .bullet, .quote, .callout:
            switch page.theme.list.bullet(atLevel: level) {
            case .disc: "•"
            case .ring: "◦"
            case .square: "▪"
            case .dash: "–"
            case .plus: "+"
            }
        }
    }

    private func listIndex(ofBlock index: Int, depth: Int, known: inout [ListPosition: Int]) -> Int {
        let blocks = blocks
        let block = blocks[index].block
        var count = 0
        var position = index
        while position > 0 {
            let previous = blocks[position - 1].block
            guard previous.containers.count > depth, previous.containers[depth].listKind == block.containers[depth].listKind,
                previous.sharedContainers(with: blocks[position].block) >= depth
            else { break }
            position -= 1
            guard previous.containers[depth].isFirst else { continue }
            if let earlier = known[ListPosition(block: position, depth: depth)] {
                count += earlier + 1
                break
            }
            count += 1
        }
        known[ListPosition(block: index, depth: depth)] = count
        return count
    }

    private func addLanguages(to output: NSMutableAttributedString) {
        var run: (start: Int, end: Int, language: String)?
        func finish() {
            guard let current = run else { return }
            output.addAttribute(.accessibilityLanguage, value: current.language, range: NSRange(location: current.start, length: current.end - current.start))
            run = nil
        }
        var offset = 0
        for scalar in output.string.unicodeScalars {
            let width = UTF16.width(scalar)
            if let language = scalar.rightToLeftLanguage {
                if run?.language == language { run?.end = offset + width } else {
                    finish()
                    run = (offset, offset + width, language)
                }
            } else if scalar.properties.isAlphabetic {
                finish()
            }
            offset += width
        }
        finish()
    }
}

extension PageAccessibility {
    func taskBlock(at location: Int) -> Int? {
        guard let index = block(at: location), page.range(ofBlock: index).location == location else { return nil }
        let rendered = blocks[index]
        return !rendered.isActive && rendered.block.task != nil ? index : nil
    }

    func isTaskDone(atBlock index: Int) -> Bool {
        blocks[index].block.task ?? false
    }

    func toggleTask(at location: Int) -> Bool {
        guard let index = taskBlock(at: location), let offset = blocks[index].checkboxOffset else { return false }
        let start = blocks[index].block.range.lowerBound + offset + 1
        view.perform(SourceEdit(range: start..<(start + 1), replacement: isTaskDone(atBlock: index) ? " " : "x"), selectingSource: nil)
        if let element = elements[PageElement.Key(kind: .checkbox, location: location)] {
            NSAccessibility.post(element: element, notification: .valueChanged)
        }
        return true
    }

    func firstLine(ofBlock index: Int) -> String {
        let range = page.range(ofBlock: index)
        guard let text, range.length > 0 else { return "" }
        let characters = text.string as NSString
        let end = characters.range(of: "\n", options: .literal, range: range).location
        return spokenText(in: NSRange(location: range.location, length: (end == NSNotFound ? NSMaxRange(range) : end) - range.location))
    }

    func markerFrame(at location: Int) -> CGRect? {
        guard let index = taskBlock(at: location), let line = view.lineFrame(at: location) else { return nil }
        let checkbox = page.theme.checkbox.size
        let gap = page.theme.list.markerGap
        let style = text?.attribute(.paragraphStyle, at: min(location, max(0, (text?.length ?? 1) - 1)), effectiveRange: nil) as? NSParagraphStyle
        let isRightToLeft = style?.baseWritingDirection == .rightToLeft
        let range = page.range(ofBlock: index)
        let start = range.length > 0 ? view.segmentFrame(NSRange(location: range.location, length: 1)) : nil
        let edge = start.map { isRightToLeft ? $0.maxX : $0.minX } ?? (isRightToLeft ? line.maxX : line.minX)
        let x = isRightToLeft ? edge + gap : edge - gap - checkbox
        return CGRect(x: x, y: line.midY - checkbox / 2, width: checkbox, height: checkbox)
    }

    func imageState(of source: String) -> ImageState {
        page.images.state(of: source)
    }

    func loadImages(_ sources: [String]?) {
        page.images.load(sources ?? Array(page.imageSources))
    }
}

extension PageAccessibility {
    func isCurrent(_ key: PageElement.Key) -> Bool {
        guard isInStep, let text, key.location < text.length else { return false }
        switch key.kind {
        case .checkbox: return taskBlock(at: key.location) != nil
        case .link(let destination): return linkRange(at: key.location)?.location == key.location && linkDestination(at: key.location) == destination
        case .object, .inlineImage, .htmlImage: return content(of: key) != nil
        }
    }

    private func linkDestination(at location: Int) -> String? {
        text?.attribute(.linkDestination, at: location, effectiveRange: nil) as? String
    }

    private func content(of key: PageElement.Key) -> AnyObject? {
        guard let text, key.location < text.length else { return nil }
        switch key.kind {
        case .object(let identifier):
            let content = (text.attribute(.attachment, at: key.location, effectiveRange: nil) as? BlockAttachment)?.content
            return content.flatMap { ObjectIdentifier($0) == identifier ? $0 : nil }
        case .inlineImage(let identifier):
            let image = text.attribute(.attachment, at: key.location, effectiveRange: nil) as? InlineImage
            return image.flatMap { ObjectIdentifier($0) == identifier ? $0 : nil }
        case .htmlImage(let identifier, _):
            let content = (text.attribute(.object, at: key.location, effectiveRange: nil) as? BlockAttachment)?.content
            return content.flatMap { ObjectIdentifier($0) == identifier ? $0 : nil }
        case .checkbox, .link: return nil
        }
    }

    func screenFrame(of key: PageElement.Key) -> NSRect {
        guard isCurrent(key), let frame = viewFrame(of: key) else { return .zero }
        return view.screenRect(of: frame)
    }

    private func viewFrame(of key: PageElement.Key) -> CGRect? {
        switch key.kind {
        case .checkbox: return markerFrame(at: key.location)
        case .link: return linkRange(at: key.location).flatMap { view.segmentFrame($0) }
        case .object, .htmlImage: return view.objectFrame(at: key.location) ?? view.segmentFrame(NSRange(location: key.location, length: 1))
        case .inlineImage: return view.segmentFrame(NSRange(location: key.location, length: 1))
        }
    }

    func screenFrame(ofCellInTable key: PageElement.Key, row: Int, column: Int) -> NSRect {
        guard let table = content(of: key) as? TableContent, let frame = view.objectFrame(at: key.location),
            table.rows.indices.contains(row), table.rows[row].cells.indices.contains(column)
        else { return .zero }
        let wide = view.wideTableViews.first { $0.content === table }
        let cell = table.cellFrame(row: row, column: column, width: frame.width, scrolledTo: wide?.scrollOffset)
        return view.screenRect(of: cell.offsetBy(dx: frame.minX, dy: frame.minY))
    }

    func checkboxValue(at location: Int) -> Bool? {
        taskBlock(at: location).map(isTaskDone(atBlock:))
    }

    func checkboxLabel(at location: Int) -> String? {
        taskBlock(at: location).map(firstLine(ofBlock:))
    }

    func linkLabel(_ key: PageElement.Key) -> String? {
        guard isCurrent(key), let range = linkRange(at: key.location) else { return nil }
        return spokenText(in: range)
    }

    func linkURL(_ key: PageElement.Key) -> URL? {
        guard case .link(let destination) = key.kind else { return nil }
        return view.linkURL(destination)
    }

    func openLink(_ key: PageElement.Key) -> Bool {
        guard isCurrent(key), case .link(let destination) = key.kind else { return false }
        return view.openLink(destination: destination) != .none
    }
}

extension PageAccessibility {
    private func makeRotors() -> [NSAccessibilityCustomRotor] {
        searches = RotorKind.allCases.map { RotorSearch(kind: $0, accessibility: self) }
        return searches.map { search in
            let type: NSAccessibilityCustomRotor.RotorType =
                switch search.kind {
                case .headings: .heading
                case .links: .link
                case .tables: .table
                case .images: .image
                }
            return NSAccessibilityCustomRotor(rotorType: type, itemSearchDelegate: search)
        }
    }

    func rotorItems(_ kind: RotorKind) -> [RotorItem] {
        guard isInStep, let text else { return [] }
        let full = NSRange(location: 0, length: text.length)
        var items: [RotorItem] = []
        switch kind {
        case .headings:
            for (index, rendered) in blocks.enumerated() {
                guard case .heading(let level) = rendered.block.kind else { continue }
                let range = page.range(ofBlock: index)
                let shown = rendered.isActive ? headingText(rendered) : spokenText(in: range)
                items.append(RotorItem(location: range.location, range: range, label: "\(shown), heading level \(level)", element: nil))
            }
        case .links:
            text.enumerateAttribute(.linkDestination, in: full) { value, run, _ in
                guard let destination = value as? String else { return }
                items.append(RotorItem(location: run.location, range: run, label: spokenText(in: run)) { [unowned self] in link(at: run.location, destination) })
            }
        case .tables, .images:
            text.enumerateAttribute(.attachment, in: full) { value, run, _ in
                for location in run.location..<NSMaxRange(run) {
                    guard let item = attachmentItem(value, at: location, kind) else { continue }
                    items.append(item)
                }
            }
            guard kind == .images else { break }
            text.enumerateAttribute(.object, in: full) { value, run, _ in
                guard let content = (value as? BlockAttachment)?.content as? HTMLLinesContent else { return }
                for (index, image) in content.lines.flatMap({ $0 }).enumerated() {
                    let range = NSRange(location: run.location, length: 1)
                    items.append(RotorItem(location: run.location, range: range, label: image.key.alt) { [unowned self] in
                        htmlImage(content, index, image, at: run.location)
                    })
                }
            }
            items.sort { $0.location < $1.location }
        }
        return items
    }

    private func attachmentItem(_ value: Any?, at location: Int, _ kind: RotorKind) -> RotorItem? {
        let range = NSRange(location: location, length: 1)
        switch (value, kind) {
        case (let object as BlockAttachment, .tables):
            guard let table = object.content as? TableContent else { return nil }
            let label = "Table, \(table.rows.count) rows, \(table.rows.first?.cells.count ?? 0) columns"
            return RotorItem(location: location, range: range, label: label) { [unowned self] in attachmentElement(value, at: location)! }
        case (let object as BlockAttachment, .images):
            guard let image = object.content as? ImageContent else { return nil }
            return RotorItem(location: location, range: range, label: image.altText) { [unowned self] in attachmentElement(value, at: location)! }
        case (let image as InlineImage, .images):
            return RotorItem(location: location, range: range, label: image.key.alt) { [unowned self] in attachmentElement(value, at: location)! }
        default: return nil
        }
    }

    private func headingText(_ rendered: RenderedBlock) -> String {
        let line = rendered.text.prefix { $0 != "\n" }
        let symbols = BlockSymbols.length(in: String(line), of: rendered.block, isFirstLine: true)
        return String(line.utf16.dropFirst(symbols)).map { $0.trimmingCharacters(in: .whitespaces) } ?? String(line)
    }

    func location(of item: NSAccessibilityCustomRotor.ItemResult?) -> Int? {
        guard let item else { return nil }
        if let element = item.targetElement as? PageElement { return element.location }
        if item.targetElement === view { return item.targetRange.location }
        return nil
    }
}

@MainActor
final class RotorSearch: NSObject {
    let kind: PageAccessibility.RotorKind
    private unowned let accessibility: PageAccessibility

    init(kind: PageAccessibility.RotorKind, accessibility: PageAccessibility) {
        self.kind = kind
        self.accessibility = accessibility
    }
}

extension RotorSearch: @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        let filter = searchParameters.filterString
        let items = accessibility.rotorItems(kind).filter { filter.isEmpty || $0.label.localizedCaseInsensitiveContains(filter) }
        let isNext = searchParameters.searchDirection == .next
        let found: PageAccessibility.RotorItem?
        if let current = accessibility.location(of: searchParameters.currentItem) {
            found = isNext ? items.first { $0.location > current } : items.last { $0.location < current }
        } else {
            let caret = accessibility.view.selectedRange().location
            found = isNext ? items.first { NSMaxRange($0.range) > caret || $0.location >= caret } : items.last { $0.location < caret }
        }
        guard let found else { return nil }
        guard let element = found.element?() else {
            let result = NSAccessibilityCustomRotor.ItemResult(targetElement: accessibility.view)
            result.targetRange = found.range
            result.customLabel = found.label
            return result
        }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: element)
        result.customLabel = found.label
        return result
    }
}

extension PageTextView {
    override func accessibilityChildren() -> [Any]? {
        accessibility.children()
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        accessibility.children()
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        super.accessibilityAttributedString(for: range).map { accessibility.decorate($0, for: range) }
    }

    @available(macOS, deprecated: 10.10)
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        guard attribute == .children || attribute.rawValue == "AXChildrenInNavigationOrder" else { return super.accessibilityAttributeValue(attribute) }
        return onMain { accessibility.children() }
    }

    @available(macOS, deprecated: 10.10)
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        let value = super.accessibilityAttributeValue(attribute, forParameter: parameter)
        guard attribute == .attributedStringForRange, let range = (parameter as? NSValue)?.rangeValue, let string = value as? NSAttributedString else {
            return value
        }
        let base = MainActorResult(value: string)
        return onMain { accessibility.decorate(base.value, for: range) }
    }

    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        accessibility.rotors
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        onMain { () -> Any? in accessibility.element(at: point) ?? self }
    }

    var viewportCharacters: NSRange? {
        guard let range = textLayoutManager?.textViewportLayoutController.viewportRange else { return nil }
        let contents = page.storage
        let start = contents.offset(from: contents.documentRange.location, to: range.location)
        let end = contents.offset(from: contents.documentRange.location, to: range.endLocation)
        return NSRange(location: start, length: max(0, end - start))
    }

    func screenRect(of rect: CGRect) -> NSRect {
        guard let window else { return rect }
        return window.convertToScreen(convert(rect, to: nil))
    }

    func segmentFrame(_ range: NSRange) -> CGRect? {
        let contents = page.storage
        guard let layoutManager = textLayoutManager, let start = contents.location(contents.documentRange.location, offsetBy: range.location),
            let end = contents.location(start, offsetBy: range.length), let textRange = NSTextRange(location: start, end: end)
        else { return nil }
        var frame = CGRect.null
        layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, segment, _, _ in
            frame = frame.union(segment)
            return true
        }
        guard !frame.isNull else { return nil }
        let origin = textContainerOrigin
        return frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func lineFrame(at location: Int) -> CGRect? {
        guard let fragment = layoutFragment(at: location), let line = fragment.textLineFragments.first else { return nil }
        let origin = textContainerOrigin
        let frame = fragment.layoutFragmentFrame
        let bounds = line.typographicBounds
        return CGRect(x: frame.minX + origin.x, y: frame.minY + bounds.minY + origin.y, width: frame.width, height: bounds.height)
    }

    func objectFrame(at location: Int) -> CGRect? {
        guard let fragment = layoutFragment(at: location) as? BlockFragment, let (_, frame) = fragment.placedObject else { return nil }
        let origin = textContainerOrigin
        let position = fragment.layoutFragmentFrame.origin
        return frame.offsetBy(dx: position.x + origin.x, dy: position.y + origin.y)
    }

    private func layoutFragment(at location: Int) -> NSTextLayoutFragment? {
        let contents = page.storage
        guard let textLocation = contents.location(contents.documentRange.location, offsetBy: location) else { return nil }
        textLayoutManager?.ensureLayout(for: NSTextRange(location: textLocation))
        return textLayoutManager?.textLayoutFragment(for: textLocation)
    }
}

extension Block.Container {
    fileprivate var listKind: Int? {
        switch self {
        case .quote, .callout: nil
        case .bullet, .task: 0
        case .ordered: 1
        }
    }
}

extension Block {
    var task: Bool? {
        guard let container = containers.last, container.isFirst, case .task(let isDone, _) = container else { return nil }
        return isDone
    }
}

extension RenderedBlock {
    var checkboxOffset: Int? {
        let units = Array(source.utf16)
        var offset = 0
        func skipSpaces() {
            while offset < units.count, units[offset] == 0x20 || units[offset] == 0x09 { offset += 1 }
        }
        func skip(_ unit: UInt16) -> Bool {
            guard offset < units.count, units[offset] == unit else { return false }
            offset += 1
            return true
        }
        skipSpaces()
        for container in block.containers {
            switch container {
            case .quote, .callout: _ = skip(0x3E)
            case .bullet, .ordered, .task:
                guard container.isFirst else { break }
                if !(skip(0x2D) || skip(0x2A) || skip(0x2B)) {
                    while offset < units.count, (0x30...0x39).contains(units[offset]) { offset += 1 }
                    _ = skip(0x2E) || skip(0x29)
                }
                skipSpaces()
                guard case .task = container else { break }
                guard offset + 2 < units.count, units[offset] == 0x5B, units[offset + 2] == 0x5D else { return nil }
                return offset
            }
            skipSpaces()
        }
        return nil
    }
}

extension AttributedPage {
    func isHTMLImage(block index: Int) -> Bool {
        guard let text = storage.textStorage, index < blockCount else { return false }
        let range = range(ofBlock: index)
        guard range.length > 0 else { return false }
        return ((text.attribute(.object, at: range.location, effectiveRange: nil) as? BlockAttachment)?.content as? HTMLLinesContent) != nil
    }
}

extension Unicode.Scalar {
    fileprivate var rightToLeftLanguage: String? {
        guard properties.isAlphabetic else { return nil }
        switch value {
        case 0x0590...0x05FF, 0xFB1D...0xFB4F: return "he"
        case 0x0600...0x06FF, 0x0750...0x077F, 0x0870...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return "ar"
        case 0x0700...0x074F: return "syr"
        case 0x0780...0x07BF: return "dv"
        default: return nil
        }
    }
}
