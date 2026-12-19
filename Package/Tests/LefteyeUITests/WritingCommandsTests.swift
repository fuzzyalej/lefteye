import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
struct WritingKeysTests {
    @Test func returnContinuesAListAndTypingFillsTheNewItem() {
        let page = EditingPage("- a\n\nnext")
        defer { page.finish() }
        page.caret(atSource: 3)
        page.textView.insertNewline(nil)
        #expect(page.source == "- a\n- \n\nnext")
        #expect(page.textView.sourceSelection == 6..<6)
        page.expectInStep("after Return")
        page.type("b")
        #expect(page.source == "- a\n- b\n\nnext")
        page.expectInStep("after typing")
        page.undo.undo()
        page.undo.undo()
        #expect(page.source == "- a\n\nnext")
        #expect(page.textView.sourceSelection == 3..<3)
    }

    @Test(arguments: [
        ("- a\n- ", 6, "- a\n\n", 5),
        ("> a\n> ", 6, "> a\n\n", 5),
        ("a", 1, "a\n\n", 3),
        ("```\na\n```", 5, "```\na\n\n```", 6),
    ])
    func returnFollowsTheBlock(source: String, caret: Int, expected: String, after: Int) {
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: caret)
        page.textView.insertNewline(nil)
        #expect(page.source == expected)
        #expect(page.textView.sourceSelection == after..<after)
        page.expectInStep()
        page.type("x")
        page.expectInStep("after typing")
        page.undo.undo()
        page.undo.undo()
        #expect(page.source == source)
    }

    @Test func shiftReturnInsertsAHardLineBreak() {
        let page = EditingPage("ab")
        defer { page.finish() }
        let view = page.textView
        #expect(view.command(for: #selector(NSResponder.insertNewline(_:)), modifierFlags: .shift) == #selector(NSResponder.insertLineBreak(_:)))
        #expect(view.command(for: #selector(NSResponder.insertNewline(_:)), modifierFlags: [.shift, .capsLock]) == #selector(NSResponder.insertLineBreak(_:)))
        #expect(view.command(for: #selector(NSResponder.insertNewline(_:)), modifierFlags: [.shift, .option]) == #selector(NSResponder.insertNewline(_:)))
        #expect(view.command(for: #selector(NSResponder.insertNewline(_:)), modifierFlags: []) == #selector(NSResponder.insertNewline(_:)))
        #expect(view.command(for: #selector(NSResponder.insertTab(_:)), modifierFlags: .shift) == #selector(NSResponder.insertBacktab(_:)))
        page.caret(atSource: 1)
        view.insertLineBreak(nil)
        #expect(page.source == "a\\\nb")
        #expect(view.sourceSelection == 3..<3)
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == "ab")
    }

    @Test(arguments: [
        ("- a\n- b", 7, "- a\n  - b", 9),
        ("- שלום\n- עולם", 13, "- שלום\n  - עולם", 15),
        ("> 1. a\n> 2. b", 13, "> 1. a\n>    2. b", 16),
    ])
    func tabAndShiftTabIndentAndOutdentTheItem(source: String, caret: Int, indented: String, after: Int) {
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: caret)
        page.textView.insertTab(nil)
        #expect(page.source == indented)
        #expect(page.textView.sourceSelection == after..<after)
        page.expectInStep("indented")
        page.textView.insertBacktab(nil)
        #expect(page.source == source)
        #expect(page.textView.sourceSelection == caret..<caret)
        page.expectInStep("outdented")
        page.undo.undo()
        #expect(page.source == indented)
        page.undo.undo()
        #expect(page.source == source)
    }

    @Test func tabOnTheFirstItemDoesNothingAndTabInCodeTypesATab() {
        let page = EditingPage("- a\n\n```\nx\n```")
        defer { page.finish() }
        page.caret(atSource: 3)
        page.textView.insertTab(nil)
        page.textView.insertBacktab(nil)
        #expect(page.source == "- a\n\n```\nx\n```")
        page.caret(atSource: 10)
        page.textView.insertTab(nil)
        #expect(page.source == "- a\n\n```\nx\t\n```")
        page.expectInStep()
    }

    @Test func tabWhileReadingActivatesTheBlock() {
        let page = EditingPage("- a\n- b")
        defer { page.finish() }
        page.textView.select(source: 7..<7)
        page.textView.insertTab(nil)
        #expect(page.source == "- a\n- b")
        #expect(page.model.activeIndex == 1)
    }

    @Test(arguments: [
        ("# Title\n\nbody", 2, "Title\n\nbody", 0),
        ("- a\n- b", 6, "- a\n\nb", 5),
        ("- a\n- \n\nnext", 6, "- a\n\nnext", 3),
        ("1. [ ] a", 7, "a", 0),
    ])
    func backspaceAtTheStartOfTheTextRemovesTheMarker(source: String, caret: Int, expected: String, after: Int) {
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: caret)
        page.textView.deleteBackward(nil)
        #expect(page.source == expected)
        #expect(page.textView.sourceSelection == after..<after)
        #expect(page.model.activeIndex != nil)
        page.expectInStep()
        page.undo.undo()
        #expect(page.source == source)
        #expect(page.textView.sourceSelection == caret..<caret)
    }

    @Test func backspaceElsewhereDeletesACharacter() {
        let page = EditingPage("# Title")
        defer { page.finish() }
        page.caret(atSource: 3)
        page.textView.deleteBackward(nil)
        #expect(page.source == "# itle")
    }
}

