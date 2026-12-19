import Foundation

@testable import LefteyeCore

struct ShownText: Equatable {
    let text: String
    let isVerbatim: Bool

    init(plain text: String) {
        self.text = text
        isVerbatim = false
    }

    init(_ text: String, like block: RenderedBlock) {
        if case .code = block.block.kind { isVerbatim = true } else { isVerbatim = block.block.kind == .html }
        self.text = isVerbatim ? text : text.trimmingCharacters(in: .whitespaces)
    }
}

struct SelectionEdit {
    let document: String
    let before: [RenderedBlock]
    let first: DisplayPosition
    let last: DisplayPosition
    let typed: String
    let source: String
    let after: [RenderedBlock]
    let edits: [SourceEdit]
    let cursor: Int
    let page: Page

    init(_ page: Page, _ first: DisplayPosition, _ last: DisplayPosition, typing typed: String) {
        self.page = page
        document = page.buffer.text
        before = page.blocks
        self.first = first
        self.last = last
        self.typed = typed
        (edits, cursor) = SelectionEditor.edits(in: page, replacing: first, last, with: typed)
        source = String(decoding: applying(edits, to: Array(document.utf16)), as: UTF16.self)
        let parsed = BlockParser.parse(source)
        let definitions = LinkDefinitions(blocks: before.map(\.block), in: document)
        after = BlockRenderer.render(parsed, in: source, definitions: definitions, active: nil)
    }

    var firstBlock: RenderedBlock { before[first.block] }
    var lastBlock: RenderedBlock { before[last.block] }

    var expected: [ShownText] {
        let head = String(decoding: Array(firstBlock.text.utf16)[..<first.offset], as: UTF16.self)
        let tail = String(decoding: Array(lastBlock.text.utf16)[last.offset...], as: UTF16.self)
        if first.offset == 0, last.offset == 0, !firstBlock.text.isEmpty, !lastBlock.isInline {
            let edited = [ShownText(plain: typed)] + before[last.block...].map { ShownText($0.text, like: $0) }
            return (before[..<first.block].map { ShownText($0.text, like: $0) } + edited).filter { !$0.text.isEmpty }
        }
        let isHeadKept = first.offset > 0
        let isTailKept = last.offset < lastBlock.text.utf16.count || lastBlock.text.isEmpty && isHeadKept
        var edited: [ShownText]
        if isHeadKept, isTailKept, firstBlock.isInline, lastBlock.isInline {
            let lines = firstBlock.isNumberSignHeading ? linesOfTail : [tail]
            edited = [ShownText(head + typed + lines[0], like: firstBlock)] + lines.dropFirst().map { ShownText($0, like: lastBlock) }
        } else {
            let head = isHeadKept ? [ShownText(firstBlock.isObject ? head : head + typed, like: firstBlock)] : []
            let isTypedInHead = isHeadKept && !firstBlock.isObject
            let staysWhole = lastBlock.isObject || last.offset == 0 && [.html, .linkDefinitions].contains(lastBlock.block.kind)
            let isTypedAlone = !isTypedInHead && (!isTailKept && isHeadKept || staysWhole)
            let isReplaced = !isTailKept && !isHeadKept
            let typedText = isTypedAlone || isReplaced ? [ShownText(plain: typed)] : []
            edited = head + typedText + [ShownText(isTypedInHead || isTypedAlone || isReplaced ? tail : typed + tail, like: lastBlock)]
        }
        edited = before[..<first.block].map { ShownText($0.text, like: $0) } + edited
        return (edited + before[(last.block + 1)...].map { ShownText($0.text, like: $0) }).filter { !$0.text.isEmpty }
    }

    var shapeProblem: String? {
        let selected = firstBlock.block.range.lowerBound..<lastBlock.block.range.upperBound
        let old = Array(document.utf16)
        var end = 0
        for edit in edits {
            if edit.range.lowerBound < end || edit.range.upperBound > old.count { return "\(edit) is out of order or out of bounds" }
            end = edit.range.upperBound
            let outside = [edit.range.clamped(to: 0..<selected.lowerBound), edit.range.clamped(to: min(selected.upperBound, old.count)..<old.count)]
            let isPrefix = { (units: [UInt16]) in units.allSatisfy { " \t\n>".utf16.contains($0) } }
            let isOutside = edit.range.upperBound < selected.lowerBound || edit.range.lowerBound > selected.upperBound
            let changesText = !outside.allSatisfy { isPrefix(Array(old[$0])) } || isOutside && !isPrefix(Array(edit.replacement.utf16))
            if changesText { return "\(edit) changes text outside the selection" }
        }
        let units = Array(source.utf16)
        guard (0...units.count).contains(cursor) else { return "the cursor is out of bounds" }
        return units[..<cursor].suffix(typed.utf16.count).elementsEqual(typed.utf16) ? nil : "the cursor isn't after the typed text"
    }

