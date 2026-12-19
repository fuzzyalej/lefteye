import AppKit
import LefteyeCore

@MainActor @objc public protocol FindCommands {
    func toggleSearchingMarkdownSource(_ sender: Any?)
}

@MainActor
final class PageFinder: NSObject, @preconcurrency NSTextFinderClient {
    private static let optionsType = NSPasteboard.PasteboardType("com.apple.cocoa.pasteboard.find-panel-search-options")
    private static let ignoresCaseKey = "NSFindPanelCaseInsensitiveSearch"
    private static let patternToken = "\u{FFFC}"
    private static let objectCharacter = "\u{FFFC}"

    private struct Searchable {
        let find: FindText
        let string: NSString
    }

    private struct Key {
        let editCount: Int
        let blocks: [Block]
    }

    let textFinder = NSTextFinder()
    var findPasteboard = NSPasteboard(name: .find)
    private unowned let textView: PageTextView
    private var searchables: [FindScope: Searchable] = [:]
    private var key: Key?
    private var pending: (ranges: [Range<Int>], replacements: [String])?
    private var observedField: NSSearchField?
    private var missedQuery: (text: String, ignoresCase: Bool)?
    private var isNoting = false
    private(set) var scope = FindScope.display

    var searchesSource = false {
        didSet {
            guard searchesSource != oldValue else { return }
            chooseScope()
            searchAgain()
        }
    }

    init(textView: PageTextView, container: any NSTextFinderBarContainer) {
        self.textView = textView
        super.init()
        textFinder.client = self
        textFinder.findBarContainer = container
        textFinder.isIncrementalSearchingEnabled = true
    }

    private var model: PageModel { textView.model }
    private var page: AttributedPage { textView.page }

    func perform(_ action: NSTextFinder.Action) {
        textView.completeLoading()
        chooseScope()
        textFinder.performAction(action)
        if action == .showFindInterface || action == .showReplaceInterface { observeSearchField() }
    }

    func validate(_ action: NSTextFinder.Action) -> Bool {
        textFinder.validateAction(action)
    }

    func pageDidChange() {
        guard !searchables.isEmpty else { return }
        if let key, key.editCount == model.editCount, key.blocks == model.blocks.map(\.block) { return }
        searchables = [:]
        key = nil
        missedQuery = nil
        noteStringChange()
    }

    var searchField: NSSearchField? {
        guard let bar = textFinder.findBarContainer?.findBarView else { return nil }
        return Self.searchField(in: bar)
    }

    private static func searchField(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        for subview in view.subviews {
            if let field = searchField(in: subview) { return field }
        }
        return nil
    }

