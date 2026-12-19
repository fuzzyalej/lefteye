import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

struct SpeedFile: Sendable, CustomTestStringConvertible {
    enum Kind: Sendable {
        case fixtures, dense
    }

    let kind: Kind
    let bytes: Int

    static let fixtures100KB = SpeedFile(kind: .fixtures, bytes: 100_000)
    static let fixtures1MB = SpeedFile(kind: .fixtures, bytes: 1_000_000)
    static let fixtures5MB = SpeedFile(kind: .fixtures, bytes: 5_000_000)
    static let dense5MB = SpeedFile(kind: .dense, bytes: 5_000_000)

    var testDescription: String { "\(bytes / 1_000) KB, \(kind == .fixtures ? "fixtures" : "dense")" }

    static func pick(_ files: [SpeedFile]) -> [SpeedFile] {
        guard let names = ProcessInfo.processInfo.environment["LEFTEYE_SPEED_FILES"] else { return files }
        return files.filter { names.split(separator: ",").contains(Substring($0.name)) }
    }

    var name: String { "\(kind)\(bytes / 1_000)K" }

    var isLarge: Bool { bytes > 1_000_000 }

    @MainActor var source: String {
        switch kind {
        case .fixtures: KeystrokeTimingTests.document(bytes: bytes)
        case .dense: Self.dense(bytes: bytes)
        }
    }

    private static func dense(bytes: Int) -> String {
        var text = ""
        text.reserveCapacity(bytes + 100)
        var index = 0
        while text.utf8.count < bytes {
            index += 1
            switch index % 4 {
            case 0: text += "Note \(index) has **bold**, *slanted* and `code` words.\n\n"
            case 1: text += "A [link \(index)](https://example.com/\(index)) and ~~old~~ text.\n\n"
            case 2: text += "Short line \(index) with __strong__ and _soft_ parts.\n\n"
            default: text += "Plain words for paragraph \(index), then `x = \(index)`.\n\n"
            }
        }
        return text
    }
}

@MainActor
final class SpeedPage {
    let model: PageModel
    let controller: PageViewController
    let window: NSWindow

    var view: PageTextView { controller.textView }
    var clip: NSClipView { controller.scrollView.contentView }

    init(data: Data) {
        let text = SourceText(data: data)
        #expect(MarkdownDocument.isText(text))
        model = PageModel(opening: text.text)
        controller = PageViewController(model: model, theme: .plain, baseURL: nil)
        window = PageWindowController.makeWindow(for: controller)
        window.styleMask = [.borderless]
        window.setContentSize(NSSize(width: controller.standardSize.width, height: 900))
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSPoint(x: -40_000, y: -40_000))
        window.orderFrontRegardless()
        window.makeFirstResponder(controller.textView)
        window.displayIfNeeded()
        CATransaction.flush()
    }

    var isOffScreen: Bool { !NSScreen.screens.contains { $0.frame.intersects(window.frame) } }

    var hasLaidOutScreen: Bool {
        guard let layoutManager = view.textLayoutManager, let viewport = layoutManager.textViewportLayoutController.viewportRange else {
            return false
        }
        var count = 0
        layoutManager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            if fragment.state == .layoutAvailable { count += 1 }
            return true
        }
        return count > 0
    }

    func finishLoading() async {
        await view.finishLoading()
        autoreleasepool { window.displayIfNeeded() }
    }

    func close() {
        autoreleasepool {
            window.orderOut(nil)
            window.close()
            controller.close()
            window.contentViewController = nil
        }
    }

    func offset(of text: String) -> Int {
        let source = model.source
        return source.utf16.distance(from: source.startIndex, to: source.range(of: text)!.lowerBound)
    }

    func place(at offset: Int) {
        autoreleasepool {
            view.select(source: offset..<offset)
            view.activateAtCaret()
            view.select(source: offset..<offset)
            view.scrollRangeToVisible(view.selectedRange())
            window.displayIfNeeded()
        }
    }

    func reveal(_ offset: Int) async {
        autoreleasepool {
            view.scrollRangeToVisible(NSRange(location: controller.page.location(ofSource: offset), length: 0))
            window.displayIfNeeded()
        }
        await Task.yield()
    }

    func click(at offset: Int) async {
        autoreleasepool {
            view.select(source: offset..<offset)
            view.activateAtCaret()
            window.displayIfNeeded()
        }
        await Task.yield()
    }

    func type(_ index: Int) async {
        autoreleasepool {
            view.insertText(index % 5 == 4 ? " " : "x", replacementRange: NSRange(location: NSNotFound, length: 0))
            window.displayIfNeeded()
        }
        await Task.yield()
    }

    func keystroke(_ index: Int) -> Double {
        autoreleasepool {
            Speed.time {
                view.insertText(index % 5 == 4 ? " " : "x", replacementRange: NSRange(location: NSNotFound, length: 0))
                window.displayIfNeeded()
            }
        }
    }

    func scroll(to y: CGFloat) {
        autoreleasepool {
            clip.scroll(to: NSPoint(x: 0, y: y))
            controller.scrollView.reflectScrolledClipView(clip)
            window.displayIfNeeded()
        }
    }

    func scrollThrough(from top: CGFloat = 0) async -> [Double] {
        var y = top
        var steps: [Double] = []
        while y < view.frame.height - clip.bounds.height {
            y += clip.bounds.height
            let start = DispatchTime.now().uptimeNanoseconds
            scroll(to: y)
            await Task.yield()
            steps.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        return steps
    }

    var endOffset: Int { model.blocks[model.blocks.count - 3].block.range.lowerBound + 1 }
    var middleOffset: Int { model.blocks[model.blocks.count / 2].block.range.lowerBound + 1 }
}

