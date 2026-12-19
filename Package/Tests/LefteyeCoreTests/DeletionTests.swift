import Foundation
import Testing

@testable import LefteyeCore

private struct Edit {
    let before: RenderedBlock
    let selection: Range<Int>
    let typed: String
    let ranges: [Range<Int>]
    let insertion: Int
    let source: String
    let expected: String
    let after: RenderedBlock
    let keepsItsBlock: Bool

    init(_ selection: Range<Int>, typing typed: String, in before: RenderedBlock, of document: String) {
        self.before = before
        self.selection = selection
        self.typed = typed
        ranges = before.map.sourceRanges(forDisplay: selection)
        insertion = before.map.insertionOffset(replacing: selection)
        source = replacing(ranges, with: typed, at: insertion, in: before.source)
        expected = replacing([selection], with: typed, at: selection.lowerBound, in: before.text)

        let units = Array(document.utf16)
        let start = before.block.range.lowerBound
        let head = String(decoding: units[..<start], as: UTF16.self)
        let tail = String(decoding: units[before.block.range.upperBound...], as: UTF16.self)
        let edited = head + source + tail
        let blocks = BlockParser.parse(edited)
        let same = Block(kind: before.block.kind, containers: before.block.containers, range: start..<(start + source.utf16.count))
        let definitions = LinkDefinitions(blocks: BlockParser.parse(document), in: document)
        keepsItsBlock = blocks.contains(same)
        after = BlockRenderer.render(same, in: edited, definitions: definitions, active: false)
    }

    var keptElements: [PositionMap.Element] {
        before.map.elements.filter { !selection.contains($0.display) }
    }

    var partlySelectedElements: [PositionMap.Element] {
        keptElements.filter { $0.display.overlaps(selection) }
    }

    func original(_ range: Range<Int>) -> String {
        String(decoding: Array(before.source.utf16)[range], as: UTF16.self)
    }

    func remaining(_ range: Range<Int>) -> Range<Int> {
        func moved(_ offset: Int, isEnd: Bool) -> Int {
            let isAfterTypedText = isEnd ? offset > insertion : offset >= insertion
            let removed = ranges.reduce(0) { $0 + max(0, min($1.upperBound, offset) - $1.lowerBound) }
            return offset - removed + (isAfterTypedText ? typed.utf16.count : 0)
        }
        let start = moved(range.lowerBound, isEnd: false)
        return start..<max(start, moved(range.upperBound, isEnd: true))
    }

    func remainingContent(of element: PositionMap.Element) -> Range<Int> {
        remaining(element.symbols[0]).upperBound..<remaining(element.symbols[1]).lowerBound
    }

    var isCode: Bool {
        if case .code = before.block.kind { true } else { false }
    }

    var isInlineText: Bool {
        [.paragraph, .image].contains(before.block.kind) || isHeading
    }

    private var isHeading: Bool {
        if case .heading = before.block.kind { true } else { false }
    }

    var cutsItsFirstOrLastLine: Bool {
        let units = Array(before.source.utf16)
        let firstLineEnd = units.firstIndex(of: 0x0A).map { $0 + 1 } ?? units.count
        let lastLineStart = units.lastIndex(of: 0x0A) ?? 0
        return ranges.contains { $0.lowerBound < firstLineEnd || $0.upperBound > lastLineStart }
    }
}

private enum MarkdownLimit: String, CaseIterable {
    case spacesAtALineEdgeAreNotText
    case remainingTextIsOtherBlockSyntax
    case delimiterBesideTheCutChangesItsRole
    case delimiterRunChangesItsLength
    case linkTextIsAlsoItsReferenceLabel
    case shortReferenceMeetsABracket
    case autolinkTextIsAlsoItsDestination
    case codeSpanEdgesChangeItsDelimiters
    case literalSymbolCanNowFormMarkup
    case linkTextNeedsBalancedBrackets
    case neitherEndOfTheCutHasAWholePrefix
    case spaceAfterAMarkerIsPadding

