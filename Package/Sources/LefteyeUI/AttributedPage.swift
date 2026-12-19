import AppKit
import LefteyeCore

@MainActor
public final class AttributedPage {
    private static let mostChangesEditedOneByOne = 32
    private static let mostSeparateChanges = 256
    static let longestStyledAtOnce = 120_000
    private static let mostBlocksInStyledPart = 400
    private static let mostCharactersInStyledPart = 8 * 1024

    public let storage: NSTextContentStorage
    let images: ImageStore

    private let model: PageModel
    private var style: PageStyle
    private var writer: BlockWriter
    private var contexts: [BlockContext?] = []
    private var lengths: [Int] = []
    private var starts: [Int] = []
    private var tableOffsets: [CGFloat?] = []
    private var recorded: Set<Int> = []
    private var partial: [Int: Range<Int>] = [:]
    private(set) var isOutOfStep = false
    private(set) var hasUnstyledBlocks = false
    private var unstyledFrom = 0
    private var hasNewDefinitions = false
    private let locale: Locale

    var theme: Theme { style.theme }
    var wrapsCode = true
    var isComposing: @MainActor () -> Bool = { false }
    var visibleRange: @MainActor () -> NSRange? = { nil }
    var onUnstyledBlocks: @MainActor () -> Void = {}

    var columnWidth: CGFloat {
        didSet {
            guard columnWidth != oldValue else { return }
            writer.columnWidth = columnWidth
            if bodyIndent != bodyIndent(forColumn: oldValue) { return restyleEverything() }
            restyleHTMLImages { _ in true }
        }
    }

    var margin = CGFloat.greatestFiniteMagnitude {
        didSet {
            guard margin != oldValue else { return }
            writer.margin = margin
            guard let active = model.activeIndex, active < contexts.count, !isOutOfStep, recorded.isEmpty else { return }
            contexts[active] = nil
            storage.performEditingTransaction { restyle(TouchedBlocks([active])) }
            settleVisibleLayout()
        }
    }

    public convenience init(model: PageModel, theme: Theme) {
        self.init(model: model, theme: theme, images: ImageStore(folder: nil))
    }

    init(model: PageModel, theme: Theme, images: ImageStore, locale: Locale = .autoupdatingCurrent) {
        self.model = model
        self.images = images
        self.locale = locale
        storage = NSTextContentStorage()
        style = PageStyle(theme: theme)
        columnWidth = theme.layout.columnWidth
        writer = BlockWriter(style: style, bodyIndent: 0, images: images, locale: locale)
        writer.columnWidth = columnWidth
        rebuild()
    }

    func use(_ theme: Theme) {
        let keepsColors = theme.id == style.theme.id
        style = PageStyle(theme: theme, colors: keepsColors ? style.colors : nil, fonts: style.fonts)
        restyleEverything()
    }

    func restyleNextPart() -> Bool {
        guard hasUnstyledBlocks, let text = storage.textStorage else { return false }
        guard !isOutOfStep, recorded.isEmpty else { return true }
        if let visible = visibleBlocks(), contexts[visible].contains(where: { $0 == nil }) {
            storage.performEditingTransaction { restyle(TouchedBlocks(Set(visible))) }
            settleVisibleLayout()
            return true
        }
        guard let first = contexts[min(unstyledFrom, contexts.count)...].firstIndex(where: { $0 == nil })
            ?? contexts.firstIndex(where: { $0 == nil })
        else {
            hasUnstyledBlocks = false
            return false
        }
        var end = first
        var characters = 0
        while end < lengths.count, end - first < Self.mostBlocksInStyledPart, characters < Self.mostCharactersInStyledPart {
            characters += lengths[end] + 1
            end += 1
        }
        storage.performEditingTransaction { restyle(TouchedBlocks(Set(first..<end))) }
        let start = starts[first]
        let stop = min(text.length, end < starts.count ? starts[end] : text.length)
        text.ensureAttributesAreFixed(in: NSRange(location: start, length: max(0, stop - start)))
        unstyledFrom = end
        settleVisibleLayout()
        return true
    }