@MainActor
enum Speed {
    static let runs = 10

    static func time(_ body: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    static func time(_ body: () async -> Void) async -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        await body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    static func median(_ times: [Double]) -> Double {
        let sorted = times.sorted()
        return sorted.count.isMultiple(of: 2) ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2 : sorted[sorted.count / 2]
    }

    static func withPage<T>(_ data: Data, _ body: (SpeedPage) async -> T) async -> T {
        weak var released: PageViewController?
        weak var window: NSWindow?
        let result: T
        do {
            let page = autoreleasepool { SpeedPage(data: data) }
            released = page.controller
            window = page.window
            result = await body(page)
            page.close()
        }
        for _ in 0..<100 where released != nil || window != nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(released == nil, "The page stays in memory after closing")
        #expect(window == nil, "The window stays in memory after closing")
        report(String(format: "SPEED memory: %d MB now, %d MB at most", Footprint.read().current >> 20, Footprint.read().peak >> 20))
        return result
    }

    static func report(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    static func note(_ label: String, _ times: [Double]) {
        let shown = times.map { String(format: "%.1f", $0) }.joined(separator: " ")
        report(String(format: "SPEED %@: median %.2f ms, no budget, worst %.2f ms [%@]", label, median(times), times.max() ?? 0, shown))
    }

    static func check(_ label: String, _ times: [Double], budget: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        let median = median(times)
        let shown = times.count > 40 ? "\(times.count) values" : times.map { String(format: "%.1f", $0) }.joined(separator: " ")
        let line = String(format: "SPEED %@: median %.2f ms, budget %.0f ms, worst %.2f ms [%@]", label, median, budget, times.max() ?? 0, shown)
        report(line)
        #expect(median <= budget, "\(label): median \(median) ms is over the budget of \(budget) ms", sourceLocation: sourceLocation)
    }
}

@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LEFTEYE_SPEED"] == "1", "Speed runs only on request"))
struct SpeedTests {
    @Test(arguments: SpeedFile.pick([.fixtures100KB, .fixtures5MB, .dense5MB])) func firstScreen(file: SpeedFile) async {
        _ = NSApplication.shared
        let data = Data(file.source.utf8)
        var times: [Double] = []
        var loads: [Double] = []
        for run in 0..<Speed.runs {
            let start = DispatchTime.now().uptimeNanoseconds
            await Speed.withPage(data) { page in
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                #expect(page.isOffScreen, "\(page.window.frame)")
                #expect(page.hasLaidOutScreen)
                guard run == 0 else { return }
                await page.finishLoading()
                loads.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                #expect(!page.model.isLoading)
                #expect(page.model.source.utf8.count == data.count)
                #expect(page.controller.page.storage.textStorage?.string == page.model.blocks.map(\.text).joined(separator: "\n"))
            }
        }
        Speed.report(String(format: "SPEED %@, data to whole page shown: %.0f ms", file.testDescription, loads.first ?? 0))
        Speed.check("\(file.testDescription), data to first laid-out screen", times, budget: file.isLarge ? 1_000 : 100)
    }

    @Test(arguments: SpeedFile.pick([.fixtures100KB, .fixtures5MB, .dense5MB])) func keystroke(file: SpeedFile) async {
        _ = NSApplication.shared
        await Speed.withPage(Data(file.source.utf8)) { page in
            await page.finishLoading()
            page.view.undoManagerForEdits = UndoManager()
            page.view.editing.reparseDelay = .seconds(3_600)
            let budget: Double = file.isLarge ? 16 : 8
            let top = page.model.blocks[min(8, page.model.blocks.count - 1)].block.range.lowerBound + 1
            for (name, offset) in [("top", top), ("middle", page.middleOffset), ("end", page.endOffset)] {
                page.place(at: offset)
                let times = (0..<Speed.runs).map(page.keystroke)
                Speed.check("\(file.testDescription), keystroke at the \(name)", times, budget: budget)
            }
        }
    }

    @Test(arguments: SpeedFile.pick([.fixtures5MB, .dense5MB])) func scrollStep(file: SpeedFile) async {
        _ = NSApplication.shared
        await Speed.withPage(Data(file.source.utf8)) { page in
            await page.finishLoading()
            let steps = await page.scrollThrough()
            #expect(steps.count >= Speed.runs)
            Speed.check("\(file.testDescription), one scroll step (\(steps.count) steps)", steps, budget: 8)
        }
    }

    @Test(arguments: SpeedFile.pick([.fixtures5MB, .dense5MB])) func firstKeystrokeAfterScrolling(file: SpeedFile) async {
        _ = NSApplication.shared
        await Speed.withPage(Data(file.source.utf8)) { page in
            await page.finishLoading()
            page.view.undoManagerForEdits = UndoManager()
            page.view.editing.reparseDelay = .seconds(3_600)
            var times: [Double] = []
            var clicks: [Double] = []
            for run in 0..<Speed.runs {
                page.scroll(to: 0)
                await Task.yield()
                _ = await page.scrollThrough()
                let offset = run.isMultiple(of: 2) ? page.endOffset : page.middleOffset
                await page.reveal(offset)
                clicks.append(await Speed.time { await page.click(at: offset) })
                times.append(await Speed.time { await page.type(0) })
            }
            Speed.note("\(file.testDescription), placing the caret after scrolling", clicks)
            Speed.check("\(file.testDescription), first keystroke after scrolling", times, budget: 50)
        }
    }

    @Test(arguments: SpeedFile.pick([.fixtures1MB, .fixtures5MB])) func revert(file: SpeedFile) async {
        _ = NSApplication.shared
        let source = file.source
        let edit: (SpeedPage) async -> Void = { page in
            await page.finishLoading()
            page.view.undoManagerForEdits = UndoManager()
            page.view.editing.reparseDelay = .seconds(3_600)
            page.place(at: page.middleOffset)
            await page.type(0)
        }
        let opened = await Speed.withPage(Data(source.utf8)) { page in
            await edit(page)
            return Footprint.read()
        }
        await Speed.withPage(Data(source.utf8)) { page in
            await edit(page)
            let time = Speed.time {
                autoreleasepool {
                    page.view.replaceSource(with: source)
                    page.window.displayIfNeeded()
                }
            }
            #expect(page.hasLaidOutScreen)
            #expect(page.model.isLoading)
            await page.finishLoading()
            #expect(page.model.source == source)
            #expect(page.controller.page.storage.textStorage?.string == page.model.blocks.map(\.text).joined(separator: "\n"))
            let reverted = Footprint.read()
            Speed.report(
                String(
                    format: "SPEED %@, memory after revert: %d MB, at most %d MB; after a fresh open: %d MB, at most %d MB", file.testDescription,
                    reverted.current >> 20, reverted.peak >> 20, opened.current >> 20, opened.peak >> 20))
            #expect(Double(reverted.current) <= 1.5 * Double(opened.current))
            #expect(Double(reverted.peak) <= 1.5 * Double(opened.peak))
            Speed.check("\(file.testDescription), revert to the first laid-out screen", [time], budget: 1_000)
        }
    }

    @Test(arguments: [8_000, 60_000]) func replaceAll(matches: Int) async {
        _ = NSApplication.shared
        let source = (0..<matches).map { "Paragraph \($0) has a word in it, and the line goes on a little longer.\n\nLine \($0).\n\n" }.joined()
        await Speed.withPage(Data(source.utf8)) { page in
            await page.finishLoading()
            page.view.undoManagerForEdits = UndoManager()
            page.view.editing.reparseDelay = .seconds(3_600)
            let finder = page.view.finder!
            finder.findPasteboard = NSPasteboard.withUniqueName()
            let find = page.model.findText(.display)
            let string = find.texts.joined(separator: String(FindText.separator))
            var ranges: [Range<Int>] = []
            var location = 0
            let units = string as NSString
            while true {
                let found = units.range(of: "word", range: NSRange(location: location, length: units.length - location))
                guard found.location != NSNotFound else { break }
                ranges.append(found.location..<NSMaxRange(found))
                location = NSMaxRange(found)
            }
            #expect(ranges.count == matches)
            let time = Speed.time {
                autoreleasepool {
                    finder.replace(ranges, with: Array(repeating: "words", count: ranges.count))
                    page.window.displayIfNeeded()
                }
            }
            #expect(page.model.source == source.replacingOccurrences(of: "word", with: "words"))
            #expect(page.controller.page.storage.textStorage?.string == page.model.blocks.map(\.text).joined(separator: "\n"))
            let undo = Speed.time {
                autoreleasepool {
                    page.view.undoManagerForEdits?.undo()
                    page.window.displayIfNeeded()
                }
            }
            #expect(page.model.source == source)
            #expect(page.controller.page.storage.textStorage?.string == page.model.blocks.map(\.text).joined(separator: "\n"))
            Speed.note("\(matches) replacements, undo", [undo])
            Speed.check("\(matches) replacements", [time], budget: matches > 10_000 ? 3_000 : 300)
        }
    }

    @Test(arguments: SpeedFile.pick([.fixtures5MB, .dense5MB])) func restyle(file: SpeedFile) async {
        _ = NSApplication.shared
        await Speed.withPage(Data(file.source.utf8)) { page in
            await page.finishLoading()
            page.view.undoManagerForEdits = UndoManager()
            page.view.editing.reparseDelay = .seconds(3_600)
            page.place(at: page.middleOffset)
            let caret = page.view.sourceSelection
            let changes: [(String, (PageViewController) -> Void)] = [
                ("theme", { page in page.theme = Theme.all.first { $0.id != page.theme.id }! }),
                ("bigger text", { $0.makeTextBigger(nil) }),
                ("page width", { $0.options.pageWidth = $0.options.pageWidth == .wide ? .narrow : .wide }),
                ("wrap", { $0.options.wrapsCode.toggle() }),
            ]
            for (name, change) in changes {
                let top = page.topLine
                let time = Speed.time {
                    autoreleasepool {
                        change(page.controller)
                        page.window.displayIfNeeded()
                    }
                }
                let selection = page.view.sourceSelection
                let shown = page.topLine
                let kept = page.isNear(shown, top)
                #expect(selection == caret, "\(name)")
                #expect(kept, "\(name): \(String(describing: shown)) instead of \(String(describing: top))")
                let rest = await Speed.time { await page.view.finishRestyling() }
                autoreleasepool { page.window.displayIfNeeded() }
                let selectionAfter = page.view.sourceSelection
                let shownAfter = page.topLine
                let keptAfter = page.isNear(shownAfter, top)
                let isStyled = !page.controller.page.hasUnstyledBlocks
                #expect(selectionAfter == caret, "\(name)")
                #expect(keptAfter, "\(name), after the rest: \(String(describing: shownAfter)) instead of \(String(describing: top))")
                #expect(isStyled)
                Speed.check("\(file.testDescription), \(name), first screen", [time], budget: 250)
                Speed.note("\(file.testDescription), \(name), the rest in the background", [rest])
            }
            let times = (0..<Speed.runs).map(page.keystroke)
            Speed.check("\(file.testDescription), keystroke after restyling", times, budget: 16)
        }
    }
}

extension SpeedPage {
    private func eachViewportLine(_ body: (Int, CGRect) -> Bool) {
        guard let layoutManager = view.textLayoutManager, let viewport = layoutManager.textViewportLayoutController.viewportRange else { return }
        let contents = controller.page.storage
        layoutManager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            let frame = fragment.layoutFragmentFrame
            let start = contents.offset(from: contents.documentRange.location, to: fragment.rangeInElement.location)
            let lines = fragment.textLineFragments.map { (start + $0.characterRange.location, $0.typographicBounds.offsetBy(dx: 0, dy: frame.minY)) }
            for (offset, bounds) in lines.isEmpty ? [(start, frame)] : lines where !body(offset, bounds) { return false }
            return true
        }
    }

    private var top: CGFloat { clip.bounds.minY - view.textContainerOrigin.y }

    var topLine: Int? {
        var found: Int?
        eachViewportLine { offset, bounds in
            guard bounds.maxY > top else { return true }
            found = offset
            return false
        }
        return found
    }

    func isNear(_ shown: Int?, _ top: Int?) -> Bool {
        guard let shown, let top else { return false }
        return abs(shown - top) <= 300
    }
}

struct LargeBlock: Sendable, CustomTestStringConvertible {
    enum Kind: Sendable {
        case table, code, line
    }