    private var linesOfTail: [String] {
        let units = Array(lastBlock.text.utf16)
        let breaks = lastBlock.map.pieces.filter { $0.nextLineContent != nil && $0.display.lowerBound >= last.offset }.map(\.display)
        guard let first = breaks.first else { return [String(decoding: units[last.offset...], as: UTF16.self)] }
        return [last.offset..<first.lowerBound, first.upperBound..<units.count].map { String(decoding: units[$0], as: UTF16.self) }
    }

    var problem: String {
        func short(_ text: String?) -> String {
            guard let text else { return "nothing" }
            return (text.count > 120 ? "\(text.prefix(60))…\(text.suffix(60))" : text).debugDescription
        }
        let position = zip(shown, expected).enumerated().first { $1.0 != $1.1 }?.offset ?? min(shown.count, expected.count)
        func text(_ texts: [ShownText]) -> String { short(texts.indices.contains(position) ? texts[position].text : nil) }
        return """
            \(firstBlock.source.debugDescription) from \(first.offset) to \(last.offset) in \(lastBlock.source.debugDescription), \
            typing \(typed.debugDescription), \
            shows \(text(shown)) instead of \(text(expected))
            """
    }

    var shown: [ShownText] {
        after.map { ShownText($0.text, like: $0) }.filter { !$0.text.isEmpty }
    }
}

extension RenderedBlock {
    var isInline: Bool {
        if case .heading = block.kind { return true }
        return block.kind == .paragraph || block.kind == .image
    }

    fileprivate var isUnclosedFence: Bool {
        if block.kind == .html { return source.contains("<!--") && !source.contains("-->") }
        guard case .code = block.kind, startsOnAnyLine || source.contains("```") || source.contains("~~~") else { return false }
        let last = source.split(separator: "\n").last ?? ""
        let isClosing = last.allSatisfy { " >\t`~".contains($0) } && (last.contains("```") || last.contains("~~~"))
        return !isClosing || !source.trimmingCharacters(in: .newlines).contains("\n")
    }

    fileprivate var isNumberSignHeading: Bool {
        if case .heading = block.kind { return !source.contains("\n") }
        return false
    }

    fileprivate var isObject: Bool {
        [.table, .rule, .frontMatter].contains(block.kind)
    }
}

enum SelectionLimit: String, CaseIterable {
    case cutHTMLOrDefinitionIsPlainText
    case cutHTMLStaysOpen
    case oneOfTheBlocksAloneHasALimit
    case symbolsMeetWhereTheTextJoins
    case delimiterAtTheJoinChangesItsRole
    case indentedCodeJoinsIndentedCode
    case joinedTextIsATable
    case spacesBesideALineBreakAreNotText
    case cutHTMLHoldsOtherBlocks
    case cutHTMLJoinsItsNeighbor
    case remainingTextIsOtherBlockSyntax
    case remainingTextOpensAFence
    case laterTextIsIndentedLikeTheItem
    case unclosedFenceReachesFurther
    case headingHoldsOneLine
    case cutCodeLineClosesTheFence
    case markerOfTheActiveBlockIsCut
    case activeTableIsCut
    case indentedTextBelowFallsIntoAnItem
    case activeBlankLineLosesItsPrefix
    case selectionEndsInTheMarkersOfAnActiveBlock
    case lazyLinesBelowReadAsOtherSyntax
    case indentedTextFollowsARemovedDefinition
    case twoLineBreaksMakeABlankLine
    case quotesBelowMerge

    static func reason(for edit: SelectionEdit) -> SelectionLimit? {
        allCases.first { $0.applies(to: edit) }
    }

    static let affectingOtherBlocks: [SelectionLimit] = [
        .cutHTMLStaysOpen, .cutHTMLHoldsOtherBlocks, .remainingTextOpensAFence, .unclosedFenceReachesFurther, .joinedTextIsATable,
        .cutCodeLineClosesTheFence, .indentedCodeJoinsIndentedCode, .indentedTextBelowFallsIntoAnItem, .activeBlankLineLosesItsPrefix, .selectionEndsInTheMarkersOfAnActiveBlock, .lazyLinesBelowReadAsOtherSyntax,
        .indentedTextFollowsARemovedDefinition, .quotesBelowMerge, .activeTableIsCut,
    ]

    static func reasonForOtherBlocks(for edit: SelectionEdit) -> SelectionLimit? {
        affectingOtherBlocks.first { $0.applies(to: edit) }
    }