    func reload() {
        tableOffsets = []
        rebuild()
    }

    func color(_ name: ColorName) -> NSColor {
        style.colors[name]
    }

    var typingAttributes: [NSAttributedString.Key: Any] {
        [.font: style.font(theme.bodyText), .foregroundColor: style.colors[.text]]
    }

    func placeholder(_ text: String) -> NSAttributedString {
        var placeholder = theme.bodyText
        placeholder.color = .named(.secondary)
        return style.label(text, placeholder)
    }

    var bodyLineHeight: CGFloat { theme.bodyText.lineHeight }

    public func apply(_ changes: [PageChange], around sourceRange: Range<Int>? = nil) {
        guard !changes.isEmpty || sourceRange != nil || isOutOfStep || !recorded.isEmpty else { return }
        if isComposing(), isOutOfStep || changesStructure(changes) {
            isOutOfStep = true
            return
        }
        storage.performEditingTransaction {
            let isBatched = changes.count > Self.mostChangesEditedOneByOne
                || changes.reduce(0) { $0 + max($1.replaced.count, $1.blocks.count) } > Self.mostChangesEditedOneByOne
            if isBatched { storage.textStorage?.beginEditing() }
            defer { if isBatched { storage.textStorage?.endEditing() } }
            guard !isOutOfStep else { return catchUp() }
            var touched = TouchedBlocks(recorded)
            let hasNativeEdits = !recorded.isEmpty
            recorded = []
            findStarts()
            for change in merged(changes) { replace(change, &touched) }
            findStarts()
            if hasNativeEdits { matchModel(touched.indices) }
            if let sourceRange { touched.add(blocks(touching: sourceRange)) }
            if hasNewDefinitions { refreshTables(&touched) }
            restyle(touched)
        }
        settleVisibleLayout()
    }

    func appendLoaded(_ change: PageChange) -> Bool {
        let first = lengths.count
        guard change.replaced == first..<first, !isOutOfStep, recorded.isEmpty, !isComposing(),
            model.blocks.count == first + change.blocks.count, let text = storage.textStorage
        else { return false }
        let neighborhood = Neighborhood(blocks: model.blocks, theme: theme)
        lengths += change.blocks.map(\.text.utf16.count)
        tableOffsets += Array(repeating: nil, count: change.blocks.count)
        contexts += Array(repeating: nil, count: change.blocks.count)
        findStarts()
        let touched = TouchedBlocks(first > 0 ? [first - 1] : [])
        if change.blocks.contains(where: { $0.block.kind == .linkDefinitions }) { hasNewDefinitions = true }
        let added = NSMutableAttributedString()
        var previous = first > 0 ? contexts[first - 1] : nil
        for index in first..<lengths.count {
            let context = BlockContext(index, in: neighborhood, after: previous)
            contexts[index] = context
            previous = context
            added.append(writer.write(neighborhood.blocks[index], in: context, endsWithNewline: index + 1 < lengths.count))
        }
        if first > 0 { contexts[first - 1] = nil }
        let start = text.length
        storage.performEditingTransaction {
            if first > 0 { text.replaceCharacters(in: NSRange(location: text.length, length: 0), with: "\n") }
            text.append(added)
            restyle(touched)
        }
        text.ensureAttributesAreFixed(in: NSRange(location: start, length: text.length - start))
        settleVisibleLayout()
        return true
    }

    func refreshTablesAfterLoading() {
        guard hasNewDefinitions else { return }
        storage.performEditingTransaction {
            var touched = TouchedBlocks([])
            refreshTables(&touched)
            restyle(touched)
        }
        settleVisibleLayout()
    }

    public func recordEdit(inStorage range: NSRange, replacementLength: Int) {
        guard let position = position(at: range.location), starts[position.block] + position.offset == range.location,
            position.offset + range.length <= lengths[position.block]
        else {
            isOutOfStep = true
            return
        }
        lengths[position.block] += replacementLength - range.length
        recorded.insert(position.block)
        findStarts()
    }