    static func reason(for edit: Edit) -> MarkdownLimit? {
        allCases.first { $0.applies(to: edit) }
    }

    private func applies(to edit: Edit) -> Bool {
        switch self {
        case .spacesAtALineEdgeAreNotText: edit.keepsItsBlock && Self.differsOnlyInSpacesAtLineEdges(edit)
        case .remainingTextIsOtherBlockSyntax:
            !edit.keepsItsBlock && Self.differsOnlyInSpacesAtLineEdges(edit) && Self.canBecomeAnotherBlock(edit)
        case .delimiterBesideTheCutChangesItsRole: Self.hasDelimiterWithAnotherRole(edit)
        case .delimiterRunChangesItsLength: Self.hasDelimiterRunAtACut(edit)
        case .linkTextIsAlsoItsReferenceLabel: edit.partlySelectedElements.contains { Self.isShortReference($0, edit) }
        case .shortReferenceMeetsABracket: edit.keptElements.contains { Self.isShortReference($0, edit) && Self.meetsABracket($0, edit) }
        case .autolinkTextIsAlsoItsDestination: edit.partlySelectedElements.contains { edit.original($0.symbols[0]) == "<" }
        case .codeSpanEdgesChangeItsDelimiters: edit.partlySelectedElements.contains { Self.hasNewCodeEdge($0, edit) }
        case .literalSymbolCanNowFormMarkup: edit.isInlineText && Self.hidesALiteralSymbol(edit)
        case .linkTextNeedsBalancedBrackets: edit.keptElements.contains { Self.losesABracket($0, edit) }
        case .neitherEndOfTheCutHasAWholePrefix: !edit.isInlineText && Self.lacksAWholePrefix(edit)
        case .spaceAfterAMarkerIsPadding: edit.before.block.kind == .html && Self.movesASpaceBehindAMarker(edit)
        }
    }

    private static func canBecomeAnotherBlock(_ edit: Edit) -> Bool {
        switch edit.before.block.kind {
        case .code, .html: edit.cutsItsFirstOrLastLine
        default: true
        }
    }

    private static func differsOnlyInSpacesAtLineEdges(_ edit: Edit) -> Bool {
        if edit.isInlineText {
            let expected = linesOfText(edit.before, replacing: edit.selection, with: edit.typed)
            return linesOfText(edit.after, replacing: 0..<0, with: "") == expected
        }
        let canHideEmptyFirstLines = edit.before.block.kind == .html || !edit.keepsItsBlock
        guard canHideEmptyFirstLines else { return edit.after.text == edit.expected }
        return withoutEmptyFirstLines(edit.after.text) == withoutEmptyFirstLines(edit.expected)
    }

