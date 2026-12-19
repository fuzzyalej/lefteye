import AppKit
import LefteyeCore

struct EditingState {
    struct NativeEdit {
        let range: NSRange
        let replacement: String
        let source: Range<Int>
        let selectionBefore: Range<Int>
    }

    struct Composition {
        let location: Int
        let source: Int
    }

    enum ModelChange: Equatable {
        case edits([SourceEdit], cursor: Int?)
        case restore([SourceEdit], cursor: Int?)
        case activation(Int?)
    }

    var pending: NativeEdit?
    var syncDepth = 0
    var onModelChange: (@MainActor (ModelChange) -> Void)?
    var typing: TypingRun?
    var composition: Composition?
    var isMarking = false
    var reparse: Task<Void, Never>?
    var loading: Task<Void, Never>?
    var restyling: Task<Void, Never>?
    var reparseDelay = Duration.milliseconds(50)
    var unparsed: Range<Int>?
    var editCount = 0
    var handlesOwnDrop = false
    var typesBelowText = false
    var skippedRanges: [NSRange] = []
}

extension PageTextView {
    static let placeholderText = "Start writing"

    var isSyncing: Bool { editing.syncDepth > 0 }

    var sourceSelection: Range<Int> {
        let range = selectedRange()
        let start = page.sourceOffset(at: range.location)
        guard range.length > 0 else { return start..<start }
        return start..<max(start, page.sourceOffset(at: NSMaxRange(range)))
    }

    func perform(_ edit: SourceEdit, selectingSource selection: Range<Int>?) {
        perform([edit], selectingSource: selection)
    }

    func perform(_ edits: [SourceEdit], selectingSource selection: Range<Int>?) {
        perform(edits, selectingSource: selection, startsTyping: false)
    }

    func performWithoutActivating(_ edit: SourceEdit) {
        perform([edit], selectingSource: nil, startsTyping: false, activates: false)
    }

    private func perform(_ edits: [SourceEdit], selectingSource selection: Range<Int>?, startsTyping: Bool, activates: Bool = true) {
        endTyping()
        let before = sourceSelection
        let shift = SourceShift(edits)
        let wanted = selection ?? shift.moved(before)
        let kept = model.activeIndex == nil ? nil : model.cursor.map { shift.moved($0..<$0).lowerBound }
        let cursor = activates ? selection.map(\.upperBound) : kept
        let result = commit(edits, cursor: cursor)
        show(result.changes, around: SourceShift.editedRange(of: result.inverse))
        select(source: wanted)
        if activates { scrollRangeToVisible(selectedRange()) }
        guard !result.inverse.isEmpty else { return }
        let step = register(UndoStep(edits: result.inverse, before: before, after: wanted, activates: activates || cursor != nil))
        if startsTyping, edits.count == 1, result.inverse.count == 1, result.inverse[0].range.count == edits[0].replacement.utf16.count {
            editing.typing = TypingRun(step: step, edit: result.inverse[0], typed: edits[0].replacement)
        }
        scheduleReparse(around: SourceShift.editedRange(of: result.inverse))
    }

    func commit(_ edits: [SourceEdit], cursor: Int?, restoring: Bool = false) -> EditResult {
        clearChangeMarks()
        editing.onModelChange?(restoring ? .restore(edits, cursor: cursor) : .edits(edits, cursor: cursor))
        editing.editCount += 1
        editing.typesBelowText = false
        editing.skippedRanges = []
        return restoring ? model.restore(edits, cursor: cursor) : model.apply(edits, cursor: cursor)
    }

    func activateModel(at offset: Int?) -> [PageChange] {
        editing.onModelChange?(.activation(offset))
        return model.activate(at: offset)
    }

    func show(_ changes: [PageChange], around range: Range<Int>?) {
        editing.syncDepth += 1
        defer { editing.syncDepth -= 1 }
        page.apply(changes, around: range)
        redrawBackground()
        finder?.pageDidChange()
    }