    public func sourceOffset(at location: Int) -> Int {
        guard let position = position(at: location) else { return 0 }
        guard model.blocks.indices.contains(position.block) else { return model.source.utf16.count }
        let block = model.blocks[position.block]
        let offset = min(position.offset, block.text.utf16.count)
        return block.block.range.lowerBound + block.map.source(forDisplay: offset)
    }

    public func location(ofSource offset: Int) -> Int {
        guard !starts.isEmpty else { return 0 }
        if let position = model.position(forSource: offset) {
            guard starts.indices.contains(position.block) else { return starts[starts.count - 1] + lengths[lengths.count - 1] }
            return starts[position.block] + min(position.offset, lengths[position.block])
        }
        let next = model.blocks.partitioningIndex(where: { $0.block.range.lowerBound > offset })
        guard next > 0 else { return starts[0] }
        return next < starts.count ? starts[next] : starts[starts.count - 1] + lengths[lengths.count - 1]
    }

    func sourceOffset(at point: CGPoint, inObjectAt location: Int, _ content: any BlockContent, width: CGFloat) -> Int {
        sourceOffset(ofBlockAt: location) + content.sourceOffset(at: point, width: width)
    }

    func sourceOffset(ofBlockAt location: Int) -> Int {
        guard let position = position(at: location), model.blocks.indices.contains(position.block) else { return 0 }
        return model.blocks[position.block].block.range.lowerBound
    }

    func position(at location: Int) -> DisplayPosition? {
        guard !starts.isEmpty else { return nil }
        let block = max(0, starts.partitioningIndex(where: { $0 > location }) - 1)
        return DisplayPosition(block: block, offset: min(max(0, location - starts[block]), lengths[block]))
    }

    var emptyEnd: EmptyBlock? {
        guard let last = model.blocks.last, last.text.isEmpty, let context = contexts.last ?? nil else { return nil }
        return writer.emptyBlock(in: context)
    }

    var blockCount: Int { lengths.count }

    func isInStep(withBlockCount count: Int) -> Bool {
        guard !isOutOfStep, recorded.isEmpty, lengths.count == count, let length = storage.textStorage?.length else { return false }
        return (starts.last.map { $0 + lengths[lengths.count - 1] } ?? 0) == length
    }

    func range(ofBlock index: Int) -> NSRange {
        NSRange(location: starts[index], length: lengths[index])
    }

    func tableOffset(ofBlockAt location: Int) -> CGFloat? {
        guard let block = position(at: location)?.block, tableOffsets.indices.contains(block) else { return nil }
        return tableOffsets[block]
    }

    func setTableOffset(_ offset: CGFloat, ofBlockAt location: Int) {
        guard let block = position(at: location)?.block, tableOffsets.indices.contains(block) else { return }
        tableOffsets[block] = offset
    }

    func showsCode(in range: NSRange) -> Bool {
        guard let first = position(at: range.location)?.block, let last = position(at: NSMaxRange(range))?.block,
            last < model.blocks.count
        else { return false }
        if (first...last).contains(where: { model.blocks[$0].block.kind.isCode || model.blocks[$0].block.kind == .frontMatter }) { return true }
        guard let text = storage.textStorage, text.length > 0 else { return false }
        let start = max(0, range.location - 1)
        let end = min(text.length, NSMaxRange(range) + 1)
        var found = false
        text.enumerateAttribute(.inlineCode, in: NSRange(location: start, length: end - start)) { value, _, stop in
            guard value != nil else { return }
            found = true
            stop.pointee = true
        }
        return found
    }
}

extension AttributedPage {
    private var bodyIndent: CGFloat { bodyIndent(forColumn: columnWidth) }

    private func bodyIndent(forColumn width: CGFloat) -> CGFloat {
        width < theme.layout.narrowColumn ? 0 : theme.layout.bodyIndent
    }