    private func applies(to edit: SelectionEdit) -> Bool {
        let cut = [edit.isFirstCut ? edit.firstBlock : nil, edit.isLastCut ? edit.lastBlock : nil].compactMap { $0 }
        switch self {
        case .cutHTMLOrDefinitionIsPlainText:
            let characters = { (texts: [ShownText]) in texts.map(\.text).joined().filter { !$0.isWhitespace } }
            if edit.firstBlock.block.kind == .linkDefinitions, edit.first.offset > 0, !edit.typed.isEmpty { return edit.restIsRight }
            let isDefinition = cut.contains { $0.block.kind == .linkDefinitions }
            return cut.contains { [.html, .linkDefinitions].contains($0.block.kind) } && edit.restIsRight
                && (isDefinition || characters(edit.shown) == characters(edit.expected))
        case .cutHTMLStaysOpen:
            guard edit.isFirstCut, edit.firstBlock.block.kind == .html else { return false }
            let kept = String(decoding: Array(edit.firstBlock.text.utf16)[..<edit.first.offset], as: UTF16.self).lowercased()
            let tags = ["pre", "script", "style", "textarea"].map { ("<\($0)", "</\($0)>") }
            let pairs = tags + [("<!--", "-->"), ("<?", "?>"), ("<!", ">")]
            return pairs.contains { kept.contains($0) && !kept.contains($1) } && edit.blocksAboveAreRight
        case .oneOfTheBlocksAloneHasALimit:
            return edit.restIsRight && edit.hasALimitInOneBlock
        case .symbolsMeetWhereTheTextJoins:
            guard edit.first.offset > 0, edit.last.offset < edit.lastBlock.text.utf16.count, edit.blocksAboveAreRight else { return false }
            let symbols = "*_~`[]<>!&\\()".utf16
            let (head, tail) = edit.keptSources
            return head.contains(where: symbols.contains) && tail.contains(where: symbols.contains)
        case .delimiterAtTheJoinChangesItsRole:
            let (head, tail) = edit.keptSources
            let isDelimiter = { (unit: UInt16?) in unit.map("*_~".utf16.contains) ?? false }
            let isCut = { (elements: [PositionMap.Element], offset: Int) in
                elements.contains { $0.display.lowerBound < offset && offset < $0.display.upperBound }
            }
            let cutsAnElement = isCut(edit.firstBlock.map.elements, edit.first.offset) || isCut(edit.lastBlock.map.elements, edit.last.offset)
            let hasDelimiter = cutsAnElement || isDelimiter(head.last) || isDelimiter(tail.first)
            return edit.restIsRight && hasDelimiter
        case .indentedCodeJoinsIndentedCode:
            let isIndented = { (block: RenderedBlock) in
                if case .code = block.block.kind { return !block.source.contains("```") && !block.source.contains("~~~") }
                return false
            }
            let above = edit.first.offset > 0 ? edit.firstBlock : edit.before[..<edit.first.block].last
            let next = edit.before[(edit.last.block + 1)...].first
            let below = edit.last.offset < edit.lastBlock.text.utf16.count ? edit.lastBlock : next
            let characters = { (texts: [ShownText]) in texts.map(\.text).joined().filter { !$0.isWhitespace } }
            return [above, below].allSatisfy { $0.map(isIndented) ?? false } && characters(edit.shown) == characters(edit.expected)
        case .joinedTextIsATable:
            let keptFirst = edit.first.offset > 0 ? [edit.firstBlock] : []
            let kept = edit.before[..<edit.first.block] + keptFirst + edit.before[edit.last.block...].dropFirst(edit.isLastWhole ? 1 : 0)
            let hasPipe = [edit.keptSources.head, edit.keptSources.tail].contains { $0.contains(0x7C) }
            let tables = { (blocks: [RenderedBlock]) in blocks.count { $0.block.kind == .table } }
            return edit.shown.starts(with: edit.textsAbove.dropLast()) && hasPipe && tables(Array(kept)) != tables(edit.after)
        case .spacesBesideALineBreakAreNotText:
            let lines = { (texts: [ShownText]) in texts.map { $0.isVerbatim ? $0.text : $0.text.split(separator: " ").joined(separator: " ") } }
            return edit.restIsRight && lines(edit.shown) == lines(edit.expected)
        case .cutHTMLHoldsOtherBlocks:
            guard edit.isLastCut, edit.lastBlock.block.kind == .html else { return false }
            let tail = BlockParser.parse(String(decoding: edit.keptSources.tail, as: UTF16.self))
            return edit.blocksAboveAreRight && (tail.count != 1 || tail[0].kind != .paragraph)
        case .remainingTextIsOtherBlockSyntax:
            guard !edit.isLastWhole, edit.lastBlock.isInline else { return false }
            let tail = String(decoding: edit.keptSources.tail, as: UTF16.self)
            let isPlain = { (text: Substring) in BlockParser.parse(String(text)).allSatisfy { $0.kind == .paragraph && $0.containers.isEmpty } }
            let lines = tail.split(separator: "\n", omittingEmptySubsequences: false)
            let hasUnderline = lines.dropFirst().contains { line in
                !line.isEmpty && ["= ", "- "].contains { characters in line.allSatisfy(characters.contains) }
            }
            let losesItsFirstLine = tail.first == "\n" && edit.lastBlock.block.containers.contains(where: \.holdsMarker)
            return edit.blocksAboveAreRight && (hasUnderline || losesItsFirstLine || !lines.map { $0.drop { $0 == " " } }.allSatisfy(isPlain))
        case .cutCodeLineClosesTheFence:
            guard edit.isFirstCut, case .code = edit.firstBlock.block.kind else { return false }
            let line = String(decoding: Array(edit.firstBlock.text.utf16)[..<edit.first.offset], as: UTF16.self).split(separator: "\n").last ?? ""
            return edit.blocksAboveAreRight && line.contains("```") && line.allSatisfy { "` ".contains($0) }
        case .remainingTextOpensAFence:
            let head = String(decoding: edit.keptSources.head, as: UTF16.self)
            let tail = String(decoding: edit.keptSources.tail, as: UTF16.self)
            let parts = [edit.isFirstCut && edit.firstBlock.isInline ? head : "", edit.isLastCut && edit.lastBlock.isInline ? tail : ""]
            return edit.blocksAboveAreRight && parts.flatMap { BlockParser.parse($0) }.contains { if case .code = $0.kind { true } else { false } }
        case .laterTextIsIndentedLikeTheItem:
            let above = [edit.first.offset > 0 ? edit.firstBlock : edit.before[..<edit.first.block].last, edit.isLastWhole ? nil : edit.lastBlock]
            let depth = above.compactMap { $0?.block.containers }.filter { $0.contains(where: \.isItem) }.map(\.count).max() ?? 0
            let lines = String(decoding: edit.keptSources.tail, as: UTF16.self).split(separator: "\n").dropFirst()
            return edit.blocksAboveAreRight && (lines.contains { $0.hasPrefix("    ") }
                || edit.before[edit.last.block...].prefix(5).contains { $0.source.first?.isWhitespace == true && $0.block.containers.count < depth })
        case .unclosedFenceReachesFurther:
            let kept = edit.before[max(0, edit.first.block - 1)...]
            return edit.shown.starts(with: edit.textsAbove.dropLast()) && kept.contains(where: \.isUnclosedFence)
        case .activeTableIsCut:
            return edit.firstBlock.isActive && edit.firstBlock.block.kind == .table && edit.first.offset > 0
                && edit.shown.starts(with: edit.textsAbove.dropLast())
        case .activeBlankLineLosesItsPrefix:
            return edit.firstBlock.isActive && edit.firstBlock.isBlankLine && edit.first.offset == 0 && edit.otherBlocksKeepTheirText
        case .selectionEndsInTheMarkersOfAnActiveBlock:
            let isInMarkers = { (place: DisplayPosition) in
                edit.before[place.block].isActive && place.offset > 0 && place.offset < edit.inactiveContentStart(of: place.block)
            }
            return (isInMarkers(edit.first) || isInMarkers(edit.last)) && edit.otherBlocksKeepTheirText
        case .indentedTextBelowFallsIntoAnItem:
            guard let (old, new) = edit.firstBrokenBlockBelow else { return false }
            let indentation = old.block.source.prefix { " \t>".contains($0) }.drop { $0 == ">" }
            let isIndented = indentation.count > 1 || indentation.contains("\t")
            return isIndented && !edit.dependsOnTheSelection(old) && new.items.count > old.items.count
        case .lazyLinesBelowReadAsOtherSyntax:
            guard edit.firstBrokenBlockBelow != nil else { return false }
            return edit.hasLazyLinesBelow
        case .quotesBelowMerge:
            let blocks = OutsideBlock.all(in: edit.before)
            return zip(blocks, blocks.dropFirst()).dropFirst(edit.last.block + 1).contains { above, below in
                let isNextLine = below.block.block.range.lowerBound - above.block.block.range.upperBound == 1
                let startsQuote = below.levels.first == .quote && above.levels.first != .quote && above.levels.contains(.quote)
                return isNextLine && startsQuote && edit.dependsOnTheSelection(above)
            }
        case .twoLineBreaksMakeABlankLine:
            let isBreak = { (block: RenderedBlock, offset: Int) in
                block.map.pieces.contains { $0.nextLineContent != nil && $0.display.contains(offset) }
            }
            return edit.typed.isEmpty && isBreak(edit.firstBlock, edit.first.offset - 1) && isBreak(edit.lastBlock, edit.last.offset)
        case .indentedTextFollowsARemovedDefinition:
            guard edit.lastBlock.block.kind == .linkDefinitions, edit.last.block + 1 < edit.before.count else { return false }
            let next = edit.before[edit.last.block + 1]
            return next.source.hasPrefix(" ") && next.block.range.lowerBound - edit.lastBlock.block.range.upperBound == 1
        case .markerOfTheActiveBlockIsCut:
            guard edit.firstBlock.isActive, edit.first.offset > 0 else { return false }
            let marker = edit.firstBlock.source.prefix { !$0.isLetter && $0 != "\n" }.utf16.count
            return edit.first.offset < marker && edit.shown.starts(with: edit.textsAbove.dropLast())
        case .headingHoldsOneLine:
            let hasMoreLines = edit.lastBlock.map.pieces.contains { $0.nextLineContent != nil && $0.display.upperBound > edit.last.offset }
            return edit.first.offset > 0 && edit.firstBlock.isNumberSignHeading && hasMoreLines && edit.restIsRight
        case .cutHTMLJoinsItsNeighbor:
            guard edit.isFirstCut, edit.firstBlock.block.kind == .html, edit.first.block > 0 else { return false }
            return edit.firstBlock.block.range.lowerBound - edit.before[edit.first.block - 1].block.range.upperBound == 1
        }
    }
}