    private static func linesOfText(_ block: RenderedBlock, replacing selection: Range<Int>, with typed: String) -> [String] {
        var units = Array(block.text.utf16)
        for piece in block.map.pieces where piece.nextLineContent != nil { units[piece.display.lowerBound] = 0x0A }
        units.replaceSubrange(selection, with: Array(typed.utf16))
        return String(decoding: units, as: UTF16.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func withoutEmptyFirstLines(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.drop { $0.allSatisfy(\.isWhitespace) }.joined(separator: "\n")
    }

    private static func hasDelimiterWithAnotherRole(_ edit: Edit) -> Bool {
        return edit.keptElements.contains { element in
            guard let delimiter = edit.original(element.symbols[0]).first, "*_~".contains(delimiter) else { return false }
            return element.symbols.contains { symbols in
                flanking(of: symbols, delimiter, in: edit.before) != flanking(of: edit.remaining(symbols), delimiter, in: edit.after)
            }
        }
    }

    private static let characterCmarkLooksPast: Unicode.Scalar = "~"

    private static func flanking(of range: Range<Int>, _ delimiter: Character, in block: RenderedBlock) -> (canOpen: Bool, canClose: Bool) {
        let units = Array(block.source.utf16)
        let unit = delimiter.utf16.first!
        let start = (units[..<range.lowerBound].lastIndex { $0 != unit } ?? -1) + 1
        let end = units[range.upperBound...].firstIndex { $0 != unit } ?? units.count
        let startsALine = block.map.pieces.contains { $0.nextLineContent == start }
        let text = startsALine ? "\n" : String(decoding: units[..<start], as: UTF16.self)
        let before = text.unicodeScalars.last { $0 != characterCmarkLooksPast } ?? "\n"
        let after = String(decoding: units[end...], as: UTF16.self).unicodeScalars.first { $0 != characterCmarkLooksPast } ?? "\n"
        let spaces = CharacterSet.whitespacesAndNewlines
        let symbols = CharacterSet.punctuationCharacters.union(CharacterSet(charactersIn: "$+<=>^`|~"))
        let opens = !spaces.contains(after) && (!symbols.contains(after) || spaces.contains(before) || symbols.contains(before))
        let closes = !spaces.contains(before) && (!symbols.contains(before) || spaces.contains(after) || symbols.contains(after))
        guard delimiter == "_" else { return (opens, closes) }
        return (opens && (!closes || symbols.contains(before)), closes && (!opens || symbols.contains(after)))
    }

    private static func hasDelimiterRunAtACut(_ edit: Edit) -> Bool {
        let before = Array(edit.before.source.utf16)
        let after = Array(edit.source.utf16)
        let kept = literalOffsets(edit).subtracting(edit.ranges.flatMap { Array($0) })
        let symbols = edit.keptElements.flatMap(\.symbols).flatMap { Array(edit.remaining($0)) }
        let known = Set(symbols + kept.map { edit.remaining($0..<($0 + 1)).lowerBound })
        func isRun(_ units: [UInt16], at offset: Int) -> Bool {
            offset > 0 && offset < units.count && units[offset - 1] == units[offset] && "*_~`".utf16.contains(units[offset])
        }
        return edit.ranges.contains { range in
            let cut = edit.remaining(range).lowerBound
            let joinsARun = isRun(after, at: cut) && known.isSuperset(of: [cut - 1, cut])
            let splitsAtTheStart = isRun(before, at: range.lowerBound) && kept.contains(range.lowerBound - 1)
            let splitsAtTheEnd = isRun(before, at: range.upperBound) && kept.contains(range.upperBound)
            return joinsARun || splitsAtTheStart || splitsAtTheEnd
        }
    }

    private static func literalOffsets(_ edit: Edit) -> Set<Int> {
        Set(edit.before.map.pieces.filter(\.isCopy).flatMap { Array($0.source) })
    }

    private static func isShortReference(_ element: PositionMap.Element, _ edit: Edit) -> Bool {
        edit.original(element.symbols[0]) == "[" && ["]", "[]"].contains(edit.original(element.symbols[1]).replacing("][", with: "["))
    }

    private static func meetsABracket(_ element: PositionMap.Element, _ edit: Edit) -> Bool {
        let next = Array(edit.source.utf16)[edit.remaining(element.source).upperBound...].first
        return next == 0x5B || next == 0x28
    }

    private static func hasNewCodeEdge(_ element: PositionMap.Element, _ edit: Edit) -> Bool {
        guard edit.original(element.symbols[0]).hasPrefix("`") else { return false }
        let content = Array(edit.source.utf16)[edit.remainingContent(of: element)]
        let edges = [content.first, content.last]
        return edges.contains(0x60) || edges.contains(0x20) || edges.contains(0x0A)
    }

    private static func losesABracket(_ element: PositionMap.Element, _ edit: Edit) -> Bool {
        guard edit.original(element.symbols[0]).hasSuffix("[") else { return false }
        let units = Array(edit.before.source.utf16)
        return literalOffsets(edit).contains { offset in
            (units[offset] == 0x5B || units[offset] == 0x5D) && element.content.contains(offset) && edit.ranges.contains { $0.contains(offset) }
        }
    }

    private static func lacksAWholePrefix(_ edit: Edit) -> Bool {
        let units = Array(edit.before.source.utf16)
        let prefixes = edit.before.map.pieces.flatMap { [$0.linePrefix, $0.nextLinePrefix] }.compactMap { $0 }
        let openingLinePrefix = units.prefix { $0 == 0x20 || $0 == 0x3E }.count
        let wholeWidth = max(openingLinePrefix, prefixes.map(\.width).max() ?? 0)
        func prefix(ofLineWith offset: Int) -> PositionMap.LinePrefix? {
            prefixes.last { $0.source.lowerBound <= offset }
        }
        func lacksPrefix(_ offset: Int) -> Bool {
            guard let prefix = prefix(ofLineWith: offset) else { return false }
            let first = prefix.source.upperBound < units.count ? units[prefix.source.upperBound] : 0x0A
            return prefix.width < wholeWidth || first == 0x09 || first == 0x0A
        }
        return edit.ranges.contains { range in
            guard let first = prefix(ofLineWith: range.lowerBound), range.lowerBound <= first.source.upperBound else { return false }
            return lacksPrefix(range.lowerBound) && lacksPrefix(range.upperBound)
        }
    }

    private static func movesASpaceBehindAMarker(_ edit: Edit) -> Bool {
        let units = Array(edit.source.utf16)
        let cut = edit.remaining(edit.ranges[0]).lowerBound
        guard cut < units.count, units[cut] == 0x20 || units[cut] == 0x09 else { return false }
        return units[..<cut].allSatisfy { " \t>-+*.)0123456789".utf16.contains($0) } && units[..<cut].contains { $0 != 0x20 && $0 != 0x3E }
    }

    private static func hidesALiteralSymbol(_ edit: Edit) -> Bool {
        let units = Array(edit.before.source.utf16)
        return literalOffsets(edit).contains { offset in
            guard "\\`*_~[]<>&!^".utf16.contains(units[offset]), !edit.ranges.contains(where: { $0.contains(offset) }) else { return false }
            let moved = edit.remaining(offset..<(offset + 1)).lowerBound
            return !edit.after.map.pieces.contains { $0.isCopy && $0.source.contains(moved) }
        }
    }
}

private struct EditSummary {
    var checked = 0
    var excluded: [MarkdownLimit: Int] = [:]
    var problems: [String] = []

    mutating func checkEverySelection(in document: String, typing typed: String) {
        for block in BlockRenderer.render(BlockParser.parse(document), in: document, active: nil) {
            let boundaries = boundaries(of: block.text).sorted()
            for (position, start) in boundaries.enumerated() {
                for end in boundaries[(position + 1)...] { check(start..<end, typing: typed, in: block, of: document) }
            }
        }
    }

    mutating func check(_ document: String, count: Int, typing typed: String, using random: inout SeededGenerator) {
        let blocks = BlockRenderer.render(BlockParser.parse(document), in: document, active: nil)
        for _ in 0..<count {
            guard let block = blocks.randomElement(using: &random) else { return }
            let boundaries = boundaries(of: block.text).sorted()
            let first = Int.random(in: 0..<max(1, boundaries.count - 1), using: &random)
            let last = min(boundaries.count - 1, first + Int.random(in: 1...12, using: &random))
            let selection = boundaries[first]..<boundaries[max(first, last)]
            guard !selection.isEmpty else { continue }
            check(selection, typing: typed, in: block, of: document)
        }
    }

    private mutating func check(_ selection: Range<Int>, typing typed: String, in block: RenderedBlock, of document: String) {
        checked += 1
        guard selection == 0..<block.text.utf16.count else { return check(Edit(selection, typing: typed, in: block, of: document)) }
        let isWhole = block.map.sourceRanges(forDisplay: selection) == [0..<block.source.utf16.count]
        if !isWhole || block.map.insertionOffset(replacing: selection) != 0 { problems.append("\(block.source) isn't replaced") }
    }

    private mutating func check(_ edit: Edit) {
        if let problem = shapeProblem(edit) { problems.append("\(edit.before.source.debugDescription) \(edit.selection): \(problem)") }
        if edit.keepsItsBlock, edit.after.text == edit.expected { return }
        if let limit = MarkdownLimit.reason(for: edit) {
            excluded[limit, default: 0] += 1
            return
        }
        problems.append("""
            \(edit.before.source.debugDescription) with \(edit.typed.debugDescription) at \(edit.selection) is \(edit.source.debugDescription): \
            \(edit.after.text.debugDescription) should be \(edit.expected.debugDescription)
            """)
    }

    private func shapeProblem(_ edit: Edit) -> String? {
        let enclosing = edit.before.map.sourceRange(forDisplay: edit.selection)
        for (range, next) in zip(edit.ranges, edit.ranges.dropFirst()) where range.upperBound >= next.lowerBound {
            return "\(range) and \(next) touch or are out of order"
        }
        if edit.ranges.isEmpty || edit.ranges.contains(where: \.isEmpty) { return "a range is empty" }
        if edit.ranges[0].lowerBound < enclosing.lowerBound || edit.ranges.last!.upperBound > enclosing.upperBound {
            return "\(edit.ranges) isn't in \(enclosing)"
        }
        let keepsSymbols = !edit.partlySelectedElements.isEmpty
        let keepsAPrefix = edit.before.map.keepsLastPrefix(forDisplay: edit.selection)
        return keepsSymbols || keepsAPrefix || edit.ranges == [enclosing] ? nil : "\(edit.ranges) isn't \(enclosing)"
    }

    func report(_ name: String, typing typed: String) {
        let limits = MarkdownLimit.allCases.map { "\($0.rawValue) \(excluded[$0] ?? 0)" }
        print("Edits in \(name) typing \(typed.debugDescription): \(checked) checked, excluded: \(limits.joined(separator: ", "))")
    }
}

@Suite struct DeletionTests {
    private static let typedTexts = ["", "X"]

    @Test(arguments: Fixture.names, typedTexts)
    func editingASelectionInAFixtureLeavesTheRest(name: String, typed: String) throws {
        let text = try Fixture.text(name)
        var summary = EditSummary()
        for seed in 0..<10 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            summary.check(excerpt(of: text, using: &random), count: 100, typing: typed, using: &random)
        }
        summary.report(name, typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: 0..<10, typedTexts)
    func editingASelectionInAMutatedFixtureLeavesTheRest(batch: UInt64, typed: String) throws {
        var summary = EditSummary()
        for (seed, text) in try mutatedFixtures(batch: batch) {
            var random = SeededGenerator(seed: ~seed)
            summary.check(text, count: 30, typing: typed, using: &random)
        }
        summary.report("mutations \(batch)", typing: typed)
        #expect(summary.problems == [])
    }

    @Test(arguments: [
        "- ```\n\ta\n\tb\n  c\n  ```\n\nd", "- <pre>\n\ta\n\tb\n  c\n  </pre>\n\nd", "> ```\n>a\n>b\n>   c\n> ```\n\nd",
        "  ```\na\nb\n   c\n  ```\n\nd", "- ```\n  a\n\n\n  b c\n\td\n  ```\n\ne", "> - ```\n>   a\n>\n>\tb\n>    c\n>   ```\n\nd",
        "-     a\n\n\tb\n      c\n\nd", "1. > ```\n   >a\n   > b\n   >\n   >  c\n   > ```\n\nd",
        "- ab\ncd\n  *ef\n    gh* i\n\nj", "> a **b\n>c** [d\ne](f) `g\n>  h`\n\ni",
    ], typedTexts)
    func editingAnySelectionInLinesWithDifferentPrefixesLeavesTheRest(document: String, typed: String) {
        var summary = EditSummary()
        summary.checkEverySelection(in: document, typing: typed)
        summary.report("small documents", typing: typed)
        #expect(summary.problems == [])
    }
}