    private func restyleEverything() {
        guard let visible = visibleRange(), let text = storage.textStorage, text.length > Self.longestStyledAtOnce, !isOutOfStep, recorded.isEmpty,
            lengths.count == model.blocks.count
        else { return rebuild() }
        writer = BlockWriter(style: style, bodyIndent: bodyIndent, images: images, locale: locale)
        writer.columnWidth = columnWidth
        writer.margin = margin
        writer.wrapsCode = wrapsCode
        findDefinitions()
        contexts = Array(repeating: nil, count: lengths.count)
        hasUnstyledBlocks = true
        unstyledFrom = 0
        if let blocks = visibleBlocks(in: visible) { storage.performEditingTransaction { restyle(TouchedBlocks(Set(blocks))) } }
        settleVisibleLayout()
        onUnstyledBlocks()
    }

    private func visibleBlocks(in range: NSRange? = nil) -> ClosedRange<Int>? {
        guard let range = range ?? visibleRange(), let first = position(at: range.location)?.block else { return nil }
        let last = position(at: NSMaxRange(range))?.block ?? first
        return first...min(max(first, last), lengths.count - 1)
    }

    private func rebuild() {
        hasUnstyledBlocks = false
        writer = BlockWriter(style: style, bodyIndent: bodyIndent, images: images, locale: locale)
        writer.columnWidth = columnWidth
        writer.margin = margin
        writer.wrapsCode = wrapsCode
        let neighborhood = Neighborhood(blocks: model.blocks, theme: theme)
        findDefinitions()
        let text = NSMutableAttributedString()
        contexts = []
        contexts.reserveCapacity(neighborhood.blocks.count)
        lengths = neighborhood.blocks.map(\.text.utf16.count)
        if tableOffsets.count != lengths.count { tableOffsets = Array(repeating: nil, count: lengths.count) }
        findStarts()
        recorded = []
        isOutOfStep = false
        var previous: BlockContext?
        for (index, block) in neighborhood.blocks.enumerated() {
            let context = BlockContext(index, in: neighborhood, after: previous)
            contexts.append(context)
            previous = context
            text.append(writer.write(block, in: context, endsWithNewline: index + 1 < neighborhood.blocks.count))
        }
        storage.performEditingTransaction { storage.textStorage?.setAttributedString(text) }
    }

    private func catchUp() {
        partial = [:]
        let blocks = model.blocks
        let length = storage.textStorage?.length ?? 0
        replaceText(in: 0..<length, with: blocks.map(\.text).joined(separator: "\n"))
        lengths = blocks.map(\.text.utf16.count)
        tableOffsets = Array(repeating: nil, count: blocks.count)
        findStarts()
        contexts = Array(repeating: nil, count: blocks.count)
        findDefinitions()
        recorded = []
        isOutOfStep = false
        hasUnstyledBlocks = false
        restyle(TouchedBlocks(Set(blocks.indices)))
    }

    @discardableResult
    private func findDefinitions() -> Bool {
        hasNewDefinitions = false
        let definitions = model.blocks.filter { $0.block.kind == .linkDefinitions }
        guard definitions.map(\.source) != writer.definitions.map(\.source) else { return false }
        writer.definitions = definitions
        return true
    }

    private func refreshTables(_ touched: inout TouchedBlocks) {
        guard findDefinitions(), let text = storage.textStorage else { return }
        for (index, context) in contexts.enumerated() where context?.kind == .table && lengths[index] > 0 {
            let object = text.attribute(.attachment, at: starts[index], effectiveRange: nil) as? BlockAttachment
            guard (object?.content as? TableContent)?.usesDefinitions == true else { continue }
            contexts[index] = nil
            touched.add(index...index)
        }
    }

    private func merged(_ changes: [PageChange]) -> [PageChange] {
        guard changes.count > Self.mostSeparateChanges else { return changes }
        var count = lengths.count
        var lower = count
        var kept = count
        for change in changes {
            guard change.replaced.upperBound <= count else { return changes }
            lower = min(lower, change.replaced.lowerBound)
            kept = min(kept, count - change.replaced.upperBound)
            count += change.blocks.count - change.replaced.count
        }
        let blocks = model.blocks
        guard count == blocks.count, lower <= count - kept else { return changes }
        return [PageChange(replaced: lower..<(lengths.count - kept), blocks: Array(blocks[lower..<(count - kept)]))]
    }

