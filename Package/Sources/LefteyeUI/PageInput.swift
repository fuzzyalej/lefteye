import AppKit
import LefteyeCore

extension PageTextView {
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch imageClick(at: point) {
        case .one(let source): return page.images.load([source])
        case .all: return page.images.load(page.imageSources)
        case nil: break
        }
        if let task = taskOffset(at: point) { return toggleTask(atSource: task) }
        if event.modifierFlags.contains(.command), openLink(at: point) { return }
        let objectOffset = sourceOffset(at: point)
        let isBelow = isBelowText(point)
        if let trackMouse { trackMouse(event) } else { super.mouseDown(with: event) }
        finishClick(objectOffset: objectOffset, isBelowText: isBelow)
    }

    func finishClick(objectOffset: Int?, isBelowText: Bool) {
        guard selectedRange().length == 0, !hasMarkedText() else { return }
        if isBelowText {
            let endsWithText = model.blocks.last.map { !$0.text.isEmpty } ?? false
            activate(atSource: model.source.utf16.count, keeping: nil)
            editing.typesBelowText = endsWithText
            return
        }
        if let objectOffset { return activate(atSource: objectOffset, keeping: selectedRange().location) }
        activateAtCaret()
    }

    func isBelowText(_ point: CGPoint) -> Bool {
        guard let layoutManager = textLayoutManager, page.storage.textStorage?.length ?? 0 > 0 else { return true }
        if let (_, frame) = emptyEnd { return point.y > frame.minY }
        var bottom: CGFloat?
        layoutManager.enumerateTextLayoutFragments(from: page.storage.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { fragment in
            bottom = fragment.layoutFragmentFrame.maxY
            return false
        }
        guard let bottom else { return false }
        return point.y > bottom + textContainerOrigin.y
    }

    func activateAtCaret() {
        let selection = selectedRange()
        guard selection.length == 0, !hasMarkedText() else { return }
        activate(atSource: page.sourceOffset(at: selection.location), keeping: selection.location)
    }

    func activate(atSource offset: Int?, keeping location: Int?) {
        endTyping()
        let top = location.flatMap(blockTop(atLocation:))
        let caret = offset.map { $0..<$0 } ?? sourceSelection
        let changes = activateModel(at: offset)
        if !changes.isEmpty { show(changes, around: nil) }
        select(source: caret)
        guard let top else { return }
        let index = model.activeIndex ?? model.position(forSource: caret.lowerBound)?.block
        guard let index, index < model.blocks.count else { return }
        keep(top, ofBlockAt: page.range(ofBlock: index).location)
    }

    func blockTop(atLocation location: Int) -> CGFloat? {
        guard let position = page.position(at: location), let layoutManager = textLayoutManager else { return nil }
        let start = page.range(ofBlock: position.block).location
        let contents = page.storage
        guard let textLocation = contents.location(contents.documentRange.location, offsetBy: start),
            let fragment = layoutManager.textLayoutFragment(for: textLocation)
        else { return nil }
        return fragment.layoutFragmentFrame.minY + textContainerOrigin.y - visibleRect.minY
    }

    func keep(_ top: CGFloat, ofBlockAt location: Int) {
        guard let scrollView = enclosingScrollView else { return }
        for _ in 0..<3 {
            guard let now = blockTop(atLocation: location), abs(now - top) >= 0.25 else { return }
            let clip = scrollView.contentView
            let target = max(0, clip.bounds.minY + now - top)
            guard target != clip.bounds.minY else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            scrollView.reflectScrolledClipView(clip)
            textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
    }

    override func doCommand(by selector: Selector) {
        let selector = command(for: selector, modifierFlags: NSApp.currentEvent?.modifierFlags ?? [])
        let name = NSStringFromSelector(selector)
        let isMove = name.hasPrefix("move") || name.hasPrefix("page")
        guard model.activeIndex != nil || !isMove || isEmptyPage else {
            return readingMove(name) ? () : super.doCommand(by: selector)
        }
        let wasActive = model.activeIndex != nil
        super.doCommand(by: selector)
        editing.skippedRanges = []
        if wasActive, isMove { activateAtCaret() }
    }

    private func readingMove(_ name: String) -> Bool {
        guard !accessibility.readsWithVoiceOver else { return false }
        switch name {
        case "moveLeft:", "moveRight:": activateInReading(atEnd: name == "moveRight:")
        case "moveUp:": scrollLineUp(nil)
        case "moveDown:": scrollLineDown(nil)
        case "pageUp:": scrollPageUp(nil)
        case "pageDown:": scrollPageDown(nil)
        default: return false
        }
        return true
    }

    private func activateInReading(atEnd: Bool) {
        let selection = selectedRange()
        if selection.length > 0 { setSelectedRange(NSRange(location: atEnd ? NSMaxRange(selection) : selection.location, length: 0)) }
        activateAtCaret()
    }

    override func insertParagraphSeparator(_ sender: Any?) {
        insertNewline(sender)
    }

    var isEmptyPage: Bool { page.storage.textStorage?.length ?? 0 == 0 }

    override func insertNewline(_ sender: Any?) {
        guard model.activeIndex == nil, !isEmptyPage, selectedRange().length == 0 else { return writeNewline(sender) }
        activateAtCaret()
    }

    override func cancelOperation(_ sender: Any?) {
        guard model.activeIndex != nil, !hasMarkedText() else { return }
        let location = selectedRange().location
        endTyping()
        let top = blockTop(atLocation: location)
        let selection = sourceSelection
        let changes = activateModel(at: nil)
        show(changes, around: nil)
        select(source: selection)
        guard let top, let index = model.position(forSource: selection.lowerBound)?.block else { return }
        keep(top, ofBlockAt: page.range(ofBlock: index).location)
    }

    override var shouldDrawInsertionPoint: Bool {
        (model.activeIndex != nil || isEmptyPage) && super.shouldDrawInsertionPoint
    }
}

extension PageTextView {
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string, .rtf] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let range = selectedRange()
        guard range.length > 0 else { return false }
        let (start, end) = displayPositions(range)
        pboard.declareTypes([.string, .rtf], owner: nil)
        pboard.setString(model.markdown(from: start, to: end), forType: .string)
        let styled = styledText(in: range)
        if let rtf = styled.rtf(from: NSRange(location: 0, length: styled.length)) { pboard.setData(rtf, forType: .rtf) }
        return true
    }

    func styledText(in range: NSRange) -> NSAttributedString {
        guard let storage = page.storage.textStorage else { return NSAttributedString() }
        let styled = NSMutableAttributedString()
        let kept: [NSAttributedString.Key] = [.font, .foregroundColor]
        storage.enumerateAttributes(in: range) { attributes, part, _ in
            var plain = attributes.filter { kept.contains($0.key) }
            if attributes[.attachment] is BlockAttachment || attributes[.object] is BlockAttachment,
                let block = page.position(at: part.location)?.block, block < model.blocks.count
            {
                plain[.font] = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                styled.append(NSAttributedString(string: model.blocks[block].source, attributes: plain))
                return
            }
            if let destination = attributes[.linkDestination] as? String, let url = linkURL(destination) { plain[.link] = url }
            let text = storage.mutableString.substring(with: part).replacingOccurrences(of: "\u{2028}", with: "\n")
            styled.append(NSAttributedString(string: text.replacingOccurrences(of: "\u{FFFC}", with: ""), attributes: plain))
        }
        return styled
    }

    override func selectAll(_ sender: Any?) {
        completeLoading()
        super.selectAll(sender)
    }

    override func copy(_ sender: Any?) {
        completeLoadingForSelection()
        _ = writeSelection(to: pasteboard, types: writablePasteboardTypes)
    }

    override func cut(_ sender: Any?) {
        completeLoadingForSelection()
        let range = selectedRange()
        guard range.length > 0, writeSelection(to: pasteboard, types: writablePasteboardTypes) else { return }
        endTyping()
        insertText("", replacementRange: range)
        endTyping()
        editing.skippedRanges = []
    }

    override func paste(_ sender: Any?) {
        guard let text = pasteboard.string(forType: .string) else { return }
        endTyping()
        super.insertText(text, replacementRange: selectedRange())
        endTyping()
    }

    override func pasteAsPlainText(_ sender: Any?) {
        paste(sender)
    }

    override func pasteAsRichText(_ sender: Any?) {
        paste(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let text = sender.draggingPasteboard.string(forType: .string) else { return false }
        let location = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        let selection = selectedRange()
        let isMove = (sender.draggingSource as AnyObject?) === self && sender.draggingSourceOperationMask.contains(.move)
            && !NSEvent.modifierFlags.contains(.option)
        editing.handlesOwnDrop = isMove
        drop(text, at: location, moving: isMove ? selection : nil)
        return true
    }

    func drop(_ text: String, at location: Int, moving selection: NSRange?) {
        if let selection, location >= selection.location, location <= NSMaxRange(selection) { return }
        let (point, _) = displayPositions(NSRange(location: location, length: 0))
        let inserted = model.edits(replacing: point, point, with: text)
        var removed: [SourceEdit] = []
        if let selection {
            let (start, end) = displayPositions(selection)
            removed = model.edits(replacing: start, end, with: "").edits
        }
        let insertion = inserted.edits
        let overlaps = removed.contains { edit in insertion.contains { $0.range.overlaps(edit.range) || $0.range.lowerBound == edit.range.lowerBound } }
        let edits = overlaps ? insertion : (removed + insertion).sorted { $0.range.lowerBound < $1.range.lowerBound }
        let start = insertion.first?.range.lowerBound ?? 0
        let growth = overlaps ? 0 : removed.filter { $0.range.upperBound <= start }.reduce(0) { $0 + $1.replacement.utf16.count - $1.range.count }
        let end = inserted.cursor + growth
        perform(edits, selectingSource: (start + growth)..<max(start + growth, end))
    }

    override func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let handled = editing.handlesOwnDrop
        editing.handlesOwnDrop = false
        super.draggingSession(session, endedAt: screenPoint, operation: handled ? [] : operation)
    }
}