extension SelectionEdit {
    var isFirstCut: Bool { first.offset > 0 && first.offset < firstBlock.text.utf16.count }
    var isLastWhole: Bool { last.offset > 0 && last.offset == lastBlock.text.utf16.count }
    var isLastCut: Bool { last.offset > 0 && last.offset < lastBlock.text.utf16.count }

    private func texts(_ blocks: ArraySlice<RenderedBlock>) -> [ShownText] {
        blocks.map { ShownText($0.text, like: $0) }.filter { !$0.text.isEmpty }
    }

    var textsAbove: [ShownText] { texts(before[..<first.block]) }
    var blocksAboveAreRight: Bool { shown.starts(with: textsAbove) }
    var restIsRight: Bool { blocksAboveAreRight && shown.reversed().starts(with: texts(before[(last.block + 1)...]).reversed()) }

    var keptSources: (head: ArraySlice<UInt16>, tail: ArraySlice<UInt16>) {
        let head = Array(firstBlock.source.utf16)
        let tail = Array(lastBlock.source.utf16)
        return (head[..<firstBlock.map.source(forDisplay: first.offset)], tail[lastBlock.map.source(forDisplay: last.offset)...])
    }

    var hasALimitInOneBlock: Bool {
        func differs(_ index: Int, _ start: Int, _ end: Int) -> Bool {
            let places = [start, end].map { DisplayPosition(block: index, offset: $0) }
            let edits = SelectionEditor.edits(in: page, replacing: places[0], places[1], with: "").edits
            let source = String(decoding: applying(edits, to: Array(document.utf16)), as: UTF16.self)
            let definitions = LinkDefinitions(blocks: before.map(\.block), in: document)
            let after = BlockRenderer.render(BlockParser.parse(source), in: source, definitions: definitions, active: nil)
            var units = Array(before[index].text.utf16)
            units.removeSubrange(start..<end)
            let edited = ShownText(String(decoding: units, as: UTF16.self), like: before[index])
            let expected = texts(before[..<index]) + [edited] + texts(before[(index + 1)...])
            return texts(after[...]) != expected
        }
        return isFirstCut && differs(first.block, first.offset, firstBlock.text.utf16.count) || isLastCut && differs(last.block, 0, last.offset)
    }
}