    func select(source range: Range<Int>) {
        editing.syncDepth += 1
        defer { editing.syncDepth -= 1 }
        let start = page.location(ofSource: range.lowerBound)
        let end = range.isEmpty ? start : max(start, page.location(ofSource: range.upperBound))
        setSelectedRange(NSRange(location: start, length: end - start))
    }

    func endTyping() {
        editing.typing = nil
    }

    func prepareForRestyle() {
        discardComposition()
        distantLayout = DistantLayout()
    }

    func discardComposition() {
        guard hasMarkedText() else { return }
        inputContext?.discardMarkedText()
        unmarkText()
        editing.composition = nil
    }

    func replaceSource(with text: String) {
        clearChangeMarks()
        stopLoading()
        stopRestyling()
        discardComposition()
        endTyping()
        editing.reparse?.cancel()
        editing.reparse = nil
        editing.unparsed = nil
        editing.editCount += 1
        editing.typesBelowText = false
        editing.skippedRanges = []
        distantLayout = DistantLayout()
        model.reopen(text)
        editing.syncDepth += 1
        page.reload()
        setSelectedRange(NSRange(location: 0, length: 0))
        editing.syncDepth -= 1
        scroll(.zero)
        settleHeight()
        redrawBackground()
        finder?.pageDidChange()
        editUndoManager?.removeAllActions()
        startLoading()
        if finder?.textFinder.findBarContainer?.isFindBarVisible == true { completeLoading() }
    }
}

