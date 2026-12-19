import Foundation

public enum FindScope: Sendable {
    case display, source
}

public struct FindPoint: Equatable, Sendable {
    public let source: Int
    public let shown: DisplayPosition?
    public let isDisplayed: Bool

    init(source: Int, shown: DisplayPosition?) {
        self.source = source
        self.shown = shown
        isDisplayed = shown != nil
    }

    private init(source: Int, isDisplayed: Bool) {
        self.source = source
        shown = nil
        self.isDisplayed = isDisplayed
    }

    func moved(to source: Int) -> FindPoint {
        FindPoint(source: source, isDisplayed: isDisplayed)
    }
}

public struct FindMatch: Equatable, Sendable {
    public let block: Int
    public let endBlock: Int
    public let display: Range<Int>?
    public let start: FindPoint
    public let end: FindPoint

    init(block: Int, endBlock: Int? = nil, display: Range<Int>?, start: FindPoint, end: FindPoint) {
        self.block = block
        self.endBlock = endBlock ?? block
        self.display = display
        self.start = start
        self.end = end
    }

    public var source: Range<Int> { start.source..<max(start.source, end.source) }
    public var isInOneBlock: Bool { endBlock == block }

    public func moved(through edits: [SourceEdit]) -> FindMatch {
        let starts = [start.source, end.source].map { Self.offset($0, movedThrough: edits) }
        return FindMatch(block: block, endBlock: endBlock, display: nil, start: start.moved(to: starts[0]), end: end.moved(to: max(starts[0], starts[1])))
    }

    private static func offset(_ offset: Int, movedThrough edits: [SourceEdit]) -> Int {
        var growth = 0
        for edit in edits {
            if edit.range.upperBound <= offset {
                growth += edit.replacement.utf16.count - edit.range.count
            } else if edit.range.lowerBound < offset {
                return edit.range.lowerBound + growth + edit.replacement.utf16.count
            } else {
                break
            }
        }
        return offset + growth
    }
}

public struct FindText: Sendable {
    public static let separator = "\n"

    public let scope: FindScope
    public let texts: [String]
    public let starts: [Int]
    public let length: Int
    private let blocks: [FindBlock]

    init(scope: FindScope, blocks: [FindBlock]) {
        self.scope = scope
        self.blocks = blocks
        texts = blocks.map(\.text)
        var start = 0
        starts = blocks.map { block in
            defer { start += block.length + 1 }
            return start
        }
        length = max(0, start - 1)
    }

    public var string: String { texts.joined(separator: Self.separator) }

    public func block(at offset: Int) -> Int? {
        guard !starts.isEmpty else { return nil }
        return max(0, starts.partitionPoint { $0 <= offset } - 1)
    }

    public func match(_ range: Range<Int>) -> FindMatch? {
        guard let first = block(at: range.lowerBound), let last = block(at: max(range.lowerBound, range.upperBound)) else { return nil }
        let start = point(in: first, at: range.lowerBound - starts[first], isEnd: false)
        let end = point(in: last, at: max(range.lowerBound, range.upperBound) - starts[last], isEnd: true)
        guard first == last else { return FindMatch(block: first, endBlock: last, display: nil, start: start, end: end) }
        let block = blocks[first]
        let local = min(range.lowerBound - starts[first], block.length)..<min(max(range.upperBound, range.lowerBound) - starts[first], block.length)
        guard let display = block.display(of: local) else {
            return FindMatch(block: first, display: nil, start: start, end: end.source < start.source ? start : end)
        }
        let source = block.innerSource(of: display).shifted(by: block.start)
        return FindMatch(
            block: first, display: display,
            start: FindPoint(source: source.lowerBound, shown: DisplayPosition(block: first, offset: display.lowerBound)),
            end: FindPoint(source: source.upperBound, shown: DisplayPosition(block: first, offset: display.upperBound)))
    }

    private func point(in index: Int, at offset: Int, isEnd: Bool) -> FindPoint {
        let block = blocks[index]
        let local = min(max(0, offset), block.length)
        let display = block.displayOffset(at: local, isEnd: isEnd).map { DisplayPosition(block: index, offset: $0) }
        return FindPoint(source: block.start + block.source(at: local, isEnd: isEnd), shown: display)
    }

    public func offset(inBlock index: Int, display offset: Int) -> Int {
        starts[index] + blocks[index].find(atDisplay: offset)
    }

    public func offset(inBlock index: Int, source offset: Int) -> Int {
        let block = blocks[index]
        return starts[index] + block.find(atSource: offset - block.start)
    }
}

public struct FindReplacements: Equatable, Sendable {
    public let edits: [SourceEdit]
    public let later: [Int]
}