struct SelectionSummary {
    var checked = 0
    var excluded: [SelectionLimit: Int] = [:]
    var excludedForOtherBlocks = 0
    var problems: [String] = []

    mutating func checkEverySelection(in document: String, typing typed: String) {
        let page = Page(document)
        let positions = page.blocks.enumerated().flatMap { index, block in
            boundaries(of: block.text).sorted().map { DisplayPosition(block: index, offset: $0) }
        }
        for (index, first) in positions.enumerated() {
            for last in positions[index...] where last.block > first.block { check(SelectionEdit(page, first, last, typing: typed)) }
        }
    }

    mutating func checkEveryWholeBlock(of page: Page, typing typed: String, step: Int) {
        for index in stride(from: 0, to: page.blocks.count, by: step) where !page.blocks[index].text.isEmpty {
            let end = DisplayPosition(block: index, offset: page.blocks[index].text.utf16.count)
            check(SelectionEdit(page, DisplayPosition(block: index, offset: 0), end, typing: typed))
        }
    }

    mutating func checkTypingOnEveryBlankLine(of document: String) {
        for end in Page(document).blocks.filter({ $0.isBlankLine && !$0.source.isEmpty }).map(\.block.range.upperBound) {
            var page = Page(document)
            _ = page.activate(at: end)
            guard let index = page.activeIndex else { continue }
            let place = DisplayPosition(block: index, offset: page.blocks[index].text.utf16.count)
            check(SelectionEdit(page, place, place, typing: "X"))
        }
    }