    private func changesStructure(_ changes: [PageChange]) -> Bool {
        changes.contains { change in
            guard change.replaced.count == change.blocks.count else { return true }
            return zip(change.replaced, change.blocks).contains { index, block in
                guard index < contexts.count, let context = contexts[index] else { return false }
                return context.kind != block.block.kind || context.containers != block.block.containers
            }
        }
    }

    private func matchModel(_ indices: Set<Int>) {
        let blocks = model.blocks
        for index in indices.sorted().reversed() where index < blocks.count && index < lengths.count && partial[index] == nil {
            contexts[index] = nil
            let range = starts[index]..<(starts[index] + lengths[index])
            let text = blocks[index].text
            guard let storage = storage.textStorage, storage.mutableString.compare(text, options: .literal, range: NSRange(range)) != .orderedSame
            else { continue }
            replaceText(in: range, with: text)
            lengths[index] = text.utf16.count
        }
        findStarts()
    }

    private func blocks(touching sourceRange: Range<Int>) -> ClosedRange<Int> {
        let blocks = model.blocks
        let first = blocks.partitioningIndex(where: { $0.block.range.upperBound >= sourceRange.lowerBound })
        let end = blocks.partitioningIndex(where: { $0.block.range.lowerBound > sourceRange.upperBound })
        return first...max(first, end)
    }

    private func findStarts() {
        var start = 0
        starts = lengths.map { length in
            defer { start += length + 1 }
            return start
        }
    }

    private func replace(_ change: PageChange, _ touched: inout TouchedBlocks) {
        if splice(change, &touched) { return }
        forgetPartial()
        let replaced = change.replaced
        let texts = change.blocks.map(\.text)
        if contexts[replaced].contains(where: { $0?.kind == .linkDefinitions }) || change.blocks.contains(where: { $0.block.kind == .linkDefinitions }) {
            hasNewDefinitions = true
        }
        if replaced.count == texts.count {
            for (index, text) in zip(replaced, texts).reversed() {
                replaceText(in: starts[index]..<(starts[index] + lengths[index]), with: text)
            }
        } else {
            let range = rangeWithSeparators(replaced, isRemoval: texts.isEmpty)
            let isInsertionAtEnd = replaced.isEmpty && replaced.upperBound == lengths.count
            var text = texts.joined(separator: "\n")
            if replaced.upperBound < lengths.count, !texts.isEmpty { text += "\n" }
            if isInsertionAtEnd, !lengths.isEmpty { text = "\n" + text }
            replaceText(in: range, with: text)
            if isInsertionAtEnd || replaced.upperBound == lengths.count, replaced.lowerBound > 0 { contexts[replaced.lowerBound - 1] = nil }
        }
        lengths.replaceSubrange(replaced, with: texts.map(\.utf16.count))
        updateStarts(replacing: replaced, count: texts.count)
        let offsets = replaced.count == texts.count ? Array(tableOffsets[replaced]) : Array(repeating: nil, count: texts.count)
        tableOffsets.replaceSubrange(replaced, with: offsets)
        contexts.replaceSubrange(replaced, with: Array(repeating: nil, count: texts.count))
        touched.replace(replaced, count: texts.count)
    }

    private func splice(_ change: PageChange, _ touched: inout TouchedBlocks) -> Bool {
        let index = change.replaced.lowerBound
        guard let splice = change.splice, change.replaced.count == 1, change.blocks.count == 1, index < contexts.count, partial[index] == nil,
            let context = contexts[index]
        else { return false }
        let block = change.blocks[0]
        let count = block.text.utf16.count
        let kept = count - splice.newEnd
        let end = lengths[index] - kept
        guard context.kind == block.block.kind, context.kind != .linkDefinitions, context.containers == block.block.containers,
            context.isActive == block.isActive, splice.start <= splice.newEnd, splice.start <= end, kept >= 0
        else { return false }
        let units = block.text.utf16
        let lower = units.index(block.text.startIndex, offsetBy: splice.start)
        let upper = units.index(lower, offsetBy: splice.newEnd - splice.start)
        replaceText(in: (starts[index] + splice.start)..<(starts[index] + end), with: String(block.text[lower..<upper]))
        lengths[index] = count
        updateStarts(replacing: index..<(index + 1), count: 1)
        partial[index] = splice.start..<splice.newEnd
        touched.replace(change.replaced, count: 1)
        return true
    }

