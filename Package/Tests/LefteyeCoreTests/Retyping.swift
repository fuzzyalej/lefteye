import Foundation

@testable import LefteyeCore

struct Retyping {
    static let text = "Zed"

    let typedOver: SelectionEdit
    let deleted: SelectionEdit
    let retyped: [RenderedBlock]
    let source: String

    init(_ page: Page, _ first: DisplayPosition, _ last: DisplayPosition) {
        typedOver = SelectionEdit(page, first, last, typing: Self.text)
        deleted = SelectionEdit(page, first, last, typing: "")
        var typing = page
        _ = typing.apply(deleted.edits, cursor: deleted.cursor)
        var units = Array(typing.buffer.text.utf16)
        if let index = typing.activeIndex {
            let block = typing.blocks[index]
            let position = DisplayPosition(block: index, offset: block.map.display(forSource: deleted.cursor - block.block.range.lowerBound))
            units = applying(SelectionEditor.edits(in: typing, replacing: position, position, with: Self.text).edits, to: units)
        } else {
            units.insert(contentsOf: Self.text.utf16, at: deleted.cursor)
        }
        source = String(decoding: units, as: UTF16.self)
        retyped = BlockRenderer.render(BlockParser.parse(source), in: source, definitions: page.definitions, active: nil)
    }

    var isSame: Bool {
        Self.areSame(Self.shown(typedOver.after), Self.shown(retyped))
    }

    static func areSame(_ first: [RenderedBlock], _ second: [RenderedBlock]) -> Bool {
        first.count == second.count && zip(first, second).allSatisfy(isSame)
    }

    static func isSame(_ first: RenderedBlock, _ second: RenderedBlock) -> Bool {
        first.block.kind == second.block.kind && first.block.containers == second.block.containers
            && Array(first.text.utf16) == Array(second.text.utf16)
    }

    static func shown(_ blocks: [RenderedBlock]) -> [RenderedBlock] {
        blocks.filter { !$0.isBlankLine }
    }

    var problem: String {
        let ends = (typedOver.firstBlock.source.debugDescription, typedOver.lastBlock.source.debugDescription)
        let selection = "\(ends.0) from \(typedOver.first.offset) to \(typedOver.last.offset) in \(ends.1)"
        let start = max(0, (typedOver.edits.first?.range.lowerBound ?? 0) - 40)
        let part = { (text: String) in String(decoding: Array(text.utf16).dropFirst(start).prefix(160), as: UTF16.self).debugDescription }
        return "\(selection): typed over \(part(typedOver.source)), retyped \(part(source))"
    }
}

enum RetypingLimit: String, CaseIterable {
    case nothingIsDeleted
    case onlyABlankLineIsDeleted
    case emptiedItemHoldsTheTextBelow
    case emptiedMarkersReadAsARule
    case emptiedItemCannotHoldIndentedCode
    case cursorIsOnALineOfOnlyPrefixes
    case spaceAfterAMarkerIsRemoved