    private func observeSearchField() {
        guard let field = searchField, field !== observedField else { return }
        let center = NotificationCenter.default
        if let observedField { center.removeObserver(self, name: NSControl.textDidChangeNotification, object: observedField) }
        observedField = field
        center.addObserver(self, selector: #selector(searchFieldDidChange), name: NSControl.textDidChangeNotification, object: field)
    }

    @objc private func searchFieldDidChange(_ notification: Notification) {
        chooseScope()
    }

    private var query: String? {
        if textFinder.findBarContainer?.isFindBarVisible == true, let field = searchField { return field.stringValue }
        return findPasteboard.string(forType: .string)
    }

    private var ignoresCase: Bool {
        let options = findPasteboard.propertyList(forType: Self.optionsType) as? [String: Any]
        return (options?[Self.ignoresCaseKey] as? Bool) ?? true
    }

    private func chooseScope() {
        let wanted: FindScope
        if searchesSource {
            wanted = .source
        } else if let query, !query.isEmpty, !query.contains(Self.patternToken) {
            wanted = displayContains(query, ignoresCase: ignoresCase) ? .display : .source
        } else {
            wanted = .display
        }
        guard wanted != scope else { return }
        scope = wanted
        noteStringChange()
    }

    private func displayContains(_ query: String, ignoresCase: Bool) -> Bool {
        if let missedQuery, missedQuery.ignoresCase == ignoresCase, query.hasPrefix(missedQuery.text) { return false }
        let options: NSString.CompareOptions = ignoresCase ? [.caseInsensitive] : []
        let isFound = searchable(.display).string.range(of: query, options: options).location != NSNotFound
        missedQuery = isFound ? nil : (query, ignoresCase)
        return isFound
    }

    private func noteStringChange() {
        isNoting = true
        textFinder.noteClientStringWillChange()
        isNoting = false
    }

    private func searchAgain() {
        guard textFinder.findBarContainer?.isFindBarVisible == true, let field = searchField, !field.stringValue.isEmpty else { return }
        field.sendAction(field.action, to: field.target)
    }

    private func searchable(_ scope: FindScope) -> Searchable {
        if let searchable = searchables[scope] { return searchable }
        if key == nil { key = Key(editCount: model.editCount, blocks: model.blocks.map(\.block)) }
        let find = model.findText(scope)
        let string = NSMutableString(capacity: find.length)
        for (index, text) in find.texts.enumerated() {
            if index > 0 { string.append(FindText.separator) }
            string.append(text)
        }
        let searchable = Searchable(find: find, string: string.copy() as? NSString ?? "")
        searchables[scope] = searchable
        return searchable
    }

    private var current: Searchable { searchable(scope) }

    var string: String { current.string as String }

    var isSelectable: Bool { true }

    var isEditable: Bool { textView.isEditable }

    var allowsMultipleSelection: Bool { false }

    var firstSelectedRange: NSRange { findRange(ofStorage: textView.selectedRange()) }

    var selectedRanges: [NSValue] {
        get { [NSValue(range: firstSelectedRange)] }
        set {
            guard let range = newValue.first?.rangeValue else { return }
            show(range, scrolls: false)
        }
    }

    func scrollRangeToVisible(_ range: NSRange) {
        show(range, scrolls: true)
    }

    var visibleCharacterRanges: [NSValue] {
        guard let viewport = textView.textLayoutManager?.textViewportLayoutController.viewportRange else { return [] }
        let storage = page.storage
        let start = storage.offset(from: storage.documentRange.location, to: viewport.location)
        let end = storage.offset(from: storage.documentRange.location, to: viewport.endLocation)
        return [NSValue(range: findRange(ofStorage: NSRange(location: start, length: max(0, end - start))))]
    }

    func contentView(at index: Int, effectiveCharacterRange outRange: NSRangePointer) -> NSView {
        outRange.pointee = NSRange(location: 0, length: current.string.length)
        return textView
    }

    func rects(forCharacterRange range: NSRange) -> [NSValue]? {
        guard let match = current.find.match(range.location..<NSMaxRange(range)), match.endBlock < model.blocks.count else { return nil }
        let block = model.blocks[match.block]
        if !block.isActive, match.isInOneBlock, let frame = objectFrame(ofBlock: match.block, block) { return [NSValue(rect: frame)] }
        let rects = textView.rects(ofStorage: storageRange(of: match))
        return rects.isEmpty ? nil : rects.map { NSValue(rect: $0) }
    }

    func shouldReplaceCharacters(inRanges ranges: [NSValue], with strings: [String]) -> Bool {
        guard textView.isEditable else { return false }
        pending = (ranges.map { $0.rangeValue.location..<NSMaxRange($0.rangeValue) }, strings)
        return true
    }

    func replaceCharacters(in range: NSRange, with string: String) {
        guard pending == nil else { return }
        replace([range.location..<NSMaxRange(range)], with: [string])
    }

    func didReplaceCharacters() {
        guard let pending else { return }
        self.pending = nil
        replace(pending.ranges, with: pending.replacements)
    }

    func replace(_ ranges: [Range<Int>], with replacements: [String]) {
        let find = current.find
        var matches: [FindMatch] = []
        var texts: [String] = []
        for (range, text) in zip(ranges, replacements) {
            guard let match = find.match(range) else { continue }
            matches.append(match)
            texts.append(text)
        }
        let plan = model.replacements(of: matches, with: texts)
        guard !plan.later.isEmpty else {
            if !plan.edits.isEmpty { perform(plan.edits) }
            return
        }
        let undoManager = textView.editUndoManager
        undoManager?.beginUndoGrouping()
        model.perform(plan, of: matches, with: texts) { perform($0) }
        undoManager?.endUndoGrouping()
    }

    private func perform(_ edits: [SourceEdit]) {
        let selection = model.activeIndex == nil ? nil : SourceShift(edits).moved(textView.sourceSelection)
        textView.perform(edits, selectingSource: selection)
    }

    private func show(_ range: NSRange, scrolls: Bool) {
        guard !isNoting else { return }
        guard let match = current.find.match(range.location..<NSMaxRange(range)), match.endBlock < model.blocks.count else { return }
        if let (index, point) = hiddenPoint(of: match), !model.blocks[index].isActive {
            textView.forgetDistantLayoutBeforeEditing()
            textView.activate(atSource: point.source, keeping: page.range(ofBlock: index).location)
        }
        guard match.endBlock < model.blocks.count else { return }
        let storage = storageRange(of: match)
        textView.selectFound(storage)
        if scrolls { textView.scrollRangeToVisible(storage) }
    }

    private func hiddenPoint(of match: FindMatch) -> (block: Int, point: FindPoint)? {
        if scope == .source || match.isInOneBlock && match.display == nil { return (match.block, match.start) }
        if !match.start.isDisplayed { return (match.block, match.start) }
        return match.end.isDisplayed ? nil : (match.endBlock, match.end)
    }

    private func storageRange(of match: FindMatch) -> NSRange {
        guard match.isInOneBlock else {
            let start = storageLocation(of: match.start, inBlock: match.block)
            let end = max(start, storageLocation(of: match.end, inBlock: match.endBlock))
            return NSRange(location: start, length: end - start)
        }
        let block = model.blocks[match.block]
        let blockRange = page.range(ofBlock: match.block)
        if !block.isActive, scope == .display, let display = match.display {
            return NSRange(location: blockRange.location + display.lowerBound, length: display.count)
        }
        if !block.isActive {
            let start = block.block.range.lowerBound
            let lower = block.map.display(forSource: match.source.lowerBound - start)
            let upper = max(lower, block.map.display(forSource: match.source.upperBound - start))
            let length = upper > lower || match.source.isEmpty ? upper - lower : min(1, blockRange.length - lower)
            return NSRange(location: blockRange.location + lower, length: max(0, length))
        }
        let start = page.location(ofSource: match.source.lowerBound)
        let end = max(start, page.location(ofSource: match.source.upperBound))
        return NSRange(location: start, length: end - start)
    }

    private func storageLocation(of point: FindPoint, inBlock index: Int) -> Int {
        if scope == .display, !model.blocks[index].isActive, let shown = point.shown {
            return page.range(ofBlock: index).location + shown.offset
        }
        return page.location(ofSource: point.source)
    }

    private func objectFrame(ofBlock index: Int, _ block: RenderedBlock) -> CGRect? {
        guard block.text == Self.objectCharacter, block.runs.isEmpty || block.block.kind == .image else { return nil }
        return textView.frame(ofBlockAt: page.range(ofBlock: index).location)
    }

    private func findRange(ofStorage range: NSRange) -> NSRange {
        let lower = findOffset(ofStorage: range.location)
        let upper = range.length == 0 ? lower : max(lower, findOffset(ofStorage: NSMaxRange(range)))
        return NSRange(location: lower, length: upper - lower)
    }

    private func findOffset(ofStorage location: Int) -> Int {
        let find = current.find
        guard let position = page.position(at: location), position.block < model.blocks.count, position.block < find.starts.count else {
            return 0
        }
        let block = model.blocks[position.block]
        guard block.isActive || scope == .source else { return find.offset(inBlock: position.block, display: position.offset) }
        return find.offset(inBlock: position.block, source: block.block.range.lowerBound + block.map.source(forDisplay: position.offset))
    }
}

extension PageTextView {
    override func performTextFinderAction(_ sender: Any?) {
        guard let finder, let action = Self.finderAction(of: sender) else { return super.performTextFinderAction(sender) }
        finder.perform(action)
    }