@MainActor
struct FormatCommandsTests {
    @Test func boldItalicAndLinkWorkOnTheSelection() {
        let page = EditingPage("hello world")
        defer { page.finish() }
        let view = page.textView
        view.select(source: 0..<5)
        view.toggleBold(nil)
        #expect(page.source == "**hello** world")
        #expect(view.sourceSelection == 2..<7)
        page.expectInStep("bold")
        view.toggleBold(nil)
        #expect(page.source == "hello world")
        #expect(view.sourceSelection == 0..<5)
        view.toggleItalic(nil)
        #expect(page.source == "*hello* world")
        page.expectInStep("italic")
        page.undo.undo()
        page.undo.undo()
        page.undo.undo()
        #expect(page.source == "hello world")
        #expect(view.sourceSelection == 0..<5)
        page.caret(atSource: 8)
        view.insertLink(nil)
        #expect(page.source == "hello [world]()")
        #expect(view.sourceSelection == 14..<14)
        page.type("u")
        #expect(page.source == "hello [world](u)")
        page.expectInStep("link")
    }

    @Test(arguments: [
        "# Title\n- item one",
        "## Heading\n- one\n1. two",
        "# Title\n- item one\n- [ ] task two\n\n| a | b |\n|---|---|\n| c | d |\n\nplain text\n## Second #",
    ])
    func boldAndItalicTwiceOnSeveralLinesRestoreTheSource(source: String) {
        let page = EditingPage(source)
        defer { page.finish() }
        let view = page.textView
        let commands: [(String, () -> Void)] = [("bold", { view.toggleBold(nil) }), ("italic", { view.toggleItalic(nil) })]
        for (name, command) in commands {
            var formatted: String?
            for round in 1...3 {
                if round == 2 { view.selectAll(nil) }
                if round == 1 { view.select(source: 0..<source.utf16.count) }
                command()
                #expect(page.source != source, "\(name) on \(round)")
                #expect(!page.source.contains("***"), "\(name) on \(round)")
                if let formatted { #expect(page.source == formatted, "\(name) on \(round)") }
                formatted = page.source
                page.expectInStep("\(name) on \(round)")
                if round == 3 { view.selectAll(nil) }
                command()
                #expect(page.source == source, "\(name) off \(round)")
                page.expectInStep("\(name) off \(round)")
            }
        }
    }

    @Test func selectAllFormatsOnlyTextAndUndoRestoresTheBytes() {
        let source = "---\ntitle: x\n---\n\n# Title\n\n```\n- ```\nlet x\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n***\n\n- item"
        let page = EditingPage(source)
        defer { page.finish() }
        let view = page.textView
        let commands: [(String, () -> Void, String)] = [
            ("bold", { view.toggleBold(nil) }, "**"),
            ("italic", { view.toggleItalic(nil) }, "*"),
        ]
        for (name, command, marker) in commands {
            view.selectAll(nil)
            command()
            let text = { (text: String) in marker + text + marker }
            let expected = "---\ntitle: x\n---\n\n# \(text("Title"))\n\n```\n- ```\nlet x\n```\n\n"
                + "| \(text("a")) | \(text("b")) |\n|---|---|\n| \(text("1")) | \(text("2")) |\n\n***\n\n- \(text("item"))"
            #expect(page.source == expected, "\(name)")
            page.expectInStep(name)
            page.undo.undo()
            #expect(page.source == source, "\(name)")
        }
        view.selectAll(nil)
        view.insertLink(nil)
        #expect(page.source.contains("[Title]()") && page.source.contains("```\n- ```\nlet x\n```"))
        page.undo.undo()
        #expect(page.source == source)
    }

    @Test func formatCommandsDoNothingInCode() {
        let source = "```\nlet value\n```"
        let page = EditingPage(source)
        defer { page.finish() }
        page.caret(atSource: 8)
        page.textView.toggleBold(nil)
        page.textView.toggleItalic(nil)
        page.textView.insertLink(nil)
        #expect(page.source == source)
    }

    @Test func theEditorNeverCorrectsOrReplacesText() {
        let page = EditingPage("a")
        defer { page.finish() }
        let view = page.textView
        view.isAutomaticSpellingCorrectionEnabled = true
        view.isAutomaticTextReplacementEnabled = true
        view.enabledTextCheckingTypes = NSTextCheckingAllTypes
        let changing = NSTextCheckingResult.CheckingType.correction.rawValue | NSTextCheckingResult.CheckingType.replacement.rawValue
        #expect(!view.isAutomaticSpellingCorrectionEnabled)
        #expect(!view.isAutomaticTextReplacementEnabled)
        #expect(view.enabledTextCheckingTypes & changing == 0)
        var options = PageOptions()
        options.checksSpelling = true
        view.useEditing(options)
        #expect(view.isContinuousSpellCheckingEnabled)
        options.checksSpelling = false
        view.useEditing(options)
        #expect(!view.isContinuousSpellCheckingEnabled)
        #expect(!view.isAutomaticSpellingCorrectionEnabled)
    }

    @Test func withNothingSelectedTheMarkersSurroundTheCaret() {
        let page = EditingPage("f()")
        defer { page.finish() }
        page.caret(atSource: 2)
        page.textView.toggleBold(nil)
        #expect(page.source == "f(****)")
        #expect(page.textView.sourceSelection == 4..<4)
        page.type("b")
        #expect(page.source == "f(**b**)")
        page.expectInStep()
    }

    @Test func theFormatMenuReachesThePage() throws {
        let menu = WritingMenu.make()
        #expect(menu.title == "Format")
        let items = menu.items.filter { !$0.isSeparatorItem }
        #expect(items.map(\.title) == ["Bold", "Italic", "Link", "Toggle Checkbox"])
        #expect(items.map(\.keyEquivalent) == ["b", "i", "k", "l"])
        #expect(items.allSatisfy { $0.keyEquivalentModifierMask == .command })
        let page = EditingPage("- [ ] hello")
        defer { page.finish() }
        page.caret(atSource: 8)
        for item in items { #expect(item.action.map(page.textView.responds(to:)) == true) }
        #expect(page.textView.tryToPerform(try #require(items[3].action), with: items[3]))
        #expect(page.source == "- [x] hello")
        #expect(page.textView.tryToPerform(try #require(items[0].action), with: items[0]))
        #expect(page.source == "- [x] **hello**")
    }
}

@MainActor
struct CheckboxClickTests {
    @Test(arguments: [(0, "- [ ] task\n- [x] done\n\npara"), (3, "- [ ] task\n- [x] done\n\npara"), (4, "- [ ] task\n- [x] done\n\npara"), (0, "- [ ] משימה\n- [x] בוצע\n\nפסקה")])
    func clickingACheckboxTogglesItWithoutActivating(themeIndex: Int, source: String) throws {
        let page = EditingPage(source, theme: Theme.all[themeIndex])
        defer { page.finish() }
        page.textView.trackMouse = { _ in Issue.record("The click reached the text view") }
        let first = try #require(checkboxPoint(in: page, block: 0))
        page.textView.mouseDown(with: page.mouseEvent(at: first))
        #expect(page.source == source.replacingOccurrences(of: "- [ ]", with: "- [x]"))
        #expect(page.model.activeIndex == nil)
        page.expectInStep()
        let second = try #require(checkboxPoint(in: page, block: 1))
        page.textView.mouseDown(with: page.mouseEvent(at: second))
        #expect(page.source == source.replacingOccurrences(of: "- [ ]", with: "- [x]").replacingOccurrences(of: "- [x] d", with: "- [ ] d")
            .replacingOccurrences(of: "- [x] ב", with: "- [ ] ב"))
        page.undo.undo()
        #expect(page.model.activeIndex == nil)
        page.undo.undo()
        #expect(page.source == source)
        #expect(page.model.activeIndex == nil)
        page.expectInStep("after undo")
    }

    @Test func clickingBesideTheCheckboxEdits() throws {
        let page = EditingPage("- [ ] task")
        defer { page.finish() }
        var reached = false
        page.textView.trackMouse = { _ in reached = true }
        let box = try #require(checkboxPoint(in: page, block: 0))
        page.textView.mouseDown(with: page.mouseEvent(at: CGPoint(x: box.x + Theme.Checkbox.smallestHitSide, y: box.y)))
        #expect(reached)
        #expect(page.source == "- [ ] task")
    }

    @Test func clickingACheckboxKeepsAnotherBlockActive() throws {
        let page = EditingPage("para\n\n- [ ] task")
        defer { page.finish() }
        page.caret(atSource: 2)
        page.textView.trackMouse = { _ in Issue.record("The click reached the text view") }
        let point = try #require(checkboxPoint(in: page, block: 1))
        page.textView.mouseDown(with: page.mouseEvent(at: point))
        #expect(page.source == "para\n\n- [x] task")
        #expect(page.model.activeIndex == 0)
        #expect(page.textView.sourceSelection == 2..<2)
        page.expectInStep()
    }

    private func checkboxPoint(in page: EditingPage, block: Int) -> CGPoint? {
        let fragments = page.open.fragments
        let wanted = page.page.range(ofBlock: block).location
        guard let fragment = fragments.first(where: { page.open.location(of: $0) == wanted }),
            let checkbox = fragment.decoration?.foreground.compactMap({ $0 as? any CheckboxOrnament }).first,
            let container = page.textView.textContainer
        else { return nil }
        let padding = container.lineFragmentPadding
        let frame = checkbox.frame(columnWidth: container.size.width - 2 * padding)
        let origin = page.textView.textContainerOrigin
        return CGPoint(x: origin.x + padding + frame.midX, y: origin.y + fragment.layoutFragmentFrame.minY + frame.midY)
    }
}

@MainActor
struct LinkOpeningTests {
    @Test func commandClickOpensOnlyAllowedLinks() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.write("other.md", "# Other")
        let page = EditingPage("[web](https://example.com/a) [doc](other.md) [js](javascript:alert(1)) [mail](mailto:a@b.c)")
        defer { page.finish() }
        var web: [URL] = []
        var documents: [URL] = []
        page.textView.openURL = { web.append($0) }
        page.textView.openDocument = { documents.append($0) }
        page.textView.baseURL = folder.url
        page.textView.trackMouse = { _ in Issue.record("The click reached the text view") }
        for text in ["web", "doc", "js", "mail"] {
            let point = page.point(at: page.location(of: text))
            page.textView.mouseDown(with: page.mouseEvent(at: point, modifierFlags: .command))
        }
        #expect(web == [URL(string: "https://example.com/a")!, URL(string: "mailto:a@b.c")!])
        #expect(documents == [folder.url.appendingPathComponent("other.md").standardizedFileURL.resolvingSymlinksInPath()])
        #expect(page.model.activeIndex == nil)
    }