extension PageTextView {
    func openLink(at point: CGPoint) -> Bool {
        guard let storage = page.storage.textStorage, storage.length > 0 else { return false }
        let index = characterIndexForInsertion(at: point)
        let candidates = [index, index - 1].filter { $0 >= 0 && $0 < storage.length }
        for candidate in candidates {
            guard let destination = storage.attribute(.linkDestination, at: candidate, effectiveRange: nil) as? String else { continue }
            openLink(destination: destination)
            return true
        }
        return false
    }

    @discardableResult
    func openLink(destination: String) -> LinkTarget {
        let target = LinkTarget(destination, relativeTo: baseURL)
        open(target)
        return target
    }

    func linkURL(_ destination: String) -> URL? {
        if let url = URL(string: destination), url.scheme != nil { return url }
        let path = destination.split(separator: "#", maxSplits: 1).first.map(String.init) ?? destination
        guard !path.isEmpty, let decoded = path.removingPercentEncoding else { return nil }
        guard let baseURL else { return URL(fileURLWithPath: decoded) }
        return URL(fileURLWithPath: decoded, relativeTo: baseURL).standardizedFileURL
    }

    func drawPlaceholder() {
        guard isEmptyPage else { return }
        let text = page.placeholder(Self.placeholderText)
        let frame = emptyEnd?.frame ?? CGRect(
            x: textContainerOrigin.x + page.theme.layout.gutter, y: textContainerOrigin.y, width: page.columnWidth, height: page.bodyLineHeight)
        let top = emptyEnd.map { $0.block.decoration.topMargin } ?? 0
        let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let height = font.map { $0.ascender - $0.descender } ?? page.bodyLineHeight
        let y = frame.minY + top + (page.bodyLineHeight - height) / 2
        text.draw(with: CGRect(x: frame.minX, y: y, width: frame.width, height: height), options: [.usesLineFragmentOrigin])
    }
}
