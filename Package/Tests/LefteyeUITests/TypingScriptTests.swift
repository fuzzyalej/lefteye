import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite struct TypingScriptTests {
    nonisolated static let rightToLeft = """
        # כותרת ראשית

        זו פסקה בעברית עם **מודגש** ו`קוד` וגם [קישור](a.md) ועוד מילים כדי שהשורה תהיה ארוכה.

        - פריט ראשון
        - פריט שני עם *הדגשה*
          - פריט פנימי

        > ציטוט בערבית: هذا نص عربي مع **عريض** وكلمات أخرى

        | עמודה | قيمة |
        |---|---|
        | א | ١ |

        English after the right-to-left text.
        """

    nonisolated static let callouts = """
        > [!NOTE]
        > A note with **bold** and `code` in it.

        > [!WARNING] Read this first
        > Line one of the warning.
        > - a list in the callout
        >   - nested deeper

        > [!TIP]
        > > A quote inside the tip.
        > ```swift
        > let x = 1
        > ```

        > [!IMPORTANT]

        A paragraph after the callouts.
        """

    nonisolated static let fixtures: [String] = ["search-move", "agent-plan", "nested-lists", "tables", "commonmark", "right-to-left", "callouts"]

    static func source(_ name: String) -> String {
        switch name {
        case "search-move": return Fixture.searchMove
        case "right-to-left": return rightToLeft
        case "callouts": return callouts
        case "commonmark":
            let text = Fixture.read(Fixture.core.first { $0.lastPathComponent == "commonmark-spec.md" }!)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            return lines[1_200..<1_420].joined(separator: "\n")
        default: return Fixture.read(Fixture.core.first { $0.lastPathComponent == "\(name).md" }!)
        }
    }

    private static let typed = [
        "a", "Zw", " ", "é", "\u{1F389}", "\u{5D0}\u{5D1}", "\u{627}", "**", "`", "```", "```\n", "# ", "- ", "> ", "x\ny", "\n", "\n\n", "| a |",
        "[l](u)",
    ]

    @Test(arguments: fixtures) func typingScriptsMatchAPageBuiltFromScratch(name: String) async {
        for seed in UInt64(1)...6 {
            await run(Self.source(name), seed: seed, steps: 60, name: name)
        }
    }

    private func run(_ source: String, seed: UInt64, steps: Int, name: String) async {
        var random = Random(seed: seed)
        let page = EditingPage(source)
        defer { page.finish() }
        let replay = PageModel(source: source)
        var log: [EditingState.ModelChange] = []
        page.textView.editing.onModelChange = { log.append($0) }
        page.textView.editing.reparseDelay = .seconds(3_600)
        for step in 0..<steps {
            let before = page.source
            let action = act(on: page, using: &random)
            let note = "\(name) seed \(seed) step \(step) \(action.name)"
            if let expected = action.expected { #expect(page.source == expected, "fresh model \(note) from \(before.debugDescription)") }
            for change in log {
                switch change {
                case .edits(let edits, let cursor): _ = replay.apply(edits, cursor: cursor)
                case .restore(let edits, let cursor): _ = replay.restore(edits, cursor: cursor)
                case .activation(let offset): _ = replay.activate(at: offset)
                }
            }
            log = []
            if action.name.hasPrefix("fence") || Int.random(in: 0..<8, using: &random) == 0 {
                await page.textView.reparseNow()
                _ = await replay.reparse()
            }
            #expect(page.source.utf8.elementsEqual(replay.source.utf8), "\(note)")
            #expect(page.model.blocks == replay.blocks, "\(note)")
            page.expectInStep(note)
            if !page.source.utf8.elementsEqual(replay.source.utf8) || page.storage.string != page.model.blocks.map(\.text).joined(separator: "\n") { return }
        }
        await page.textView.reparseNow()
        let fresh = PageModel(source: page.source)
        _ = fresh.activate(at: page.model.cursor)
        #expect(page.model.blocks.map(\.text) == fresh.blocks.map(\.text), "\(name) seed \(seed) after reparse")
        page.expectInStep("\(name) seed \(seed) after reparse")
        let final = page.source
        var undone = 0
        while page.undo.canUndo {
            page.undo.undo()
            undone += 1
        }
        #expect(page.source.utf8.elementsEqual(source.utf8), "\(name) seed \(seed) undo all")
        page.expectInStep("\(name) seed \(seed) undo all")
        for _ in 0..<undone { page.undo.redo() }
        #expect(page.source.utf8.elementsEqual(final.utf8), "\(name) seed \(seed) redo all")
        page.expectInStep("\(name) seed \(seed) redo all")
    }

    private func freshResult(replacing ranges: [NSRange], with text: String, in page: EditingPage) -> String? {
        let fresh = PageModel(source: page.source)
        _ = fresh.activate(at: page.model.cursor)
        guard fresh.blocks == page.model.blocks else { return nil }
        let lengths = fresh.blocks.map(\.text.utf16.count)
        var starts: [Int] = []
        var start = 0
        for length in lengths {
            starts.append(start)
            start += length + 1
        }
        func position(_ location: Int) -> DisplayPosition {
            let block = max(0, (starts.lastIndex { $0 <= location } ?? 0))
            return DisplayPosition(block: block, offset: min(max(0, location - starts[block]), lengths[block]))
        }
        let sets = ranges.sorted { $0.location < $1.location }.map { range in
            fresh.edits(replacing: position(range.location), position(NSMaxRange(range)), with: text)
        }
        let edits = sets.flatMap(\.edits).sorted { $0.range.lowerBound < $1.range.lowerBound }
        guard !zip(edits, edits.dropFirst()).contains(where: { $1.range.lowerBound <= $0.range.lowerBound || $1.range.lowerBound < $0.range.upperBound }) else { return nil }
        _ = fresh.apply(edits, cursor: nil)
        return fresh.source
    }

    private func randomRanges(in length: Int, using random: inout Random) -> [NSRange] {
        guard length > 8 else { return [] }
        let count = Int.random(in: 2...3, using: &random)
        let cuts = (0..<(count * 2)).map { _ in Int.random(in: 0...length, using: &random) }.sorted()
        var ranges: [NSRange] = []
        for index in stride(from: 0, to: cuts.count, by: 2) {
            let range = NSRange(location: cuts[index], length: cuts[index + 1] - cuts[index])
            guard range.length > 0, ranges.last.map({ NSMaxRange($0) < range.location }) ?? true else { continue }
            ranges.append(range)
        }
        return ranges
    }

    private func nativeResult(of text: String, in page: EditingPage) -> String? {
        let selection = page.textView.selectedRange()
        guard !text.contains("\n"), selection.length == 0, let active = page.model.activeIndex else { return nil }
        let block = page.model.blocks[active]
        let range = page.page.range(ofBlock: active)
        guard !block.block.range.isEmpty, block.text.utf16.count == block.source.utf16.count,
            selection.location >= range.location, selection.location <= NSMaxRange(range)
        else { return nil }
        let offset = block.block.range.lowerBound + selection.location - range.location
        guard block.map.source(forDisplay: selection.location - range.location) == selection.location - range.location else { return nil }
        let source = NSMutableString(string: page.source)
        source.insert(text, at: offset)
        return source as String
    }

    private func act(on page: EditingPage, using random: inout Random) -> (name: String, expected: String?) {
        let view = page.textView
        let length = page.storage.length
        let location = Int.random(in: 0...length, using: &random)
        switch Int.random(in: 0..<27, using: &random) {
        case 26:
            view.setSelectedRange(NSRange(location: location, length: 0))
            view.activateAtCaret()
            page.type("```")
            let later = Int.random(in: min(location + 3, page.storage.length)...page.storage.length, using: &random)
            view.setSelectedRange(NSRange(location: later, length: 0))
            view.activateAtCaret()
            return ("fence at \(location), caret at \(later)", nil)
        case 20:
            let end = min(length, location + Int.random(in: 1...40, using: &random))
            let selection = NSRange(location: location, length: end - location)
            let target = Int.random(in: 0...length, using: &random)
            guard selection.length > 0 else { return ("drop skipped", nil) }
            let moves = Bool.random(using: &random)
            view.setSelectedRange(selection)
            let (start, stop) = view.displayPositions(selection)
            let text = page.model.markdown(from: start, to: stop)
            view.drop(text, at: target, moving: moves ? selection : nil)
            return ("drop \(selection) at \(target)\(moves ? " moving" : "")", nil)
        case 21:
            let zooms = [#selector(PageViewController.makeTextBigger(_:)), #selector(PageViewController.makeTextSmaller(_:)), #selector(PageViewController.makeTextStandardSize(_:))]
            let zoom = zooms.randomElement(using: &random)!
            page.open.controller.perform(zoom, with: nil)
            return ("\(zoom)", nil)
        case 22:
            let deletes = [#selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.deleteWordForward(_:))]
            let delete = deletes.randomElement(using: &random)!
            view.doCommand(by: delete)
            return ("\(delete)", nil)
        case 23, 24, 25:
            let wanted = randomRanges(in: length, using: &random)
            guard wanted.count > 1 else { return ("multi-range skipped", nil) }
            view.setSelectedRanges(wanted.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
            let ranges = view.selectedRanges.map(\.rangeValue)
            guard ranges.count > 1 else { return ("multi-range merged", nil) }
            if Bool.random(using: &random) {
                let text = Self.typed.randomElement(using: &random)!
                let expected = freshResult(replacing: [ranges[0]], with: text, in: page)
                page.type(text)
                return ("multi-range \(ranges) type \(text.debugDescription)", expected)
            }
            let expected = freshResult(replacing: ranges, with: "", in: page)
            view.deleteBackward(nil)
            return ("multi-range \(ranges) delete", expected)
        case 0, 1, 2:
            view.setSelectedRange(NSRange(location: location, length: 0))
            view.activateAtCaret()
            return ("click \(location)", nil)
        case 3, 4, 5, 6:
            let text = Self.typed.randomElement(using: &random)!
            let expected = nativeResult(of: text, in: page)
            page.type(text)
            if let expected { #expect(page.source == expected, "native typing of \(text.debugDescription)") }
            return ("type \(text.debugDescription)", nil)
        case 7:
            view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            switch Int.random(in: 0..<3, using: &random) {
            case 0: page.type("é")
            case 1: view.unmarkText()
            default:
                view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                view.unmarkText()
            }
            return ("compose", nil)
        case 8, 9:
            view.deleteBackward(nil)
            return ("delete backward", nil)
        case 10:
            view.deleteForward(nil)
            return ("delete forward", nil)
        case 11:
            view.insertNewline(nil)
            return ("return", nil)
        case 12, 13:
            let end = min(length, location + Int.random(in: 1...60, using: &random))
            view.setSelectedRange(NSRange(location: location, length: end - location))
            let selection = view.selectedRange()
            if selection.length == 0 { view.activateAtCaret() }
            let name = "selection \(location)..<\(end)"
            guard selection.length > 0 else { return (name, nil) }
            switch Int.random(in: 0..<4, using: &random) {
            case 0:
                let text = Self.typed.randomElement(using: &random)!
                let expected = freshResult(replacing: [selection], with: text, in: page)
                page.type(text)
                return (name + " type \(text.debugDescription)", expected)
            case 1:
                let expected = freshResult(replacing: [selection], with: "", in: page)
                view.deleteBackward(nil)
                return (name + " delete", expected)
            case 2:
                let expected = freshResult(replacing: [selection], with: "", in: page)
                view.cut(nil)
                return (name + " cut", expected)
            default:
                view.copy(nil)
                return (name + " copy", nil)
            }
        case 14:
            view.paste(nil)
            return ("paste", nil)
        case 15, 16:
            let count = Int.random(in: 1...3, using: &random)
            for _ in 0..<count where page.undo.canUndo { page.undo.undo() }
            return ("undo \(count)", nil)
        case 17:
            if page.undo.canRedo { page.undo.redo() }
            return ("redo", nil)
        case 18:
            let moves: [Selector] = [
                #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveUp(_:)),
                #selector(NSResponder.moveDown(_:)),
            ]
            let move = moves.randomElement(using: &random)!
            view.doCommand(by: move)
            return ("\(move)", nil)
        default:
            view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            return ("escape", nil)
        }
    }
}