extension PageTextView {
    override func shouldChangeText(in range: NSRange, replacementString string: String?) -> Bool {
        decide(range, string) { super.shouldChangeText(in: range, replacementString: string) }
    }

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        guard ranges.count == 1 else {
            guard !isSyncing, let strings, strings.count == ranges.count else { return false }
            replaceThroughModel(ranges.map(\.rangeValue), with: strings)
            return false
        }
        let range = ranges[0].rangeValue
        return decide(range, strings?.first) { super.shouldChangeText(inRanges: ranges, replacementStrings: strings) }
    }

    private func decide(_ range: NSRange, _ string: String?, allowedByTextView: () -> Bool) -> Bool {
        guard !isSyncing else { return allowedByTextView() }
        guard editing.pending == nil else { return allowedByTextView() }
        if let skipped = editing.skippedRanges.firstIndex(of: range) {
            editing.skippedRanges.remove(at: skipped)
            return false
        }
        editing.skippedRanges = []
        guard let string else { return false }
        let deleted = string.isEmpty ? (rangesForUserTextChange ?? []).map(\.rangeValue) : []
        if deleted.count > 1, deleted.contains(range) {
            replaceThroughModel(deleted.map { ($0, "") })
            skip(deleted.filter { $0 != range })
            return false
        }
        if !hasMarkedText() { forgetDistantLayoutBeforeEditing() }
        if let source = nativeSourceRange(range, string) {
            guard allowedByTextView() else { return false }
            editing.pending = EditingState.NativeEdit(range: range, replacement: string, source: source, selectionBefore: sourceSelection)
            return true
        }
        replaceThroughModel([range], with: [string])
        return false
    }

    private func skip(_ ranges: [NSRange]) {
        editing.skippedRanges = ranges
        Task { @MainActor [weak self] in self?.editing.skippedRanges = [] }
    }

    private func nativeSourceRange(_ range: NSRange, _ string: String) -> Range<Int>? {
        let isComposing = hasMarkedText() || editing.isMarking
        if isComposing, let composition = editing.composition, range.location >= composition.location {
            let start = composition.source + range.location - composition.location
            return start..<(start + range.length)
        }
        guard let active = model.activeIndex, active < model.blocks.count, !page.isOutOfStep else { return nil }
        guard selectedRange().length == 0 || isComposing else { return nil }
        guard isComposing || !string.contains(where: \.isNewline) else { return nil }
        guard string.isEmpty || typingPrefix == nil else { return nil }
        let block = model.blocks[active]
        let blockRange = page.range(ofBlock: active)
        guard range.location >= blockRange.location, NSMaxRange(range) <= NSMaxRange(blockRange) else { return nil }
        guard block.text.utf16.count == block.source.utf16.count else { return nil }
        let lower = range.location - blockRange.location
        let upper = lower + range.length
        guard block.map.source(forDisplay: lower) == lower, block.map.source(forDisplay: upper) == upper else { return nil }
        let start = block.block.range.lowerBound + lower
        return start..<(start + range.length)
    }

    func needsSeparation(blankBlock index: Int) -> Bool {
        guard index == model.blocks.count - 1, index > 0 else { return false }
        return model.blocks[index - 1].block.range.upperBound + 1 == model.blocks[index].block.range.lowerBound
    }

    private func replaceThroughModel(_ ranges: [NSRange], with strings: [String]) {
        guard ranges.count == 1, let range = ranges.first, let string = strings.first else {
            return replaceThroughModel(Array(zip(ranges, strings)))
        }
        if range.length == 0, !string.isEmpty, let prefix = typingPrefix {
            let typed = prefix.text + string
            let cursor = prefix.offset + typed.utf16.count
            return perform([SourceEdit(range: prefix.offset..<prefix.offset, replacement: typed)], selectingSource: cursor..<cursor, startsTyping: true)
        }
        let (start, end) = displayPositions(range)
        let (edits, cursor) = model.edits(replacing: start, end, with: string)
        perform(edits, selectingSource: cursor..<cursor, startsTyping: !string.isEmpty && range.length == 0)
    }

    private func replaceThroughModel(_ replacements: [(range: NSRange, text: String)]) {
        let ordered = replacements.sorted { $0.range.location < $1.range.location }
        guard let first = ordered.first else { return }
        let mapped = ordered.map { replacement in
            let (start, end) = displayPositions(replacement.range)
            return model.edits(replacing: start, end, with: replacement.text)
        }
        let merged = mapped.flatMap(\.edits).sorted { $0.range.lowerBound < $1.range.lowerBound }
        let overlaps = zip(merged, merged.dropFirst()).contains { $1.range.lowerBound < $0.range.upperBound || $1.range.lowerBound == $0.range.lowerBound }
        guard overlaps else {
            let firstStart = mapped[0].edits.map(\.range.lowerBound).min() ?? 0
            let growth = mapped.dropFirst().flatMap(\.edits).filter { $0.range.upperBound <= firstStart }
                .reduce(0) { $0 + $1.replacement.utf16.count - $1.range.count }
            let cursor = mapped[0].cursor + growth
            return perform(merged, selectingSource: cursor..<cursor)
        }
        let plain = ordered.map { replacement in
            let start = page.sourceOffset(at: replacement.range.location)
            let end = max(start, page.sourceOffset(at: NSMaxRange(replacement.range)))
            return SourceEdit(range: start..<end, replacement: replacement.text)
        }
        let start = page.sourceOffset(at: first.range.location)
        let cursor = start + first.text.utf16.count
        perform(plain, selectingSource: cursor..<cursor)
    }

    var typingPrefix: (offset: Int, text: String)? {
        if let active = model.activeIndex, active < model.blocks.count, model.blocks[active].block.range.isEmpty, needsSeparation(blankBlock: active) {
            return (model.blocks[active].block.range.lowerBound, "\n")
        }
        guard editing.typesBelowText else { return nil }
        let count = model.source.utf16.count
        return (count, model.source.hasSuffix("\n") ? "\n" : "\n\n")
    }

    func displayPositions(_ range: NSRange) -> (DisplayPosition, DisplayPosition) {
        let empty = DisplayPosition(block: 0, offset: 0)
        let start = page.position(at: range.location) ?? empty
        let end = range.length == 0 ? start : page.position(at: NSMaxRange(range)) ?? start
        return (start, end)
    }

    override func didChangeText() {
        syncNativeEdit()
        super.didChangeText()
    }

    private func syncNativeEdit() {
        guard let edit = editing.pending else { return }
        editing.pending = nil
        let isComposing = hasMarkedText()
        if isComposing, editing.composition == nil {
            editing.composition = EditingState.Composition(location: edit.range.location, source: edit.source.lowerBound)
        }
        editing.syncDepth += 1
        page.recordEdit(inStorage: edit.range, replacementLength: edit.replacement.utf16.count)
        let cursor = edit.source.lowerBound + edit.replacement.utf16.count
        let result = commit([SourceEdit(range: edit.source, replacement: edit.replacement)], cursor: cursor)
        show(result.changes, around: edit.source.lowerBound..<cursor)
        if !isComposing {
            editing.composition = nil
            select(source: cursor..<cursor)
        }
        editing.syncDepth -= 1
        recordTyping(result.inverse, typed: edit.replacement, before: edit.selectionBefore, cursor: cursor)
        scheduleReparse(around: edit.source.lowerBound..<cursor)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText(), !isSyncing { prepareForComposition(replacementRange) }
        editing.isMarking = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        editing.isMarking = false
        syncNativeEdit()
        catchUpAfterComposition()
    }

    private func prepareForComposition(_ replacementRange: NSRange) {
        let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if range.length > 0 {
            replaceThroughModel([range], with: [""])
        } else if let prefix = typingPrefix {
            let cursor = prefix.offset + prefix.text.utf16.count
            perform([SourceEdit(range: prefix.offset..<prefix.offset, replacement: prefix.text)], selectingSource: cursor..<cursor)
        } else if !caretIsInActiveBlock {
            activateAtCaret()
        }
    }

    private func catchUpAfterComposition() {
        guard !hasMarkedText(), page.isOutOfStep else { return }
        let cursor = model.cursor ?? 0
        show([], around: nil)
        select(source: cursor..<cursor)
    }

    private var caretIsInActiveBlock: Bool {
        guard let active = model.activeIndex, active < model.blocks.count else { return false }
        let range = page.range(ofBlock: active)
        let caret = selectedRange().location
        return caret >= range.location && caret <= NSMaxRange(range)
    }

    override func unmarkText() {
        let marked = markedRange()
        let composition = editing.composition
        super.unmarkText()
        editing.composition = nil
        guard marked.location != NSNotFound, marked.length > 0, let composition else { return catchUpAfterComposition() }
        let start = composition.source + marked.location - composition.location
        editing.syncDepth += 1
        page.recordEdit(inStorage: marked, replacementLength: marked.length)
        show([], around: start..<(start + marked.length))
        editing.syncDepth -= 1
        scheduleReparse(around: start..<(start + marked.length))
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !isSyncing, editing.pending == nil, !editing.isMarking else { return }
        endTyping()
        editing.typesBelowText = false
        editing.skippedRanges = []
    }
}