    private func forgetPartial() {
        for index in partial.keys where index < contexts.count { contexts[index] = nil }
        partial = [:]
    }

    private func updateStarts(replacing replaced: Range<Int>, count: Int) {
        guard !replaced.isEmpty, replaced.count == count, replaced.upperBound <= starts.count else { return findStarts() }
        var start = starts[replaced.lowerBound]
        for index in replaced {
            starts[index] = start
            start += lengths[index] + 1
        }
        let growth = start - (replaced.upperBound < starts.count ? starts[replaced.upperBound] : start)
        guard growth != 0 else { return }
        for index in replaced.upperBound..<starts.count { starts[index] += growth }
    }

    private func rangeWithSeparators(_ blocks: Range<Int>, isRemoval: Bool) -> Range<Int> {
        let count = lengths.count
        let end = count == 0 ? 0 : starts[count - 1] + lengths[count - 1]
        guard blocks.lowerBound < count else { return end..<end }
        guard blocks.upperBound == count else { return starts[blocks.lowerBound]..<starts[blocks.upperBound] }
        return (starts[blocks.lowerBound] - (isRemoval && blocks.lowerBound > 0 ? 1 : 0))..<end
    }

    private func replaceText(in range: Range<Int>, with text: String) {
        guard let storage = storage.textStorage else { return }
        let current = storage.mutableString.substring(with: NSRange(range))
        guard current.paragraphBreakCount == text.paragraphBreakCount else {
            if current != text { storage.replaceCharacters(in: NSRange(range), with: text) }
            return
        }
        for edit in TextDifference.edits(from: current, to: text).reversed() {
            let target = NSRange(location: range.lowerBound + edit.range.lowerBound, length: edit.range.count)
            storage.replaceCharacters(in: target, with: edit.replacement)
        }
    }

    private func restyle(_ touched: TouchedBlocks) {
        let neighborhood = Neighborhood(blocks: model.blocks, theme: theme)
        var remaining = touched.affected(in: neighborhood)[...]
        var following: Int?
        while let index = [remaining.first, following].compactMap({ $0 }).min() {
            if remaining.first == index { remaining.removeFirst() }
            following = nil
            let context = BlockContext(index, in: neighborhood, after: index > 0 ? contexts[index - 1] : nil)
            let old = contexts[index]
            let part = partial.removeValue(forKey: index)
            guard context != old || part != nil else { continue }
            contexts[index] = context
            if old?.direction != context.direction, index + 1 < contexts.count, contexts[index + 1] != nil { following = index + 1 }
            let endsWithNewline = index + 1 < neighborhood.blocks.count
            let block = neighborhood.blocks[index]
            if context == old, let part, let written = writer.write(block, in: context, endsWithNewline: endsWithNewline, paragraphsAround: part) {
                updateAttributes(at: starts[index] + written.location, to: written.text)
            } else {
                updateAttributes(at: starts[index], to: writer.write(block, in: context, endsWithNewline: endsWithNewline))
            }
        }
        forgetPartial()
    }