    let kind: Kind

    var testDescription: String {
        switch kind {
        case .table: "5,000-row table"
        case .code: "20,000-line code block"
        case .line: "500 KB line"
        }
    }

    var block: String {
        switch kind {
        case .table:
            "| Name | Value | Note |\n|---|---|---|\n" + (0..<5_000).map { "| Row \($0) | \($0 * 7) | Some **note** for row \($0) |\n" }.joined()
        case .code:
            "```swift\n" + (0..<20_000).map { "let value\($0) = compute(\($0), \"text\") + offset\n" }.joined() + "```\n"
        case .line:
            (0..<6_500).map { "Word \($0) has **bold** and `code` and a [link](https://example.com/\($0)) in it. " }.joined() + "\n"
        }
    }

    var source: String { "# Large block\n\nA paragraph before the block.\n\n" + block + "\nA paragraph after the block.\n" }
}

extension SpeedTests {
    @Test(arguments: [LargeBlock(kind: .table), LargeBlock(kind: .code), LargeBlock(kind: .line)]) func keystrokeInLargeBlock(block: LargeBlock) async {
        _ = NSApplication.shared
        let source = block.source
        let start = DispatchTime.now().uptimeNanoseconds
        await Speed.withPage(Data(source.utf8)) { page in
            Speed.note("\(block.testDescription), data to first laid-out screen", [Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000])
            await page.finishLoading()
            page.view.undoManagerForEdits = UndoManager()
            page.view.editing.reparseDelay = .seconds(3_600)
            let index = page.model.blocks.firstIndex { $0.block.range.count > 100_000 }!
            let range = page.model.blocks[index].block.range
            for (name, offset) in [("start", range.lowerBound + 40), ("middle", range.lowerBound + range.count / 2), ("end", range.upperBound - 20)] {
                let click = Speed.time { page.place(at: offset) }
                #expect(page.view.sourceSelection == offset..<offset)
                Speed.note("\(block.testDescription), placing the caret at the \(name)", [click])
                let times = (0..<Speed.runs).map(page.keystroke)
                Speed.check("\(block.testDescription), keystroke at the \(name)", times, budget: 16)
            }
            let reparse = await Speed.time {
                await page.view.reparseNow()
                autoreleasepool { page.window.displayIfNeeded() }
            }
            Speed.note("\(block.testDescription), reparse after typing", [reparse])
            page.place(at: range.lowerBound + range.count / 2)
            let newLines = (0..<Speed.runs).map { _ in
                autoreleasepool {
                    Speed.time {
                        page.view.insertNewline(nil)
                        page.window.displayIfNeeded()
                    }
                }
            }
            Speed.note("\(block.testDescription), new line in the middle", newLines)
            #expect(page.controller.page.storage.textStorage?.string == page.model.blocks.map(\.text).joined(separator: "\n"))
        }
    }
}
