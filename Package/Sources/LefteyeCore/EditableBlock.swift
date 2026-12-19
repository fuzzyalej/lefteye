struct EditableBlock {
    let index: Int
    let shown: RenderedBlock
    let inactive: RenderedBlock
    let start: Int
    let units: [UInt16]
    let content: Range<Int>
    let length: Int
    let blocks: [RenderedBlock]
    var typesPlaceholder = false

    init(_ index: Int, in page: Page) {
        let shown = page.blocks[index]
        self.index = index
        self.shown = shown
        blocks = page.blocks
        start = shown.block.range.lowerBound
        units = Array(shown.source.utf16)
        inactive = page.inactiveRender(of: index)
        content = shown.isActive && shown.block.kind == .frontMatter ? shown.linesInside : inactive.map.content
        length = shown.text.utf16.count
    }

    var end: Int { start + units.count }
    var kind: Block.Kind { shown.block.kind }
    var containers: [Block.Container] { shown.block.containers }
    var isHeading: Bool { if case .heading = kind { true } else { false } }
    var isText: Bool { isHeading || kind == .paragraph || kind == .image }
    var isVerbatim: Bool { if case .code = kind { true } else { kind == .html } }
    var isIndentedCode: Bool { if case .code = kind { !shown.startsOnAnyLine } else { false } }
    var isObject: Bool { !shown.isActive && [.table, .rule, .frontMatter].contains(kind) }
    var isSetextHeading: Bool { isHeading && units[content.upperBound...].contains(0x0A) }
    var quoteDepth: Int { containers.count { !$0.isItem } }

    var holdsMarker: Bool { containers.contains(where: \.holdsMarker) }

    func isWhole(_ selection: Range<Int>) -> Bool {
        !selection.isEmpty && selection == 0..<length
    }

    func selection(from offset: Int) -> Range<Int> {
        guard shown.isActive else { return offset..<length }
        if keepsItsFence { return min(max(offset, content.lowerBound), content.upperBound)..<content.upperBound }
        return offset..<(content.lowerBound...content.upperBound ~= offset ? content.upperBound : length)
    }

    func selection(to offset: Int) -> Range<Int> {
        guard shown.isActive else { return 0..<offset }
        return content.lowerBound..<max(content.lowerBound, keepsItsFence ? min(offset, content.upperBound) : offset)
    }

    func outsideItsPrefix(_ offset: Int) -> Int {
        guard shown.isActive, !keepsItsFence, 0 < offset, offset < content.lowerBound else { return offset }
        let isCallout = containers.contains { if case .callout = $0 { true } else { false } }
        guard isCallout, let header = (0..<(content.lowerBound - 1)).first(where: { units[$0] == 0x5B && units[$0 + 1] == 0x21 }),
              let close = units[header..<content.lowerBound].firstIndex(of: 0x5D) else {
            return content.lowerBound
        }
        return offset <= header ? header : offset > close ? content.lowerBound : offset
    }

    var keepsItsFence: Bool { if case .code = kind { true } else { kind == .frontMatter } }

    func edits(replacing selection: Range<Int>, with text: String, under added: ContainerPrefix? = nil) -> EditList {
        var edits = EditList()
        if isObject, selection.isEmpty {
            guard !text.isEmpty else { return edits }
            return selection.lowerBound == 0 && kind != .frontMatter ? editsTypingAbove(text) : editsTypingBelow(text)
        }
        let ranges = shown.map.sourceRanges(forDisplay: selection)
        let insertion = shown.map.insertionOffset(replacing: selection)
        if !text.isEmpty, shown.isBlankLine, !units.isEmpty {
            let prefix = (added ?? blocks.containerPrefix(of: index)).text
            let takesTheContainerPrefix = !shown.isActive || selection.lowerBound >= content.lowerBound && units.count < prefix.utf16.count
            if takesTheContainerPrefix {
                edits.replace(0..<units.count, withTyped: prefix + text)
                return edits
            }
        }
        if length == 0, !shown.isActive, !text.isEmpty, !isVerbatim || !isOnBlankLine(insertion) {
            edits.replace(insertion..<insertion, withTyped: spaceBeforeEmptyContent(at: insertion) + text)
            if isVerbatim, insertion < units.count { edits.insert("\n" + blocks.linePrefix(of: index).text, at: insertion) }
            return edits
        }
        guard !isVerbatim else {
            let prefix = blocks.linePrefix(of: index)
            let lines = VerbatimLines(units: units, prefix: prefix, added: added ?? prefix, showsPrefix: shown.isActive)
            return lines.edits(removing: ranges, typing: text, at: insertion)
        }
        let typed = ranges.first { $0.lowerBound == insertion } ?? insertion..<insertion
        for range in ranges where range.lowerBound != insertion { edits.remove(range) }
        edits.replace(typed, withTyped: text)
        return keepingDelimiters(edits, removing: ranges, typing: text, at: typed)
    }

    func keepingDelimiters(_ edits: EditList, removing ranges: [Range<Int>], typing text: String = "", at typed: Range<Int>? = nil) -> EditList {
        guard !ranges.isEmpty, !shown.isActive, !shown.map.elements.isEmpty else { return edits }
        var (repaired, after) = DelimiterRepair(self, removing: ranges, typing: typesPlaceholder ? "" : text, at: typed).edits()
        repaired.append(edits, movedBy: 0)
        repaired.append(after, movedBy: 0, keepsCaret: false)
        return repaired
    }

    func editsTypingBelow(_ text: String) -> EditList {
        var edits = EditList()
        let prefix = blocks.containerPrefix(of: index)
        edits.replace(units.count..<units.count, withTyped: "\n" + prefix.blankLine + "\n" + prefix.text + text)
        return edits
    }

    func editsTypingAbove(_ text: String) -> EditList {
        var edits = EditList()
        let prefix = blocks.containerPrefix(of: index)
        edits.replace(content.lowerBound..<content.lowerBound, withTyped: text)
        edits.insert("\n" + prefix.blankLine + "\n" + prefix.text, at: content.lowerBound)
        return edits
    }

    private func isOnBlankLine(_ offset: Int) -> Bool {
        let before = units[..<offset].last { $0 != 0x20 && $0 != 0x09 }
        return before == 0x0A && (offset == units.count || units[offset] == 0x0A)
    }

    private func spaceBeforeEmptyContent(at offset: Int) -> String {
        guard offset > 0, let last = units[..<offset].last, ![0x20, 0x09, 0x0A].contains(last) else { return "" }
        let isCalloutMarker = last == 0x5D && containers.last?.isItem == false
        if isVerbatim || isCalloutMarker { return "\n" + blocks.linePrefix(of: index).text }
        return containers.last?.isItem == false && !isHeading ? "" : " "
    }

    func prefixRanges(ofDepths depths: Range<Int>, after offset: Int = -1) -> [Range<Int>] {
        let prefix = blocks.containerPrefix(of: index, depth: depths.upperBound)
        return prefix.ranges(in: units, after: prefix.first(depths.lowerBound)).filter { $0.line > offset }.map(\.prefix)
    }

    var lineRanges: [Range<Int>] { units.lineRanges }
}