    mutating func check(
        _ document: String, count: Int, typing typed: String, activating: Bool = false, using random: inout SeededGenerator
    ) {
        var page = Page(document)
        guard page.blocks.count > 1 else { return }
        func position(in block: Int) -> DisplayPosition {
            DisplayPosition(block: block, offset: boundaries(of: page.blocks[block].text).sorted().randomElement(using: &random)!)
        }
        for _ in 0..<count {
            let first = Int.random(in: 0..<(page.blocks.count - 1), using: &random)
            let last = min(page.blocks.count - 1, first + Int.random(in: 1...4, using: &random))
            if activating { _ = page.activate(at: page.blocks[Bool.random(using: &random) ? first : last].block.range.lowerBound) }
            check(SelectionEdit(page, position(in: first), position(in: last), typing: typed))
        }
    }

    func report(_ name: String, typing typed: String) {
        let limits = SelectionLimit.allCases.compactMap { limit in excluded[limit].map { "\(limit.rawValue) \($0)" } }
        print("Selections in \(name) typing \(typed.debugDescription): \(checked) checked, excluded: \(limits.joined(separator: ", "))")
    }

    mutating func check(_ edit: SelectionEdit) {
        checked += 1
        if let problem = edit.shapeProblem { problems.append("\(problem): \(edit.problem)") }
        if let problem = edit.problemOutside {
            guard let limit = SelectionLimit.reasonForOtherBlocks(for: edit) else { return problems.append("\(problem): \(edit.problem)") }
            excluded[limit, default: 0] += 1
            excludedForOtherBlocks += 1
            return
        }
        if edit.firstBlock.isActive || edit.lastBlock.isActive || edit.shown == edit.expected { return }
        if let limit = SelectionLimit.reason(for: edit) {
            excluded[limit, default: 0] += 1
            return
        }
        problems.append(edit.problem)
    }
}

struct OutsideBlock {
    enum Level: Equatable {
        case quote, callout(Callout)
        case item(type: String, marker: Int, holdsMarker: Bool)
    }

    let block: RenderedBlock
    var levels: [Level]

    static func all(in blocks: [RenderedBlock]) -> [OutsideBlock] {
        var markers: [Int?] = []
        return blocks.map { block in
            let units = Array(block.source.utf16)
            var position = 0
            var levels: [Level] = []
            markers = Array(markers.prefix(block.block.containers.count))
            for (depth, container) in block.block.containers.enumerated() {
                if markers.count == depth { markers.append(nil) }
                let type: String
                switch container {
                case .quote: levels.append(.quote); continue
                case .callout(let callout): levels.append(.callout(callout)); continue
                case .bullet: type = "bullet"
                case .ordered: type = "ordered"
                case .task(let done, _): type = "task \(done)"
                }
                if container.holdsMarker {
                    position = units[position...].firstIndex { !" \t\n>\u{FEFF}".utf16.contains($0) } ?? units.count
                    markers[depth] = block.block.range.lowerBound + position
                    position += units[position...].prefix { (0x30...0x39).contains($0) }.count + 1
                    if case .task = container, let box = units[position...].firstIndex(of: 0x5D) { position = box + 1 }
                }
                levels.append(.item(type: type, marker: markers[depth] ?? -1, holdsMarker: container.holdsMarker))
            }
            return OutsideBlock(block: block, levels: levels)
        }
    }

    var items: [Int] {
        levels.compactMap { if case .item(_, let marker, _) = $0 { marker } else { nil } }
    }

    var callouts: [Callout] {
        levels.compactMap { if case .callout(let type) = $0 { type } else { nil } }
    }

    func looksLike(_ other: OutsideBlock) -> Bool {
        let rows = { (block: RenderedBlock) in
            block.block.kind == .table ? Array(block.source.utf16)[block.map.content].filter { $0 == 0x0A }.count : 0
        }
        let text = { (block: RenderedBlock) in
            guard block.block.kind == .linkDefinitions else { return Array(block.text.utf16) }
            return block.text.split(separator: "\n", omittingEmptySubsequences: false).flatMap { $0.drop { $0 == " " || $0 == "\t" }.utf16 + [0x0A] }
        }
        return block.block.kind == other.block.block.kind && rows(block) == rows(other.block) && text(block) == text(other.block)
    }
}

