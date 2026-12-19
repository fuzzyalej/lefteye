import LefteyeCore

struct TextDirection: Hashable {
    var isRightToLeft = false
    var isBoxRightToLeft = false

    init() {}

    init(of index: Int, in blocks: [RenderedBlock], after previous: TextDirection?) {
        let rendered = blocks[index]
        let before = index > 0 ? blocks[index - 1].block : nil
        let hasBox = rendered.block.boxCount > 0
        if hasBox {
            let continuesBox = (before?.sharedBoxes(with: rendered.block) ?? 0) > 0
            isBoxRightToLeft = continuesBox ? previous?.isBoxRightToLeft ?? false : Self.firstDirection(inBoxAt: index, blocks) ?? false
        }
        let continuesContainer = (before?.sharedContainers(with: rendered.block) ?? 0) > 0
        let inherited = continuesContainer ? previous?.isRightToLeft ?? false : isBoxRightToLeft
        isRightToLeft = rendered.isRightToLeft ?? inherited
        if !hasBox { isBoxRightToLeft = isRightToLeft }
    }

    private static func firstDirection(inBoxAt index: Int, _ blocks: [RenderedBlock]) -> Bool? {
        var position = index
        while true {
            if let direction = blocks[position].isRightToLeft { return direction }
            guard position + 1 < blocks.count, blocks[position].block.sharedBoxes(with: blocks[position + 1].block) > 0 else { return nil }
            position += 1
        }
    }
}

extension RenderedBlock {
    var isRightToLeft: Bool? {
        switch block.kind {
        case .code, .html, .linkDefinitions, .frontMatter, .rule: nil
        case .table: source.isRightToLeft
        case .image: runs.lazy.compactMap(\.imageText).first?.isRightToLeft
        case .heading, .paragraph: isActive ? direction(skipping: .symbol) : text.isRightToLeft
        }
    }

    private func direction(skipping style: Run.Style) -> Bool? {
        var position = 0
        let units = text.utf16
        func piece(_ range: Range<Int>) -> Bool? {
            let start = units.index(units.startIndex, offsetBy: range.lowerBound)
            let end = units.index(units.startIndex, offsetBy: range.upperBound)
            return text[start..<end].isRightToLeft
        }
        for run in runs where run.styles.contains(style) {
            if let direction = piece(position..<run.range.lowerBound) { return direction }
            position = run.range.upperBound
        }
        return piece(position..<units.count)
    }
}

extension StringProtocol {
    var isRightToLeft: Bool? {
        for scalar in unicodeScalars {
            if let direction = scalar.isRightToLeft { return direction }
        }
        return nil
    }
}

extension Unicode.Scalar {
    private static let rightToLeftBlocks: [ClosedRange<UInt32>] = [
        0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF,
    ]
    private static let chineseJapaneseKoreanBlocks: [ClosedRange<UInt32>] = [
        0x1100...0x11FF, 0x2E80...0x9FFF, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF,
        0x16FE0...0x18DFF, 0x1AFF0...0x1B2FF, 0x1F200...0x1F2FF, 0x20000...0x3FFFF,
    ]

    var isRightToLeft: Bool? {
        if isASCII { return properties.isAlphabetic ? false : nil }
        if value == 0x200F || value == 0x061C { return true }
        if value == 0x200E { return false }
        guard properties.isAlphabetic, properties.generalCategory != .nonspacingMark else { return nil }
        return Self.rightToLeftBlocks.contains { $0.contains(value) }
    }

    var isChineseJapaneseOrKorean: Bool {
        value >= 0x1100 && Self.chineseJapaneseKoreanBlocks.contains { $0.contains(value) }
    }
}