extension RenderedBlock {
    fileprivate var linesInside: Range<Int> {
        let units = Array(source.utf16)
        let start = units.firstIndex(of: 0x0A).map { $0 + 1 } ?? units.count
        return start..<max(start, units.lastIndex(of: 0x0A) ?? units.count)
    }
}

struct VerbatimLines {
    let units: [UInt16]
    let prefix: ContainerPrefix
    let added: ContainerPrefix
    let showsPrefix: Bool

    func edits(removing ranges: [Range<Int>], typing text: String, at insertion: Int) -> EditList {
        var edits = EditList()
        let start = ranges.first?.lowerBound ?? insertion
        var end = max(insertion, ranges.last?.upperBound ?? insertion)
        let kept = ranges.first.flatMap { $0.upperBound < insertion ? $0.upperBound..<insertion : nil }
        let line = lineStart(before: start)
        let prefixEnd = line == 0 ? start : line + prefix.length(in: units[line..<lineEnd(after: line)]).count
        if showsPrefix, text.isEmpty, line > 0, end <= prefixEnd {
            edits.replace(start..<end, withTyped: "")
            return edits
        }

        let typed = text.split(separator: "\n", omittingEmptySubsequences: false)
        let ownPrefix = line..<min(start, prefixEnd)
        let head = units[ownPrefix.upperBound..<start]
        let tail = typed.count == 1 ? units[end..<lineEnd(after: end)] : []
        let left = Array(head) + Array(typed[0].utf16) + Array(tail)
        if typed.count > 1, typed.last?.isEmpty == true { end = max(end, prefixEndOfLine(with: end)) }
        let replacement = addingPrefixes(to: typed)

        if line > 0, lacksPrefix(Array(units[kept ?? ownPrefix]), before: left, text.isEmpty && !ranges.isEmpty) {
            guard kept == nil, !head.isEmpty else {
                edits.replace(line..<end, withTyped: added.text + replacement)
                return edits
            }
            edits.replace(ownPrefix, with: added.text)
        } else if let kept {
            edits.remove(start..<kept.lowerBound)
            edits.replace(kept.upperBound..<end, withTyped: replacement)
            return edits
        }
        edits.replace(start..<end, withTyped: replacement)
        return edits
    }

    private func lacksPrefix(_ present: [UInt16], before text: [UInt16], _ isDeleting: Bool) -> Bool {
        let found = prefix.length(in: (present + text)[...])
        guard !text.isEmpty else { return isDeleting && !found.isComplete }
        return !found.isComplete || found.count != present.count
    }

    private func addingPrefixes(to lines: [Substring]) -> String {
        lines.enumerated().map { position, line in
            guard position > 0 else { return String(line) }
            return line.isEmpty && position < lines.count - 1 ? added.blankLine : added.text + line
        }.joined(separator: "\n")
    }

    private func prefixEndOfLine(with offset: Int) -> Int {
        let line = lineStart(before: offset)
        return line == 0 ? offset : line + prefix.length(in: units[line..<lineEnd(after: line)]).count
    }

    private func lineStart(before offset: Int) -> Int {
        units[..<offset].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
    }

    private func lineEnd(after offset: Int) -> Int {
        units[offset...].firstIndex(of: 0x0A) ?? units.count
    }
}