extension PageTextView {
    @discardableResult
    func register(_ step: UndoStep, named name: String? = nil) -> UndoStep {
        guard let undoManager = editUndoManager else { return step }
        let opensGroup = undoManager.groupingLevel == 0
        if opensGroup { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { $0.replay(step) }
        if let name { undoManager.setActionName(name) }
        if opensGroup { undoManager.endUndoGrouping() }
        return step
    }

    private func recordTyping(_ inverse: [SourceEdit], typed: String, before: Range<Int>, cursor: Int) {
        guard inverse.count == 1 else {
            endTyping()
            if !inverse.isEmpty { register(UndoStep(edits: inverse, before: before, after: cursor..<cursor)) }
            return
        }
        if var typing = editing.typing, let step = typing.step, !(editUndoManager?.isUndoing ?? false), typing.extend(with: inverse[0], typed: typed) {
            step.edits = [typing.inverse]
            step.after = cursor..<cursor
            editing.typing = typing
            return
        }
        let step = register(UndoStep(edits: inverse, before: before, after: cursor..<cursor))
        editing.typing = TypingRun(step: step, edit: inverse[0], typed: typed)
    }

    func replay(_ step: UndoStep) {
        endTyping()
        let result = commit(step.edits, cursor: step.activates ? step.before.lowerBound : nil, restoring: true)
        show(result.changes, around: SourceShift.editedRange(of: result.inverse))
        select(source: step.before)
        scrollRangeToVisible(selectedRange())
        register(UndoStep(edits: result.inverse, before: step.after, after: step.before, activates: step.activates))
        scheduleReparse(around: SourceShift.editedRange(of: result.inverse))
    }
}

extension PageTextView {
    func scheduleReparse(around range: Range<Int>?) {
        if let range { editing.unparsed = editing.unparsed.map { min($0.lowerBound, range.lowerBound)..<max($0.upperBound, range.upperBound) } ?? range }
        editing.reparse?.cancel()
        let delay = editing.reparseDelay
        editing.reparse = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil, let self else { return }
            await self.reparseNow()
        }
    }