extension SelectionEdit {
    private func isIntact(_ old: OutsideBlock, as new: OutsideBlock, joinedItems: Set<Int>) -> Bool {
        guard old.looksLike(new), new.levels.count <= old.levels.count else { return false }
        var remaining = old.levels[...]
        for level in new.levels {
            let match = remaining.firstIndex { candidate in
                switch (candidate, level) {
                case (.quote, .quote), (.callout, .quote), (.quote, .callout), (.callout, .callout): return true
                case (.item(let type, let marker, _), .item(let newType, let newMarker, _)):
                    let isSameType = type == newType || type.hasPrefix("task") && !newType.hasPrefix("task")
                    return newMarker == position(after: marker) && isSameType || joinedItems.contains(newMarker)
                default: return false
                }
            }
            guard let match else { return false }
            remaining = remaining[(match + 1)...]
        }
        return old.levels.allSatisfy { level in
            guard case .item(_, let marker, true) = level else { return true }
            return new.levels.contains { if case .item(_, position(after: marker), true) = $0 { true } else { false } }
        }
    }

    private func position(after offset: Int) -> Int? {
        guard offset >= 0, !edits.contains(where: { $0.range.contains(offset) }) else { return nil }
        return edits.reduce(offset) { $1.range.upperBound <= offset ? $0 + $1.replacement.utf16.count - $1.range.count : $0 }
    }

    var problemOutside: String? {
        let isText = { (block: OutsideBlock) in !block.block.source.allSatisfy { " \t>".contains($0) } }
        let old = OutsideBlock.all(in: inactiveBefore)
        let new = OutsideBlock.all(in: after).filter(isText)
        let above = old[..<first.block].filter(isText)
        let below = old[(last.block + 1)...].filter(isText)
        guard new.count >= above.count + below.count else { return "a block outside the selection is lost" }
        for (old, new) in zip(above, new) where !old.looksLike(new) || old.block.block.containers != new.block.block.containers {
            return "\(old.block.source.debugDescription) above is \(new.block.source.debugDescription)"
        }
        for (old, new) in zip(below, new.suffix(below.count)) {
            let joined = dependsOnTheLastItem(old) ? itemsOfFirst : []
            if !isIntact(old, as: new, joinedItems: joined) {
                return "\(old.block.source.debugDescription) below is \(new.block.source.debugDescription) in \(new.block.block.containers)"
            }
        }
        return nil
    }

    var otherBlocksKeepTheirText: Bool {
        let isText = { (block: OutsideBlock) in !block.block.source.allSatisfy { " \t>".contains($0) } }
        let old = OutsideBlock.all(in: inactiveBefore)
        let new = OutsideBlock.all(in: after).filter(isText)
        let (above, below) = (old[..<first.block].filter(isText), old[(last.block + 1)...].filter(isText))
        guard new.count >= above.count + below.count else { return false }
        let keeps = { (old: OutsideBlock, new: OutsideBlock) in old.looksLike(new) && keepsItsCallouts(old, as: new) }
        return zip(above, new).allSatisfy(keeps) && zip(below, new.suffix(below.count)).allSatisfy(keeps)
    }

    private func keepsItsCallouts(_ old: OutsideBlock, as new: OutsideBlock) -> Bool {
        let (was, now) = (old.callouts, new.callouts)
        guard !was.isEmpty else { return true }
        let previous = inactiveBefore[..<first.block].last { !$0.isBlankLine }
        let merging = ([firstBlock] + (previous.map { [$0] } ?? [])).flatMap { OutsideBlock.all(in: [$0])[0].callouts }
        return was.count == now.count && zip(was, now).allSatisfy { $0 == $1 || merging.contains($1) }
    }

    func inactiveContentStart(of index: Int) -> Int {
        inactiveBefore[index].map.content.lowerBound
    }

    var firstBrokenBlockBelow: (old: OutsideBlock, new: OutsideBlock)? {
        let old = OutsideBlock.all(in: inactiveBefore)[(last.block + 1)...].filter { !$0.block.isBlankLine }
        let new = OutsideBlock.all(in: after).filter { !$0.block.isBlankLine }
        return zip(old, new.suffix(old.count)).first { !isIntact($0, as: $1, joinedItems: []) }
    }

    var hasLazyLinesBelow: Bool {
        OutsideBlock.all(in: before).indices.dropFirst(last.block + 1).contains { index in
            guard dependsOnTheSelection(OutsideBlock.all(in: before)[index]) else { return false }
            let prefix = before.containerPrefix(of: index)
            let text = before[index].block.kind == .paragraph ? BlockParser.parse(before[index].text) : []
            if text.contains(where: { $0.kind != .paragraph || !$0.containers.isEmpty }) { return true }
            return before[index].source.split(separator: "\n").dropFirst().contains { line in
                !line.allSatisfy(" \t>".contains) && !prefix.length(in: Array(line.utf16)[...]).isComplete
            }
        }
    }