    private func eachImageHolder(_ body: (NSRange, [String], BlockAttachment?) -> Void) {
        guard let text = storage.textStorage else { return }
        let full = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.attachment, in: full) { value, range, _ in
            if let image = value as? InlineImage { body(range, [image.source], nil) }
            if let object = value as? BlockAttachment { body(range, object.content.imageSources, object) }
        }
        text.enumerateAttribute(.object, in: full) { value, range, _ in
            if let object = value as? BlockAttachment { body(range, object.content.imageSources, object) }
        }
    }

    private func restyleHTMLImages(where isWanted: (BlockAttachment) -> Bool) {
        guard let text = storage.textStorage, contexts.contains(where: { $0?.isHTMLImage == true }) else { return }
        var touched = TouchedBlocks([])
        for (index, context) in contexts.enumerated() where context?.isHTMLImage == true && lengths[index] > 0 {
            guard let object = text.attribute(.object, at: starts[index], effectiveRange: nil) as? BlockAttachment, isWanted(object) else { continue }
            object.content.forgetImageSizes()
            contexts[index] = nil
            touched.add(index...index)
        }
        guard !touched.indices.isEmpty else { return }
        storage.performEditingTransaction { restyle(touched) }
        settleVisibleLayout()
    }

    var imageSources: Set<String> {
        var sources: Set<String> = []
        eachImageHolder { _, held, _ in sources.formUnion(held) }
        return sources
    }

    func refreshSize(ofImage source: String) {
        var ranges: [NSRange] = []
        eachImageHolder { range, sources, object in
            guard sources.contains(source) else { return }
            object?.content.forgetImageSizes()
            ranges.append(range)
        }
        guard !ranges.isEmpty else { return }
        storage.performEditingTransaction {
            for range in ranges { storage.textStorage?.edited(.editedAttributes, range: range, changeInLength: 0) }
        }
        restyleHTMLImages { $0.content.imageSources.contains(source) }
        settleVisibleLayout()
    }

    private func settleVisibleLayout() {
        for layoutManager in storage.textLayoutManagers { layoutManager.textViewportLayoutController.layoutViewport() }
    }

    private func updateAttributes(at start: Int, to text: NSAttributedString) {
        guard let storage = storage.textStorage, text.length > 0 else { return }
        let wanted = text as CFAttributedString
        let current = storage as CFAttributedString
        var edits: [(attributes: CFDictionary, range: NSRange)] = []
        var location = 0
        while location < text.length {
            var run = CFRange()
            let attributes = CFAttributedStringGetAttributes(wanted, location, &run)
            let end = run.location + run.length
            while location < end {
                var existing = CFRange()
                let present = CFAttributedStringGetAttributes(current, start + location, &existing)
                let next = min(end, existing.location + existing.length - start)
                if let attributes, present.map({ !CFEqual(attributes, $0) }) ?? true {
                    edits.append((attributes, NSRange(location: start + location, length: next - location)))
                }
                location = next
            }
        }
        guard !edits.isEmpty else { return }
        storage.beginEditing()
        for edit in edits { storage.setAttributes(edit.attributes as? [NSAttributedString.Key: Any], range: edit.range) }
        storage.endEditing()
    }
}

extension String {
    fileprivate var paragraphBreakCount: Int {
        utf16.count { $0 == 0x0A || $0 == 0x2029 }
    }
}

private struct TouchedBlocks {
    private static let contextReach = 2

    private(set) var indices: Set<Int>

    init(_ indices: Set<Int>) {
        self.indices = indices
    }

    mutating func add(_ range: ClosedRange<Int>) {
        indices.formUnion(range)
    }

    mutating func replace(_ range: Range<Int>, count: Int) {
        guard count != range.count else { return indices.formUnion(range.lowerBound...(range.lowerBound + count)) }
        let growth = count - range.count
        let kept = indices.filter { !range.contains($0) }.map { $0 < range.lowerBound ? $0 : $0 + growth }
        indices = Set(kept).union(range.lowerBound...(range.lowerBound + count))
    }

    func affected(in neighborhood: Neighborhood) -> [Int] {
        let blocks = neighborhood.blocks
        var affected: Set<Int> = []
        for index in indices where index <= blocks.count {
            var first = max(0, min(index, blocks.count) - 1)
            while first > 0, isNeutral(blocks[first]), neighborhood.sharedBefore(first) > 0 { first -= 1 }
            var last = index
            while last < blocks.count, neighborhood.isBlankLine(last) { last += 1 }
            affected.formUnion(max(0, first - Self.contextReach)..<max(0, min(blocks.count, last + Self.contextReach + 1)))
        }
        return affected.sorted()
    }

    private func isNeutral(_ block: RenderedBlock) -> Bool {
        block.isRightToLeft == nil
    }
}