    func applies(to retyping: Retyping) -> Bool {
        switch self {
        case .nothingIsDeleted: return retyping.deleted.edits.isEmpty
        case .onlyABlankLineIsDeleted:
            let edit = retyping.typedOver
            let isBlank = edit.before[edit.first.block..<edit.last.block].allSatisfy(\.isBlankLine)
            return isBlank && edit.last.offset == 0 && !edit.lastBlock.isInline
        case .emptiedItemHoldsTheTextBelow:
            let (typed, retyped) = (retyping.typedOver, Retyping.shown(retyping.retyped).map(\.text))
            let first = typed.firstSelectedBlock
            let holdsMarker = typed.before[first].block.containers.contains(where: \.holdsMarker)
            let removesMarker = first == typed.first.block && typed.firstBlock.isActive && typed.first.offset < typed.inactiveContentStart(of: first)
            let coversItem = holdsMarker && !removesMarker && (typed.first.offset == 0 || first > typed.first.block)
            return coversItem && zip(retyped, Retyping.shown(typed.after).map(\.text)).contains {
                $0 != $1 && $1 == Retyping.text && $0.hasPrefix(Retyping.text + " ")
            }
        case .emptiedItemCannotHoldIndentedCode:
            let typed = retyping.typedOver
            let next = typed.before[(typed.last.block + 1)...].first { !$0.isBlankLine }
            guard typed.firstBlock.block.containers.contains(where: \.holdsMarker), let next, case .code = next.block.kind else { return false }
            let (over, again) = (Retyping.shown(typed.after), Retyping.shown(retyping.retyped))
            return !next.startsOnAnyLine && over.count == again.count && zip(over, again).allSatisfy { over, again in
                Retyping.isSame(over, again) || over.block.kind == next.block.kind && again.block.kind == .paragraph
                    && over.text.trimmingCharacters(in: .whitespaces) == again.text.trimmingCharacters(in: .whitespaces)
            }
        case .cursorIsOnALineOfOnlyPrefixes:
            let units = Array(retyping.deleted.source.utf16)
            let cursor = retyping.deleted.cursor
            let start = (units[..<cursor].lastIndex(of: 0x0A) ?? -1) + 1
            let end = units[cursor...].firstIndex(of: 0x0A) ?? units.count
            let isOnlyPrefixes = start > 0 && units[start..<end].allSatisfy { " >\t".utf16.contains($0) } && units[start - 1] == 0x0A
                && start > 1 && units[start - 2] != 0x0A && retyping.deleted.typed.isEmpty && retyping.typedOver.first.offset > 0
            let below = { (blocks: [RenderedBlock]) in Array(Retyping.shown(blocks).drop { !$0.text.contains(Retyping.text) }.dropFirst()) }
            return isOnlyPrefixes && Retyping.areSame(below(retyping.typedOver.after), below(retyping.retyped))
        case .emptiedMarkersReadAsARule:
            let block = retyping.typedOver.firstBlock
            let marker = String(decoding: Array(block.source.utf16)[..<block.map.content.lowerBound], as: UTF16.self)
            return retyping.typedOver.first.offset == 0 && BlockParser.parse(marker).first?.kind == .rule
        case .spaceAfterAMarkerIsRemoved:
            let withoutSpace = { (blocks: [RenderedBlock]) in
                Retyping.shown(blocks).map { block in
                    "\(block.block.kind) \(block.block.containers) " + block.text.replacingOccurrences(of: Retyping.text + " ", with: Retyping.text)
                }
            }
            return withoutSpace(retyping.typedOver.after) == withoutSpace(retyping.retyped)
        }
    }
}

struct RetypingSummary {
    var checked = 0
    var excluded: [RetypingLimit: Int] = [:]
    var problems: [String] = []

    mutating func check(_ page: Page, count: Int, using random: inout SeededGenerator) {
        guard !page.blocks.isEmpty else { return }
        for _ in 0..<count {
            let first = Int.random(in: 0..<page.blocks.count, using: &random)
            let last = min(page.blocks.count - 1, first + [0, 0, 1, 2, 3].randomElement(using: &random)!)
            func position(in block: Int, isWhole: Bool, _ edge: Int) -> DisplayPosition {
                let offsets = boundaries(of: page.blocks[block].text).sorted()
                return DisplayPosition(block: block, offset: isWhole ? (edge == 0 ? 0 : offsets.last!) : offsets.randomElement(using: &random)!)
            }
            let isWhole = [Bool.random(using: &random), Bool.random(using: &random)]
            let places = [position(in: first, isWhole: isWhole[0], 0), position(in: last, isWhole: isWhole[1], 1)].sorted()
            check(Retyping(page, places[0], places[1]))
        }
    }

    mutating func check(_ retyping: Retyping) {
        guard retyping.typedOver.first < retyping.typedOver.last else { return }
        checked += 1
        if retyping.isSame { return }
        if let limit = RetypingLimit.allCases.first(where: { $0.applies(to: retyping) }) {
            excluded[limit, default: 0] += 1
        } else {
            problems.append(retyping.problem)
        }
    }

    func report(_ name: String) {
        let limits = RetypingLimit.allCases.compactMap { limit in excluded[limit].map { "\(limit.rawValue) \($0)" } }
        print("Retyping in \(name): \(checked) checked, excluded: \(limits.joined(separator: ", "))")
    }
}