    func dependsOnTheSelection(_ block: OutsideBlock) -> Bool {
        block.items.contains { position(after: $0) == nil }
    }

    private var inactiveBefore: [RenderedBlock] {
        guard let active = before.firstIndex(where: \.isActive) else { return before }
        var blocks = before
        blocks[active] = Page(document).blocks.first { $0.block.range == before[active].block.range } ?? before[active]
        return blocks
    }

    private func dependsOnTheLastItem(_ block: OutsideBlock) -> Bool {
        let isLastUntouched = last.offset == 0 && !lastBlock.isInline
        let coversAllText = first.offset == 0 && (isLastUntouched || last.offset == lastBlock.text.utf16.count)
        guard first.offset > 0 || coversAllText, first.block < last.block else { return false }
        let innermost = OutsideBlock.all(in: before)[last.block - (isLastUntouched ? 1 : 0)].levels.last { if case .item = $0 { true } else { false } }
        guard case .item(_, let marker, _)? = innermost else { return false }
        return block.levels.contains { if case .item(_, marker, _) = $0 { true } else { false } }
    }

    var firstSelectedBlock: Int { firstBlock.isObject && first.offset > 0 ? min(first.block + 1, last.block) : first.block }

    private var itemsOfFirst: Set<Int> {
        Set(OutsideBlock.all(in: before)[firstSelectedBlock].levels.compactMap { level in
            guard case .item(_, let marker, _) = level else { return nil }
            return position(after: marker)
        })
    }
}

func randomDocument(using random: inout SeededGenerator) -> String {
    var lines: [String] = []
    let words = ["apple", "*red* pear", "**bold** plum", "a `code` fig", "kiwi and lime", "see [site](u)", "long text\nin two lines"]
    func add(_ text: String, _ first: String, _ prefix: String) {
        for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let isFirst = number == 0 && !first.isEmpty
            lines.append(line.isEmpty ? String(prefix.reversed().drop { $0 == " " }.reversed()) : (isFirst ? first : prefix) + line)
        }
    }
    func addBlocks(_ prefix: String, _ first: String, depth: Int, isTight: Bool) {
        add(words.randomElement(using: &random)!, first, prefix)
        for _ in 0..<[0, 0, 1, 1, 2].randomElement(using: &random)! {
            switch Int.random(in: 0..<9, using: &random) {
            case 0...2:
                guard depth < 3 else { continue }
                if !isTight { add("", "", prefix) }
                addList(prefix, depth: depth + 1)
            case 3:
                add("\n```sh\nnpm i\n\n  run\n```", "", prefix)
            case 4:
                add("\n> " + words[0] + "\n>\n> " + words[2], "", prefix)
            case 5:
                add("\n| a | b |\n|---|---|\n| c | d |", "", prefix)
            case 6:
                add("\n## Title", "", prefix)
            case 7:
                add("\n> [!WARNING]\n>\n> " + words.randomElement(using: &random)!, "", prefix)
            default:
                add("\n" + words.randomElement(using: &random)!, "", prefix)
            }
        }
    }
    func addList(_ prefix: String, depth: Int) {
        let isTight = Bool.random(using: &random)
        let type = Int.random(in: 0..<3, using: &random)
        let extra = [0, 0, 0, 2].randomElement(using: &random)!
        for number in 1...Int.random(in: 1...3, using: &random) {
            let marker = type == 0 ? "\(number). " : "- "
            let indentation = String(repeating: " ", count: depth > 0 ? extra : 0)
            let width = marker.count + (Int.random(in: 0..<4, using: &random) == 0 ? 1 : 0)
            let padded = marker + String(repeating: " ", count: width - marker.count) + (type == 2 ? "[ ] " : "")
            addBlocks(prefix + indentation + String(repeating: " ", count: width), prefix + indentation + padded, depth: depth, isTight: isTight)
            if !isTight { add("", "", prefix) }
        }
    }
    for _ in 0..<Int.random(in: 2...4, using: &random) {
        switch Int.random(in: 0..<8, using: &random) {
        case 0: add(words.randomElement(using: &random)! + "\n", "", "")
        case 1: add("# Title\n", "", "")
        case 2: addList("> ", depth: 0)
        case 3:
            let texts = (0..<2).map { _ in words.randomElement(using: &random)! }
            add(["[!NOTE]", "", texts[0], "", texts[1]].joined(separator: "\n"), "", "> ")
        case 4:
            lines.append("> [!TIP]")
            addList("> ", depth: 0)
        default: addList("", depth: 0)
        }
        if lines.last?.isEmpty == false { lines.append("") }
    }
    return lines.joined(separator: "\n")
}