extension PageModel {
    public func edits(replacing match: FindMatch, with text: String) -> [SourceEdit] {
        var working = ReplacingPage(page, activating: [match], with: [text])
        return working.edits(replacing: match, with: text)
    }

    public func replacements(of matches: [FindMatch], with texts: [String]) -> FindReplacements {
        var working = ReplacingPage(page, activating: matches, with: texts)
        var found: [(edit: SourceEdit, match: Int)] = []
        for (index, (match, text)) in zip(matches, texts).enumerated() {
            for edit in working.edits(replacing: match, with: text) { found.append((edit, index)) }
        }
        found.sort { first, second in
            (first.edit.range.lowerBound, first.edit.range.upperBound, first.match)
                < (second.edit.range.lowerBound, second.edit.range.upperBound, second.match)
        }
        var later = Set<Int>()
        var reach: (end: Int, match: Int)?
        var previous: (start: Int, match: Int)?
        for (edit, match) in found {
            if let reach, reach.match != match, edit.range.lowerBound < reach.end { later.formUnion([reach.match, match]) }
            if let previous, previous.match != match, previous.start == edit.range.lowerBound { later.formUnion([previous.match, match]) }
            if edit.range.upperBound >= (reach?.end ?? 0) { reach = (edit.range.upperBound, match) }
            previous = (edit.range.lowerBound, match)
        }
        let edits = later.isEmpty ? found.map(\.edit) : found.filter { !later.contains($0.match) }.map(\.edit)
        return FindReplacements(edits: edits, later: later.sorted { matches[$0].source.lowerBound > matches[$1].source.lowerBound })
    }

    public func perform(_ plan: FindReplacements, of matches: [FindMatch], with texts: [String], using perform: ([SourceEdit]) -> Void) {
        var performed: [[SourceEdit]] = []
        if !plan.edits.isEmpty {
            perform(plan.edits)
            performed.append(plan.edits)
        }
        for index in plan.later {
            let match = performed.reduce(matches[index]) { $0.moved(through: $1) }
            let edits = edits(replacing: match, with: texts[index])
            guard !edits.isEmpty else { continue }
            perform(edits)
            performed.append(edits)
        }
    }

    public func findText(_ scope: FindScope) -> FindText {
        let blocks = page.blocks.map { rendered -> FindBlock in
            switch scope {
            case .source: return FindBlock(sourceOf: rendered)
            case .display:
                let inactive = rendered.isActive ? page.render(rendered.block, rendered.source, isActive: false) : rendered
                return FindBlock(displayOf: inactive)
            }
        }
        return FindText(scope: scope, blocks: blocks)
    }
}

private struct ReplacingPage {
    private var page: Page
    private var actives: [Int: RenderedBlock] = [:]
    private var shown: (index: Int, inactive: RenderedBlock)?

    init(_ page: Page, activating matches: [FindMatch], with texts: [String]) {
        var page = page
        if let index = page.activeIndex, !page.blocks[index].block.range.isEmpty {
            let block = page.blocks[index]
            page.show(page.render(block.block, block.source, isActive: false), at: index)
            actives[index] = block
        }
        self.page = page
        var indices: [Int] = []
        for (match, text) in zip(matches, texts) {
            let match = match.block < page.blocks.count ? Self.narrowed(match, typing: text, in: page.blocks[match.block]) : match
            guard let index = Self.hiddenPoint(of: match).flatMap({ page.block(at: $0.source) }), actives[index] == nil, indices.last != index
            else { continue }
            indices.append(index)
        }
        let wanted = Array(Set(indices).subtracting(actives.keys)).sorted()
        for (index, rendered) in zip(wanted, page.activeRenders(of: wanted)) { actives[index] = rendered }
    }

    private static func hiddenPoint(of match: FindMatch) -> FindPoint? {
        [match.start, match.end].first { !$0.isDisplayed }
    }

    private static func narrowed(_ match: FindMatch, typing text: String, in block: RenderedBlock) -> FindMatch {
        guard !text.isEmpty, match.isInOneBlock, let display = match.display, !block.isActive,
            let element = block.map.elements.filter({ $0.display == display }).min(by: { $0.source.count < $1.source.count })
        else { return match }
        let start = block.block.range.lowerBound
        return FindMatch(
            block: match.block, display: nil, start: FindPoint(source: start + element.content.lowerBound, shown: nil),
            end: FindPoint(source: start + element.content.upperBound, shown: nil))
    }

    mutating func edits(replacing match: FindMatch, with text: String) -> [SourceEdit] {
        var match = match
        if match.display != nil, match.block < page.blocks.count {
            let inactive = shown.flatMap { $0.index == match.block ? $0.inactive : nil } ?? page.blocks[match.block]
            match = Self.narrowed(match, typing: text, in: inactive)
        }
        activate(Self.hiddenPoint(of: match).flatMap { page.block(at: $0.source) })
        let positions = [match.start, match.end].compactMap(position)
        guard positions.count == 2, positions[0] <= positions[1] else { return [] }
        return SelectionEditor.edits(in: page, replacing: positions[0], positions[1], with: text).edits
    }