    override func performFindPanelAction(_ sender: Any?) {
        performTextFinderAction(sender)
    }

    func validateFinderItem(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        switch item.action {
        case #selector(performTextFinderAction(_:)), #selector(performFindPanelAction(_:)):
            guard let finder, let action = NSTextFinder.Action(rawValue: item.tag) else { return false }
            return finder.validate(action)
        default:
            return nil
        }
    }

    private static func finderAction(of sender: Any?) -> NSTextFinder.Action? {
        guard let tag = (sender as? NSValidatedUserInterfaceItem)?.tag else { return nil }
        return NSTextFinder.Action(rawValue: tag)
    }

    func selectFound(_ range: NSRange) {
        editing.syncDepth += 1
        defer { editing.syncDepth -= 1 }
        endTyping()
        setSelectedRange(range)
        let start = page.sourceOffset(at: range.location)
        guard model.cursor != start else { return }
        if range.length == 0 { return activate(atSource: start, keeping: range.location) }
        guard let active = model.activeIndex, page.position(at: range.location)?.block == active else { return }
        _ = activateModel(at: start)
    }

    func rects(ofStorage range: NSRange) -> [CGRect] {
        let contents = page.storage
        guard let layoutManager = textLayoutManager, let start = contents.location(contents.documentRange.location, offsetBy: range.location),
            let end = contents.location(start, offsetBy: range.length), let textRange = NSTextRange(location: start, end: end)
        else { return [] }
        let origin = textContainerOrigin
        var rects: [CGRect] = []
        layoutManager.enumerateTextSegments(in: textRange, type: .highlight, options: []) { _, segment, _, _ in
            if segment.width > 0 { rects.append(segment.offsetBy(dx: origin.x, dy: origin.y)) }
            return true
        }
        return rects
    }

    func frame(ofBlockAt location: Int) -> CGRect? {
        let contents = page.storage
        guard let layoutManager = textLayoutManager, let textLocation = contents.location(contents.documentRange.location, offsetBy: location),
            let fragment = layoutManager.textLayoutFragment(for: textLocation) as? BlockFragment
        else { return nil }
        let origin = textContainerOrigin
        let frame = fragment.layoutFragmentFrame
        guard let (_, object) = fragment.placedObject else { return frame.offsetBy(dx: origin.x, dy: origin.y) }
        return object.offsetBy(dx: frame.minX + origin.x, dy: frame.minY + origin.y)
    }
}