    @Test func linksAreSortedByWhatTheyOpen() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.write("notes/other.md", "# Other")
        try folder.write("notes/a b.md", "# Spaces")
        try folder.write("notes.txt", "text")
        try folder.write("picture.png", "not really a picture")
        try folder.write("page.webloc", "<plist/>")
        try folder.write("installer.pkg", "x")
        try folder.write("run", "\u{7F}ELF")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.appendingPathComponent("run").path)
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("Tool.app/Contents"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("link.md"), withDestinationURL: folder.url.appendingPathComponent("Tool.app"))
        for name in [
            "disc.iso", "disc.dmg", "flow.shortcut", "flow.wflow", "profile.mobileconfig", "profile.configprofile", "start.jnlp",
            "shell.terminal", "site.url", "unknown.zzqx", "song.mp3", "paper.pdf", "bundle.zip", "launch.command", "lib.dylib",
        ] {
            try folder.write(name, "x")
        }
        try folder.write("marked.png", "x")
        try folder.write("script.sh", "echo")
        for name in ["marked.png", "script.sh"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.appendingPathComponent(name).path)
        }
        let links = [
            ("picture-link", "picture.png"), ("text-link", "notes.txt"), ("pkg-link.pdf", "installer.pkg"), ("run-link.md", "run"),
            ("folder-link.pdf", "notes"), ("chain.pdf", "pkg-link.pdf"),
        ]
        for (name, target) in links {
            try FileManager.default.createSymbolicLink(
                at: folder.url.appendingPathComponent(name), withDestinationURL: folder.url.appendingPathComponent(target))
        }
        let base = folder.url
        let resolved = { (path: String) in base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath() }
        let cases: [(String, LinkTarget)] = [
            ("https://example.com/a?b=1#c", .web(URL(string: "https://example.com/a?b=1#c")!)),
            ("HTTP://example.com", .web(URL(string: "HTTP://example.com")!)),
            ("mailto:a@b.c", .web(URL(string: "mailto:a@b.c")!)),
            ("https:nothing", .none),
            ("javascript:alert(1)", .none),
            ("ftp://example.com/file", .none),
            ("vscode://file/x", .none),
            ("#heading", .none),
            ("notes/other.md", .document(resolved("notes/other.md"))),
            ("notes/a%20b.md#top", .document(resolved("notes/a b.md"))),
            ("./notes/../notes.txt", .document(resolved("notes.txt"))),
            (resolved("notes/other.md").path, .document(resolved("notes/other.md"))),
            (resolved("notes/other.md").absoluteString, .document(resolved("notes/other.md"))),
            ("picture.png", .file(resolved("picture.png"))),
            ("notes", .none),
            ("paper.pdf", .file(resolved("paper.pdf"))),
            ("song.mp3", .file(resolved("song.mp3"))),
            ("bundle.zip", .file(resolved("bundle.zip"))),
            ("picture-link", .file(resolved("picture.png"))),
            ("text-link", .document(resolved("notes.txt"))),
            ("script.sh", .document(resolved("script.sh"))),
            ("launch.command", .document(resolved("launch.command"))),
            ("marked.png", .none),
            ("pkg-link.pdf", .none),
            ("chain.pdf", .none),
            ("run-link.md", .none),
            ("folder-link.pdf", .none),
            ("disc.iso", .none),
            ("disc.dmg", .none),
            ("flow.shortcut", .none),
            ("flow.wflow", .none),
            ("profile.mobileconfig", .none),
            ("profile.configprofile", .none),
            ("start.jnlp", .none),
            ("shell.terminal", .none),
            ("site.url", .none),
            ("unknown.zzqx", .none),
            ("lib.dylib", .none),
            ("https://user:pass@example.com/", .none),
            ("https://example.com@evil.example/", .none),
            ("file://evil.example" + resolved("notes.txt").path, .none),
            ("file://localhost" + resolved("notes.txt").path, .document(resolved("notes.txt"))),
            ("missing.md", .none),
            ("page.webloc", .none),
            ("installer.pkg", .none),
            ("run", .none),
            ("Tool.app", .none),
            (resolved("Tool.app").absoluteString, .none),
            ("link.md", .none),
        ]
        for (destination, expected) in cases {
            #expect(LinkTarget(destination, relativeTo: base) == expected, "\(destination)")
        }
        #expect(LinkTarget("notes/other.md", relativeTo: nil) == .none)
    }
}