    private mutating func activate(_ index: Int?) {
        if let shown, shown.index != index {
            page.show(shown.inactive, at: shown.index)
            self.shown = nil
        }
        guard let index, shown == nil else { return }
        let inactive = page.blocks[index]
        let active = actives[index] ?? page.render(inactive.block, inactive.source, isActive: true)
        actives[index] = active
        page.show(active, at: index)
        shown = (index, inactive)
    }

    private func position(_ point: FindPoint) -> DisplayPosition? {
        let blocks = page.blocks
        if let shown = point.shown, shown.block < blocks.count, !blocks[shown.block].isActive { return shown }
        guard let index = page.block(at: point.source) else { return nil }
        let rendered = blocks[index]
        return DisplayPosition(block: index, offset: rendered.map.display(forSource: point.source - rendered.block.range.lowerBound))
    }
}

struct FindBlock: Sendable {
    struct Piece: Sendable {
        enum Target: Sendable {
            case display(Int)
            case source(Int)
        }

        let find: Range<Int>
        let display: Range<Int>
        let target: Target
    }

    private static let objectCharacter: UInt16 = 0xFFFC

    let text: String
    let length: Int
    let start: Int
    let map: PositionMap?
    private let pieces: [Piece]

    init(sourceOf rendered: RenderedBlock) {
        text = rendered.source
        length = text.utf16.count
        start = rendered.block.range.lowerBound
        map = nil
        pieces = [Piece(find: 0..<length, display: 0..<0, target: .source(0))]
    }

    init(displayOf rendered: RenderedBlock) {
        start = rendered.block.range.lowerBound
        map = rendered.map
        let display = rendered.text.utf16
        if display.count == 1, display.first == Self.objectCharacter, let object = Self.objectText(of: rendered) {
            text = object.text
            length = text.utf16.count
            pieces = length == 0 ? [] : [Piece(find: 0..<length, display: 0..<1, target: .source(object.start))]
            return
        }
        let images = rendered.runs.filter { run in
            run.range.count == 1 && run.styles.contains(where: \.isImage)
        }
        guard !images.isEmpty else {
            text = rendered.text
            length = display.count
            pieces = length == 0 ? [] : [Piece(find: 0..<length, display: 0..<length, target: .display(0))]
            return
        }
        var units: [UInt16] = []
        var pieces: [Piece] = []
        var position = 0
        let all = Array(display)
        func addDisplay(upTo end: Int) {
            guard position < end else { return }
            pieces.append(Piece(find: units.count..<(units.count + end - position), display: position..<end, target: .display(position)))
            units += all[position..<end]
            position = end
        }
        for image in images {
            addDisplay(upTo: image.range.lowerBound)
            let alt = Self.altText(of: image.range, in: rendered)
            let altUnits = Array(alt.text.utf16)
            if !altUnits.isEmpty {
                pieces.append(Piece(find: units.count..<(units.count + altUnits.count), display: image.range, target: .source(alt.start)))
            }
            units += altUnits
            position = image.range.upperBound
        }
        addDisplay(upTo: all.count)
        text = String(decoding: units, as: UTF16.self)
        length = units.count
        self.pieces = pieces
    }

    private static func objectText(of rendered: RenderedBlock) -> (text: String, start: Int)? {
        let source = rendered.source
        switch rendered.block.kind {
        case .table: return (source, 0)
        case .rule: return ("", 0)
        case .frontMatter:
            let units = Array(source.utf16)
            guard let first = units.firstIndex(of: 0x0A), let last = units.lastIndex(of: 0x0A), first < last else { return (source, 0) }
            return (String(decoding: units[(first + 1)..<last], as: UTF16.self), first + 1)
        case .image:
            guard let run = rendered.runs.first, run.range == 0..<1 else { return nil }
            return altText(of: run.range, in: rendered)
        default: return nil
        }
    }