    func reparseNow() async {
        guard !hasMarkedText() else { return scheduleReparse(around: nil) }
        let unparsed = editing.unparsed
        let editCount = editing.editCount
        editing.unparsed = nil
        var selection: Range<Int>?
        let changes = await model.reparse { selection = hasMarkedText() ? nil : sourceSelection }
        if editCount != editing.editCount, let unparsed {
            editing.unparsed = editing.unparsed.map { min($0.lowerBound, unparsed.lowerBound)..<max($0.upperBound, unparsed.upperBound) } ?? unparsed
        }
        guard !changes.isEmpty else { return }
        let count = model.source.utf16.count
        let around = unparsed.map { min($0.lowerBound, count)..<min($0.upperBound, count) }
        show(changes, around: around)
        if let selection { select(source: selection) }
    }
}

@MainActor
final class UndoStep {
    var edits: [SourceEdit]
    var before: Range<Int>
    var after: Range<Int>
    let activates: Bool

    init(edits: [SourceEdit], before: Range<Int>, after: Range<Int>, activates: Bool = true) {
        self.edits = edits
        self.before = before
        self.after = after
        self.activates = activates
    }
}

struct TypingRun {
    weak var step: UndoStep?
    private var start: Int
    private var original: String
    private var current: String

    init(step: UndoStep, edit inverse: SourceEdit, typed: String) {
        self.step = step
        start = inverse.range.lowerBound
        original = inverse.replacement
        current = typed
    }

    var inverse: SourceEdit {
        SourceEdit(range: start..<(start + current.utf16.count), replacement: original)
    }

    mutating func extend(with inverse: SourceEdit, typed: String) -> Bool {
        let removed = inverse.replacement
        let lower = inverse.range.lowerBound
        let upper = lower + removed.utf16.count
        let end = start + current.utf16.count
        guard upper >= start, lower <= end else { return false }
        let units = Array(current.utf16)
        let removedUnits = Array(removed.utf16)
        let before = max(0, start - lower)
        let after = max(0, upper - end)
        let head = String(utf16CodeUnits: removedUnits[..<before])
        let tail = String(utf16CodeUnits: removedUnits[(removedUnits.count - after)...])
        let kept = String(utf16CodeUnits: units[..<max(0, lower - start)]) + typed + String(utf16CodeUnits: units[min(units.count, upper - start)...])
        guard head.utf16.count == before, tail.utf16.count == after else { return false }
        original = head + original + tail
        start = min(start, lower)
        current = kept
        return true
    }
}

extension String {
    fileprivate init<Units: Collection<UInt16>>(utf16CodeUnits units: Units) {
        self = String(decoding: units, as: UTF16.self)
    }
}

struct SourceShift {
    private let edits: [SourceEdit]

    init(_ edits: [SourceEdit]) {
        self.edits = edits.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    func moved(_ range: Range<Int>) -> Range<Int> {
        let start = moved(range.lowerBound)
        return start..<max(start, moved(range.upperBound))
    }

    private func moved(_ offset: Int) -> Int {
        var growth = 0
        for edit in edits {
            if edit.range.upperBound <= offset {
                growth += edit.replacement.utf16.count - edit.range.count
            } else if edit.range.lowerBound < offset {
                return edit.range.lowerBound + growth + edit.replacement.utf16.count
            }
        }
        return offset + growth
    }

    static func editedRange(of inverse: [SourceEdit]) -> Range<Int>? {
        guard let first = inverse.first, let last = inverse.last else { return nil }
        return first.range.lowerBound..<max(first.range.lowerBound, last.range.upperBound)
    }
}
