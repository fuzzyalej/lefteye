import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
final class FindSession {
    let page: EditingPage
    private let saved: [[NSPasteboard.PasteboardType: Data]]
    private let findPasteboard = NSPasteboard.withUniqueName()

    var finder: PageFinder { page.textView.finder! }
    var textFinder: NSTextFinder { finder.textFinder }
    var source: String { page.source }

    init(_ source: String, height: CGFloat = 900, wholeWord: Bool = false, ignoresCase: Bool = true, staged: Bool = false) {
        let pasteboard = NSPasteboard(name: .find)
        saved = (pasteboard.pasteboardItems ?? []).map { item in
            var data: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { data[type] = item.data(forType: type) }
            return data
        }
        pasteboard.clearContents()
        page = EditingPage(source, height: height, staged: staged)
        page.textView.finder?.findPasteboard = findPasteboard
        page.textView.editing.reparseDelay = .seconds(3_600)
        finder.perform(.showFindInterface)
        if wholeWord { choose("Full Word") }
        if !ignoresCase { choose("Ignore Case") }
    }

    private func choose(_ title: String) {
        guard let item = finder.searchField?.searchMenuTemplate?.items.first(where: { $0.title == title }), let action = item.action else {
            Issue.record("No \(title) option")
            return
        }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    private func restoreOptions() {
        choose("Contains")
        if finder.searchField?.searchMenuTemplate?.items.first(where: { $0.title == "Ignore Case" })?.state == .off { choose("Ignore Case") }
    }

    func finish() {
        restoreOptions()
        if textFinder.findBarContainer?.isFindBarVisible == true { finder.perform(.hideFindInterface) }
        page.finish()
        findPasteboard.releaseGlobally()
        let pasteboard = NSPasteboard(name: .find)
        pasteboard.clearContents()
        let items = saved.map { data in
            let item = NSPasteboardItem()
            for (type, value) in data { item.setData(value, forType: type) }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    func spin(_ seconds: Double = 0.2, until condition: () -> Bool = { false }) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func search(_ query: String, replacing: Bool = false) async {
        if textFinder.findBarContainer?.isFindBarVisible != true || replacing {
            finder.perform(replacing ? .showReplaceInterface : .showFindInterface)
        }
        if let field = finder.searchField, (page.open.window.firstResponder as? NSTextView)?.delegate !== field {
            page.open.window.makeFirstResponder(field)
        }
        guard let editor = page.open.window.firstResponder as? NSTextView, editor.delegate === finder.searchField else {
            Issue.record("No search field editor: \(String(describing: page.open.window.firstResponder)) \(String(describing: finder.searchField))")
            return
        }
        let before = textFinder.incrementalMatchRanges
        editor.selectAll(nil)
        editor.insertText(query, replacementRange: NSRange(location: NSNotFound, length: 0))
        await spin(10) { !textFinder.incrementalMatchRanges.isEmpty && textFinder.incrementalMatchRanges != before }
        await spin(0.05)
    }

    func replaceAll(with replacement: String) async {
        await replace(with: replacement, action: .replaceAll)
    }

    func replace(with replacement: String, action: NSTextFinder.Action) async {
        let fields = editableFields(in: textFinder.findBarContainer!.findBarView!)
        #expect(fields.count >= 2)
        if let field = fields.last, page.open.window.makeFirstResponder(field), let editor = page.open.window.firstResponder as? NSTextView {
            editor.selectAll(nil)
            editor.insertText(replacement, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        finder.perform(action)
        await spin(0.1)
    }

    private func editableFields(in view: NSView) -> [NSTextField] {
        let own = (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []
        return own + view.subviews.flatMap(editableFields)
    }

    var selectedSource: String {
        let range = page.textView.sourceSelection
        return String(decoding: Array(source.utf16)[range], as: UTF16.self)
    }

    var selectedText: String {
        (page.storage.string as NSString).substring(with: page.textView.selectedRange())
    }

    var matchCount: Int { textFinder.incrementalMatchRanges.count }
}

@MainActor @Suite(.serialized) struct PageFinderTests {
    @Test func findingAWordInsideATableSelectsTheTableBlock() async {
        let text = "Intro text.\n\n| name | size |\n|---|---|\n| moon | 3 |\n\nAfter."
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("moon")
        #expect(session.matchCount == 1)
        #expect(session.page.model.activeIndex == 1)
        #expect(session.selectedSource == "moon")
        #expect(session.page.textView.sourceSelection.lowerBound == (text as NSString).range(of: "moon").location)
        session.page.expectInStep()
    }

    @Test func findingBoldHighlightsTheDisplayedWord() async {
        let session = FindSession("a **bold** b\n\nnext")
        defer { session.finish() }
        await session.search("bold")
        #expect(session.finder.scope == .display)
        #expect(session.matchCount == 1)
        #expect(session.page.model.activeIndex == nil)
        #expect(session.page.textView.selectedRange() == NSRange(location: 2, length: 4))
        #expect(session.selectedText == "bold")
        let rects = session.finder.rects(forCharacterRange: NSRange(location: 2, length: 4)) ?? []
        #expect(rects.count == 1)
        let rect = rects.first?.rectValue ?? .zero
        let word = session.page.point(at: 3)
        #expect(rect.contains(word))
    }

    @Test func replaceAllIsOneUndoStepAndLeavesOtherLines() async {
        let text = "keep *this*  \n\n- one cat\n- two **x**\n\n> cat *a cat*\n\n| a | b |\n|---|---|\n| cat | d |\n\nlast line"
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("cat", replacing: true)
        #expect(session.matchCount == 4)
        await session.replaceAll(with: "dog")
        #expect(session.source == text.replacingOccurrences(of: "cat", with: "dog"))
        session.page.expectInStep()
        #expect(session.page.undo.canUndo)
        session.page.undo.undo()
        #expect(session.source == text)
        #expect(!session.page.undo.canUndo)
        session.page.undo.redo()
        #expect(session.source == text.replacingOccurrences(of: "cat", with: "dog"))
    }

    @Test func replacingAWordThatIsAWholeElementTypesOverIt() async {
        let session = FindSession("**TODO**\n\n- **TODO** buy milk\n\nx **TODO later** z")
        defer { session.finish() }
        await session.search("TODO", replacing: true)
        #expect(session.matchCount == 3)
        await session.replaceAll(with: "")
        #expect(session.source == "\n\n-  buy milk\n\nx  **later** z")
        #expect(!session.page.model.blocks.contains { $0.block.kind == .rule })
        session.page.expectInStep()
    }

    @Test func overlappingReplacementsAreOneUndoStep() async {
        let text = "x **ab ab** y\n\nkeep **this**"
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("ab", replacing: true)
        #expect(session.matchCount == 2)
        await session.replaceAll(with: "")
        #expect(session.source == "x   y\n\nkeep **this**")
        session.page.expectInStep()
        session.page.undo.undo()
        #expect(session.source == text)
        #expect(!session.page.undo.canUndo)
        session.page.expectInStep("undo")
        session.page.undo.redo()
        #expect(session.source == "x   y\n\nkeep **this**")
        session.page.expectInStep("redo")
    }

    @Test func aSelectionAcrossBlocksIsReplacedWhole() async {
        let text = "alpha beta\n\ngamma delta\n\nend"
        let session = FindSession(text)
        defer { session.finish() }
        let start = (text as NSString).range(of: "beta").location
        session.page.textView.select(source: start..<(start + "beta\n\ngamma".utf16.count))
        session.page.textView.performFindPanelAction(Self.item(tag: NSTextFinder.Action.setSearchString.rawValue))
        await session.spin(0.1)
        await session.search("beta\ngamma", replacing: true)
        #expect(session.matchCount == 1)
        #expect(session.selectedText == "beta\ngamma")
        await session.replaceAll(with: "X")
        #expect(session.source == "alpha X delta\n\nend")
        session.page.expectInStep()
        session.page.undo.undo()
        #expect(session.source == text)
    }

    @Test func aLineBreakPatternJoinsTheBlocks() async {
        let session = FindSession("foo\n\nbar")
        defer { session.finish() }
        await session.search("o\nb", replacing: true)
        #expect(session.matchCount == 1)
        await session.replaceAll(with: "X")
        #expect(session.source == "foXar")
        session.page.expectInStep()
    }

    @Test func searchMarkdownSourceIsEnabledWhileTheFindFieldHasFocus() async {
        let session = FindSession("some **strong** words")
        defer { session.finish() }
        await session.search("strong")
        let window = session.page.open.window
        #expect(window.firstResponder !== session.page.textView)
        let item = NSMenuItem(title: "Search Markdown Source", action: #selector(FindCommands.toggleSearchingMarkdownSource(_:)), keyEquivalent: "")
        let validator = window.firstResponder.flatMap { first in
            sequence(first: first, next: \.nextResponder).first { $0.responds(to: item.action) }
        }
        #expect(validator != nil)
        #expect((validator as? NSMenuItemValidation)?.validateMenuItem(item) == true)
        #expect(item.state == .off)
        _ = (validator as? FindCommands).map { $0.toggleSearchingMarkdownSource(item) }
        #expect(session.finder.searchesSource)
        #expect((validator as? NSMenuItemValidation)?.validateMenuItem(item) == true)
        #expect(item.state == .on)
        session.finder.searchesSource = false
    }

    @Test func theRealReparseAfterReplaceAllKeepsThePageInStep() async {
        let lines = (1...120).map { "Line \($0) has a cat and **a cat**." }
        let text = lines.joined(separator: "\n\n")
        let session = FindSession(text)
        defer { session.finish() }
        session.page.textView.editing.reparseDelay = .milliseconds(50)
        session.page.caret(atSource: text.utf16.count)
        await session.search("cat", replacing: true)
        #expect(session.matchCount == 240)
        await session.replaceAll(with: "dog")
        await session.spin(1) { session.page.textView.editing.reparse == nil && session.page.textView.editing.unparsed == nil }
        await session.spin(0.2)
        #expect(session.source == text.replacingOccurrences(of: "cat", with: "dog"))
        session.page.expectInStep()
        session.page.undo.undo()
        await session.spin(0.3)
        #expect(session.source == text)
        session.page.expectInStep("undo")
    }

    @Test func replaceAllWithAnActiveBlockKeepsTheCursorInStep() async {
        let text = "first has s\n\nsecond has s here\n\nlast s"
        let session = FindSession(text)
        defer { session.finish() }
        session.page.caret(atSource: (text as NSString).range(of: "here").location)
        #expect(session.page.model.activeIndex == 1)
        await session.search("s", replacing: true)
        await session.replaceAll(with: "")
        #expect(session.source == text.replacingOccurrences(of: "s", with: ""))
        session.page.expectInStep()
    }

    private static func item(tag: Int) -> NSMenuItem {
        let item = NSMenuItem()
        item.tag = tag
        return item
    }

    @Test func findingMarkdownSymbolsSearchesTheSourceAndActivatesTheBlock() async {
        let text = "intro words\n\nsome **strong** words"
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("**")
        #expect(session.finder.scope == .source)
        #expect(session.matchCount == 2)
        #expect(session.page.model.activeIndex == 1)
        #expect(session.page.textView.sourceSelection == 18..<20)
        #expect(session.selectedSource == "**")
        await session.search("words")
        #expect(session.finder.scope == .display)
        #expect(session.matchCount == 2)
    }

    @Test func switchingToTheSourceActivatesOnlyTheMatchBlock() async {
        let text = "intro words and more words\n\na [link](target-url) here\n\nlast words"
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("words")
        #expect(session.page.model.activeIndex == nil)
        var activations: [Int?] = []
        session.page.textView.editing.onModelChange = { change in
            if case .activation(let offset) = change { activations.append(offset) }
        }
        await session.search("target")
        #expect(session.finder.scope == .source)
        #expect(activations == [(text as NSString).range(of: "target").location])
        #expect(session.selectedSource == "target")
    }

    @Test func bracketsAndParenthesesAreFoundLiterally() async {
        let session = FindSession("see [the docs](a(b).md) now")
        defer { session.finish() }
        for query in ["](", "(b)", "[", "a(b"] {
            await session.search(query)
            #expect(session.matchCount == 1, "\(query)")
            #expect(session.selectedSource == query, "\(query) \(session.page.textView.sourceSelection)")
        }
    }

    @Test func theSearchMarkdownSourceOptionSearchesTheSource() async {
        let session = FindSession("a **bold** b\n\nbold again")
        defer { session.finish() }
        session.finder.searchesSource = true
        await session.search("bold")
        #expect(session.finder.scope == .source)
        #expect(session.matchCount == 2)
        #expect(session.page.model.activeIndex == 0)
        #expect(session.page.textView.sourceSelection == 4..<8)
        session.finder.searchesSource = false
        await session.spin(0.3)
        #expect(session.finder.scope == .display)
    }

    @Test func frontMatterAndAltTextMatchesActivateTheirBlocks() async {
        let text = "---\ntitle: Lunar notes\n---\n\nText.\n\n![a lunar crater](crater.png)\n\nEnd."
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("lunar")
        #expect(session.matchCount == 2)
        #expect(session.page.model.activeIndex == 0)
        #expect(session.selectedSource == "Lunar")
        session.finder.perform(.nextMatch)
        await session.spin(0.1)
        #expect(session.page.model.blocks[2].isActive)
        #expect(session.selectedSource == "lunar")
        #expect(session.page.textView.sourceSelection.lowerBound == (text as NSString).range(of: "lunar crater").location)
        session.page.expectInStep()
    }

    @Test func replaceChangesOnlyTheCurrentMatch() async {
        let text = "one **big cat**\n\n| cat |\n|---|\n| x |\n\nlast cat"
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("cat", replacing: true)
        #expect(session.matchCount == 3)
        await session.replace(with: "dog", action: .replace)
        #expect(session.source == "one **big dog**\n\n| cat |\n|---|\n| x |\n\nlast cat")
        session.finder.perform(.nextMatch)
        await session.spin(0.1)
        #expect(session.page.model.activeIndex == 1)
        await session.replace(with: "dog", action: .replace)
        #expect(session.source == "one **big dog**\n\n| dog |\n|---|\n| x |\n\nlast cat")
        session.page.undo.undo()
        session.page.undo.undo()
        #expect(session.source == text)
    }

    @Test func replacingInsideBoldKeepsTheSymbols() async {
        let session = FindSession("a **bold one** b and [bold one](bold.md)")
        defer { session.finish() }
        await session.search("bold", replacing: true)
        #expect(session.matchCount == 2)
        await session.replaceAll(with: "big")
        #expect(session.source == "a **big one** b and [big one](bold.md)")
    }

    private static let elements = "a **bold** b\n\nsee [link](url)\n\nc `x` d\n\ne ***both*** f\n\ng ~~gone~~ h\n\ni *em* j"
    private static let elementCases = [
        ("bold", "big", "**big**"), ("link", "page", "[page](url)"), ("x", "y", "`y`"), ("both", "it", "***it***"),
        ("gone", "back", "~~back~~"), ("em", "it", "*it*"),
    ]

    @Test(arguments: [NSTextFinder.Action.replace, .replaceAll])
    func replacingTheWholeTextOfAnElementKeepsIt(action: NSTextFinder.Action) async {
        let text = Self.elements
        let session = FindSession(text)
        defer { session.finish() }
        for (query, replacement, kept) in Self.elementCases {
            await session.search(query, replacing: true)
            #expect(session.matchCount == 1, "\(query)")
            await session.replace(with: replacement, action: action)
            let original = kept.replacingOccurrences(of: replacement, with: query)
            #expect(session.source == text.replacingOccurrences(of: original, with: kept), "\(query)")
            session.page.expectInStep(query)
            session.page.undo.undo()
            #expect(session.source.utf8.elementsEqual(text.utf8), "\(query)")
            session.page.expectInStep("undo \(query)")
        }
    }

    @Test func replacingTheWholeTextOfElementsWithNothingRemovesThem() async {
        let session = FindSession("a **bold** b and [bold](bold.md) and *x **bold** y*")
        defer { session.finish() }
        await session.search("bold", replacing: true)
        #expect(session.matchCount == 3)
        await session.replaceAll(with: "")
        #expect(session.source == "a  b and  and *x  y*")
        session.page.undo.undo()
        #expect(session.source == "a **bold** b and [bold](bold.md) and *x **bold** y*")
    }

    @Test func replaceAllKeepsEveryElementAroundItsMatch() async {
        let text = "a **bold** b and [bold](bold.md) and *x **bold** y* and bold"
        let session = FindSession(text)
        defer { session.finish() }
        await session.search("bold", replacing: true)
        #expect(session.matchCount == 4)
        await session.replaceAll(with: "big")
        #expect(session.source == "a **big** b and [big](bold.md) and *x **big** y* and big")
        session.page.expectInStep()
        session.page.undo.undo()
        #expect(session.source.utf8.elementsEqual(text.utf8))
        #expect(!session.page.undo.canUndo)
    }

    @Test func ignoreCaseIsOnByDefault() async {
        let session = FindSession("A Bold word")
        defer { session.finish() }
        await session.search("bOLD")
        #expect(session.matchCount == 1)
        #expect(session.selectedText == "Bold")
    }

    @Test func theFindBarsOptionsApply() async {
        let whole = FindSession("cat concat Cat", wholeWord: true, ignoresCase: false)
        await whole.search("cat")
        #expect(whole.matchCount == 1)
        #expect(whole.page.textView.selectedRange() == NSRange(location: 0, length: 3))
        whole.finish()
    }

    @Test func rightToLeftEmojiAndCombiningMarksAreSelectedWhole() async {
        let text = "שלום **עולם טוב** 😀 x\n\nمرحبا *بالعالم*\n\n**cafe\u{301} au lait** 👩‍👩‍👧 done"
        let session = FindSession(text)
        defer { session.finish() }
        for query in ["עולם", "بالعالم", "😀", "cafe\u{301}", "👩‍👩‍👧"] {
            await session.search(query)
            #expect(session.matchCount == 1, "\(query)")
            #expect(session.selectedText == query, "\(query)")
        }
        await session.search("עולם", replacing: true)
        await session.replaceAll(with: "ארץ")
        await session.search("cafe\u{301}", replacing: true)
        await session.replaceAll(with: "tea")
        #expect(session.source == text.replacingOccurrences(of: "עולם", with: "ארץ").replacingOccurrences(of: "cafe\u{301}", with: "tea"))
    }

    @Test func aMatchFarBelowIsScrolledIntoView() async {
        let filler = (1...200).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let session = FindSession(filler + "\n\n| key | value |\n|---|---|\n| needle | 1 |\n\nThe end.", height: 400)
        defer { session.finish() }
        await session.search("needle")
        let textView = session.page.textView
        let rects = textView.rects(ofStorage: textView.selectedRange())
        #expect(!rects.isEmpty)
        #expect(rects.allSatisfy { textView.visibleRect.contains($0) })
        #expect(session.selectedSource == "needle")
    }

    @Test func aVisibleMatchDoesNotMoveThePage() async {
        let filler = (1...60).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let session = FindSession(filler, height: 400)
        defer { session.finish() }
        let clip = session.page.open.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: 600))
        session.page.open.scrollView.reflectScrolledClipView(clip)
        session.page.open.settleViewport()
        let visible = session.page.textView.visibleRect
        let target = (1...60).first { number in
            let range = (session.page.storage.string as NSString).range(of: "Paragraph \(number) ")
            let rects = session.page.textView.rects(ofStorage: range)
            return !rects.isEmpty && rects.allSatisfy { visible.contains($0) }
        }
        guard let target else {
            Issue.record("No visible paragraph")
            return }
        await session.search("Paragraph \(target) ")
        #expect(clip.bounds.minY == 600)
    }

    @Test func activatingATableKeepsItsTopInPlace() async {
        let filler = (1...30).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let rows = (1...12).map { "| row \($0) | value |" }.joined(separator: "\n")
        let session = FindSession(filler + "\n\n| key | value |\n|---|---|\n" + rows + "\n\nAfter.", height: 500)
        defer { session.finish() }
        let tableStart = session.page.storage.string.utf16.count - "\nAfter.".utf16.count - 1
        let textView = session.page.textView
        textView.scrollRangeToVisible(NSRange(location: tableStart, length: 1))
        session.page.open.settleViewport()
        let top = textView.blockTop(atLocation: tableStart)
        await session.search("row 7 ")
        #expect(session.page.model.activeIndex == 30)
        let now = textView.blockTop(atLocation: session.page.page.range(ofBlock: 30).location)
        if let top, let now { #expect(abs(now - top) < 1) } else { Issue.record("No block top") }
    }

    @Test func editsWhileTheBarIsOpenAreSearched() async {
        let session = FindSession("alpha\n\nbeta")
        defer { session.finish() }
        await session.search("gamma")
        #expect(session.matchCount == 0)
        session.page.caret(atSource: 11)
        session.page.type(" gamma")
        await session.search("gamm")
        await session.search("gamma")
        #expect(session.matchCount == 1)
        #expect(session.selectedSource == "gamma")
    }

    @Test func findNextAndPreviousWalkTheMatches() async {
        let session = FindSession("one cat\n\n| cat |\n|---|\n| x |\n\nlast *cat*")
        defer { session.finish() }
        await session.search("cat")
        #expect(session.matchCount == 3)
        var starts: [Int] = [session.page.textView.sourceSelection.lowerBound]
        for _ in 0..<2 {
            session.finder.perform(.nextMatch)
            await session.spin(0.1)
            starts.append(session.page.textView.sourceSelection.lowerBound)
        }
        #expect(starts == [4, 11, 36])
        session.finder.perform(.previousMatch)
        await session.spin(0.1)
        #expect(session.page.textView.sourceSelection.lowerBound == 11)
    }

    @Test(arguments: [Fixture.searchMove] + Fixture.core.filter { $0.lastPathComponent != "ATTRIBUTION.md" }.map(Fixture.read))
    func replaceAllMatchesReplacingTheSource(text: String) async {
        let find = PageModel(source: text).findText(.display).string
        let word = ["search", "index", "table", "list", "item", "Markdown", "the"].first { word in
            count(word, in: text) > 1 && count(word, in: text) == count(word, in: find)
        }
        guard let word else {
            Issue.record("No plain word")
            return
        }
        let session = FindSession(text, wholeWord: true, ignoresCase: false)
        defer { session.finish() }
        await session.search(word, replacing: true)
        #expect(session.matchCount == count(word, in: text))
        await session.replaceAll(with: "Zqx")
        #expect(session.source == replacingWord(word, with: "Zqx", in: text))
        session.page.expectInStep("replace all")
        session.page.undo.undo()
        #expect(session.source == text)
        session.page.expectInStep("undo")
        session.page.undo.redo()
        #expect(session.source == replacingWord(word, with: "Zqx", in: text))
        session.page.expectInStep("redo")
    }

    private func wordPattern(_ word: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_])\(word)(?![\\p{L}\\p{N}_])")
    }

    private func count(_ word: String, in text: String) -> Int {
        wordPattern(word).numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private func replacingWord(_ word: String, with replacement: String, in text: String) -> String {
        wordPattern(word).stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: replacement)
    }
}