    private static func altText(of display: Range<Int>, in rendered: RenderedBlock) -> (text: String, start: Int) {
        let units = Array(rendered.source.utf16)
        if rendered.runs.contains(where: { $0.range == display && $0.styles.contains(where: \.isHTMLImage) }) {
            return htmlAltText(of: rendered.map.innerSourceRange(forDisplay: display), in: units)
        }
        let element = rendered.map.sourceRange(forDisplay: display)
        guard element.upperBound <= units.count, element.count >= 4, units[element.lowerBound] == 0x21, units[element.lowerBound + 1] == 0x5B
        else { return ("", element.lowerBound) }
        let start = element.lowerBound + 2
        let alt = rendered.runs.lazy.compactMap { run -> String? in
            guard run.range == display else { return nil }
            for style in run.styles { if case .image(_, let alt) = style { return alt } }
            return nil
        }.first ?? ""
        let altUnits = Array(alt.utf16)
        if start + altUnits.count <= element.upperBound, Array(units[start..<(start + altUnits.count)]) == altUnits {
            return (alt, start)
        }
        var end = element.upperBound - 1
        while end > start, !(units[end] == 0x5D && (end + 1 == element.upperBound || units[end + 1] == 0x28 || units[end + 1] == 0x5B)) {
            end -= 1
        }
        return (String(decoding: units[start..<max(start, end)], as: UTF16.self), start)
    }

    private static func htmlAltText(of tag: Range<Int>, in units: [UInt16]) -> (text: String, start: Int) {
        guard tag.upperBound <= units.count, let alt = HTMLImage.altRange(inTag: String(decoding: units[tag], as: UTF16.self)) else {
            return ("", tag.lowerBound)
        }
        let start = tag.lowerBound + alt.lowerBound
        return (String(decoding: units[start..<(tag.lowerBound + alt.upperBound)], as: UTF16.self), start)
    }

    func displayOffset(at offset: Int, isEnd: Bool) -> Int? {
        let candidates = pieces.filter { $0.find.lowerBound <= offset && offset <= $0.find.upperBound }
        guard let piece = isEnd ? candidates.first : candidates.last else { return pieces.isEmpty ? 0 : nil }
        switch piece.target {
        case .display(let start): return start + offset - piece.find.lowerBound
        case .source:
            if isEnd { return offset == piece.find.lowerBound ? piece.display.lowerBound : nil }
            return offset == piece.find.upperBound ? piece.display.upperBound : nil
        }
    }

    func display(of local: Range<Int>) -> Range<Int>? {
        guard let piece = pieces.first(where: { $0.find.lowerBound <= local.lowerBound && local.upperBound <= $0.find.upperBound }),
            case .display(let start) = piece.target
        else { return nil }
        let offset = start - piece.find.lowerBound
        return (local.lowerBound + offset)..<(local.upperBound + offset)
    }

    func innerSource(of display: Range<Int>) -> Range<Int> {
        guard let map else { return display }
        return map.innerSourceRange(forDisplay: display)
    }

    func source(at offset: Int, isEnd: Bool) -> Int {
        let candidates = pieces.filter { $0.find.lowerBound <= offset && offset <= $0.find.upperBound }
        guard let piece = isEnd ? candidates.first : candidates.last else {
            return pieces.last.map { source(at: $0.find.upperBound, isEnd: true) } ?? 0
        }
        switch piece.target {
        case .source(let start): return start + offset - piece.find.lowerBound
        case .display(let start):
            let display = start + offset - piece.find.lowerBound
            guard let map else { return display }
            return isEnd && display > 0 ? map.innerSourceRange(forDisplay: (display - 1)..<display).upperBound : map.source(forDisplay: display)
        }
    }

    func find(atDisplay offset: Int) -> Int {
        for piece in pieces where piece.display.lowerBound <= offset && offset <= piece.display.upperBound {
            switch piece.target {
            case .display(let start): return piece.find.lowerBound + offset - start
            case .source: return offset == piece.display.lowerBound ? piece.find.lowerBound : piece.find.upperBound
            }
        }
        return pieces.last(where: { $0.display.upperBound <= offset })?.find.upperBound ?? 0
    }

    func find(atSource offset: Int) -> Int {
        for piece in pieces {
            guard case .source(let start) = piece.target, start <= offset, offset <= start + piece.find.count else { continue }
            return piece.find.lowerBound + offset - start
        }
        guard let map else { return min(max(0, offset), length) }
        return find(atDisplay: map.display(forSource: offset))
    }
}

extension PositionMap {
    func innerSourceRange(forDisplay range: Range<Int>) -> Range<Int> {
        let start = source(forDisplay: range.lowerBound)
        guard range.upperBound > range.lowerBound else { return start..<start }
        let last = range.upperBound - 1
        let position = pieces.partitionPoint { $0.display.lowerBound <= last }
        guard position > 0 else { return start..<start }
        let piece = pieces[position - 1]
        let end: Int
        if piece.isCopy {
            end = piece.source.lowerBound + min(last - piece.display.lowerBound + 1, piece.source.count)
        } else {
            end = piece.nextLineContent ?? piece.source.upperBound
        }
        return start..<max(start, end)
    }
}

extension Range<Int> {
    fileprivate func shifted(by offset: Int) -> Range<Int> {
        (lowerBound + offset)..<(upperBound + offset)
    }
}
