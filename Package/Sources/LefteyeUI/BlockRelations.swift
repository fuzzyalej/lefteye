import Foundation
import LefteyeCore

extension Block.Container {
    var isBox: Bool {
        switch self {
        case .quote, .callout: true
        case .bullet, .ordered, .task: false
        }
    }

    var isFirst: Bool {
        switch self {
        case .bullet(let first), .ordered(_, let first), .task(_, let first): first
        case .quote, .callout: false
        }
    }

    func isSameKind(as other: Block.Container) -> Bool {
        switch (self, other) {
        case (.quote, .quote): true
        case (.callout(let one), .callout(let two)): one == two
        case (.quote, _), (.callout, _), (_, .quote), (_, .callout): false
        default: true
        }
    }
}

extension Block {
    var boxCount: Int { containers.filter(\.isBox).count }
    var isInList: Bool { containers.contains { !$0.isBox } }

    var isListItem: Bool {
        kind == .paragraph && containers.last.map { !$0.isBox } ?? false
    }

    var startsListItem: Bool {
        containers.last?.isFirst ?? false
    }

    func sharedContainers(with next: Block) -> Int {
        guard !containers.isEmpty, !next.containers.isEmpty else { return 0 }
        let touches = next.range.lowerBound - range.upperBound <= 1
        var count = 0
        for (own, other) in zip(containers, next.containers) {
            guard own.isSameKind(as: other), !other.isFirst, touches || !own.isBox else { break }
            count += 1
        }
        return count
    }

    func sharedBoxes(with next: Block) -> Int {
        containers.prefix(sharedContainers(with: next)).filter(\.isBox).count
    }
}

struct TitleLine: Equatable {
    let space: CGFloat
    let blankLines: Int
    let hasContent: Bool
}

struct Neighborhood {
    static let thinnestLine: CGFloat = 1

    let blocks: [RenderedBlock]
    let theme: Theme

    func sharedBefore(_ index: Int) -> Int {
        index > 0 ? blocks[index - 1].block.sharedContainers(with: blocks[index].block) : 0
    }

    func sharedAfter(_ index: Int) -> Int {
        index + 1 < blocks.count ? blocks[index].block.sharedContainers(with: blocks[index + 1].block) : 0
    }

    func titleLine(_ index: Int) -> TitleLine? {
        guard isTitleLine(index) else { return nil }
        let content = content(after: index)
        let end = content ?? endOfBlankLines(after: index)
        return TitleLine(space: space(belowTitle: index, content), blankLines: end - index - 1, hasContent: content.map { isBeside(index, $0) } ?? false)
    }

    private func isBeside(_ title: Int, _ content: Int) -> Bool {
        let block = blocks[content].block
        return content == title + 1 && block.kind == .paragraph && block.containers.count == blocks[title].block.containers.count
    }

    func separatorHeight(_ index: Int) -> CGFloat? {
        guard isBlankLine(index), let previous = content(before: index) else { return nil }
        let next = content(after: index)
        let total: CGFloat
        if isTitleLine(previous) {
            total = space(belowTitle: previous, next)
        } else {
            guard let next else { return nil }
            total = theme.gap(between: blocks[previous].block, and: blocks[next].block, sharedBoxes: blocks[index].block.boxCount)
        }
        guard index == previous + 1 else { return Self.thinnestLine }
        let others = CGFloat((next ?? endOfBlankLines(after: index)) - index - 1) * Self.thinnestLine
        return max(Self.thinnestLine, total - others)
    }

    func gap(above index: Int) -> CGFloat {
        let slack = index > 0 && blocks[index - 1].block.kind == .rule ? theme.ruleSlack.below : 0
        return max(0, space(above: index) - slack - ruleInset(index))
    }

    func ruleInset(_ index: Int) -> CGFloat {
        blocks[index].block.kind == .rule ? min(theme.ruleSlack.above, space(above: index)) : 0
    }

    private func space(above index: Int) -> CGFloat {
        guard index > 0, separatorHeight(index) == nil, separatorHeight(index - 1) == nil else { return 0 }
        let previous = blocks[index - 1].block
        let next = blocks[index].block
        let sharedBoxes = previous.sharedBoxes(with: next)
        guard !isTitleLine(index - 1) || sharedBoxes < previous.boxCount else { return space(belowTitle: index - 1, index) }
        return theme.gap(between: previous, and: next, sharedBoxes: sharedBoxes)
    }
}

extension Neighborhood {
    private func isTitleLine(_ index: Int) -> Bool {
        let rendered = blocks[index]
        guard rendered.block.kind == .paragraph, case .callout? = rendered.block.containers.last else { return false }
        let hasOnlyTitle = rendered.isActive ? rendered.startsWithCalloutMarker && !rendered.text.contains("\n") : rendered.text.isEmpty
        return hasOnlyTitle && sharedBefore(index) < rendered.block.containers.count
    }

    func isBlankLine(_ index: Int) -> Bool {
        let rendered = blocks[index]
        return !rendered.isActive && rendered.text.isEmpty && rendered.block.kind == .paragraph && rendered.block.boxCount > 0
            && !rendered.block.containers.contains(where: \.isFirst) && !isTitleLine(index)
    }

    private func content(before index: Int) -> Int? {
        let boxes = blocks[index].block.boxCount
        var position = index
        repeat {
            guard position > 0, blocks[position - 1].block.sharedBoxes(with: blocks[position].block) >= boxes else { return nil }
            position -= 1
        } while isBlankLine(position)
        return position
    }

    private func content(after index: Int) -> Int? {
        let end = endOfBlankLines(after: index)
        guard end < blocks.count, blocks[end - 1].block.sharedBoxes(with: blocks[end].block) >= blocks[index].block.boxCount else {
            return nil
        }
        return end
    }

    private func endOfBlankLines(after index: Int) -> Int {
        let boxes = blocks[index].block.boxCount
        var position = index + 1
        while position < blocks.count, isBlankLine(position),
            blocks[position - 1].block.sharedBoxes(with: blocks[position].block) >= boxes
        {
            position += 1
        }
        return position
    }

    private func space(belowTitle index: Int, _ content: Int?) -> CGFloat {
        guard content != nil else { return 0 }
        switch theme.callout.layout {
        case .above, .runIn: return theme.callout.titleGap
        case .side, .frame, .margin: return 0
        }
    }
}

extension Theme {
    var ruleHeight: CGFloat {
        rule.shape == .dots ? rule.dotSize : rule.lineWidth
    }

    var ruleSlack: (above: CGFloat, below: CGFloat) {
        let slack = max(0, body.lineHeight - ruleHeight)
        let above = (slack / 2).rounded(.down)
        return (above, slack - above)
    }

    func gap(between previous: Block, and next: Block, sharedBoxes: Int) -> CGFloat {
        let startsBox = sharedBoxes < next.boxCount
        if case .heading(let level) = next.kind, !startsBox {
            return previous.kind == .frontMatter ? frontMatter.spaceAfter : headings[level - 1].spaceBefore
        }
        let endsBox = sharedBoxes < previous.boxCount
        if case .heading(let level) = previous.kind, !endsBox { return headings[level - 1].spaceAfter }
        if previous.kind == .frontMatter { return frontMatter.spaceAfter }
        if previous.kind == .rule || next.kind == .rule { return rule.space }
        guard !startsBox, !endsBox, previous.kind == .paragraph, next.kind == .paragraph else {
            return layout.blockGap
        }
        switch (previous.isListItem, next.isListItem) {
        case (true, true): return next.startsListItem ? list.itemGap : layout.paragraphGap
        case (false, false): return layout.paragraphGap
        default: return layout.listGap
        }
    }
}