@MainActor
struct WritingCommandsInTheViewTests {
    typealias Action = (name: String, run: @MainActor (PageTextView) -> Void, command: EditCommandsTestCommand)

    @Test(arguments: ["search-move", "nested-lists", "agent-plan"])
    func everyCommandIsOneUndoStepAndKeepsThePageInStep(name: String) throws {
        let source = name == "search-move" ? Fixture.searchMove : Fixture.read(try #require(Fixture.core.first { $0.lastPathComponent == "\(name).md" }))
        let page = EditingPage(source)
        defer { page.finish() }
        let view = page.textView
        var boundaries = [0]
        for character in source { boundaries.append(boundaries[boundaries.count - 1] + character.utf16.count) }
        var random = SeededRandom(seed: UInt64(name.utf8.count))
        var changed = 0
        for _ in 0..<20 {
            let start = boundaries.randomElement(using: &random)!
            let first = boundaries.firstIndex { $0 >= start }!
            let isCaret = Bool.random(using: &random) || first == boundaries.count - 1
            let end = isCaret ? start : boundaries[(first + 1)..<min(boundaries.count, first + 40)].randomElement(using: &random)!
            for action in Self.actions {
                if isCaret { page.caret(atSource: start) } else { view.select(source: start..<end) }
                if view.selectedRange().length == 0 { view.activateAtCaret() }
                let before = page.source
                let selection = view.sourceSelection
                let expected = action.command(before, selection)
                action.run(view)
                let note = "\(name) \(action.name) at \(selection)"
                if let expected {
                    let edited = String(decoding: applyingEdit(expected.edit, to: Array(before.utf16)), as: UTF16.self)
                    #expect(page.source == edited, "\(note)")
                    if expected.selection.isEmpty { #expect(view.sourceSelection == expected.selection, "\(note)") }
                }
                page.expectInStep(note)
                guard page.source != before else { continue }
                changed += 1
                page.undo.undo()
                #expect(page.source == before, "undo \(note)")
                #expect(view.sourceSelection == selection, "undo selection \(note)")
                page.undo.removeAllActions()
            }
        }
        #expect(changed > 100)
    }

    private static let actions: [Action] = [
        ("Return", { $0.insertNewline(nil) }, { EditCommands.newline(source: $0, selection: $1) }),
        ("Shift-Return", { $0.insertLineBreak(nil) }, { EditCommands.lineBreak(source: $0, selection: $1) }),
        ("Backspace", { $0.deleteBackward(nil) }, { EditCommands.deleteBackward(source: $0, selection: $1) }),
        ("Tab", { $0.insertTab(nil) }, { EditCommands.indent(source: $0, selection: $1) }),
        ("Shift-Tab", { $0.insertBacktab(nil) }, { EditCommands.outdent(source: $0, selection: $1) }),
        ("Bold", { $0.toggleBold(nil) }, { EditCommands.toggleStrong(source: $0, selection: $1) }),
        ("Italic", { $0.toggleItalic(nil) }, { EditCommands.toggleEmphasis(source: $0, selection: $1) }),
        ("Link", { $0.insertLink(nil) }, { EditCommands.insertLink(source: $0, selection: $1) }),
        ("Checkbox", { $0.toggleCheckbox(nil) }, { EditCommands.toggleTask(source: $0, selection: $1) }),
    ]
}

typealias EditCommandsTestCommand = (String, Range<Int>) -> EditCommands.Result?

func applyingEdit(_ edit: SourceEdit, to units: [UInt16]) -> [UInt16] {
    var units = units
    units.replaceSubrange(edit.range, with: Array(edit.replacement.utf16))
    return units
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

struct TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("lefteye-writing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func write(_ path: String, _ text: String) throws {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
