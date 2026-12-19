import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
struct VoiceOver {
    let open: OpenPage

    init(_ source: String, folder: URL? = nil, loader: (any ImageLoader)? = nil) {
        open = OpenPage(source, folder: folder, loader: loader)
        open.window.makeFirstResponder(view)
        let undo = UndoManager()
        undo.groupsByEvent = false
        view.undoManagerForEdits = undo
        view.accessibility.voiceOver = true
    }

    var view: PageTextView { open.textView }
    var storage: NSTextStorage { open.storage }
    var source: String { open.model.source }

    func finish() {
        open.window.close()
    }

    func value(_ name: String) -> Any? {
        (view as NSObject).perform(NSSelectorFromString("accessibilityAttributeValue:"), with: name)?.takeUnretainedValue()
    }

    func value(_ name: String, _ parameter: Any) -> Any? {
        (view as NSObject).perform(NSSelectorFromString("accessibilityAttributeValue:forParameter:"), with: name, with: parameter)?.takeUnretainedValue()
    }

    func element(_ object: Any) -> NSAccessibilityElement? { object as? NSAccessibilityElement }

    func role(_ object: Any) -> NSAccessibility.Role? { element(object)?.accessibilityRole() }

    func press(_ object: Any) {
        _ = element(object)?.accessibilityPerformPress()
    }

    func select(_ range: NSRange) {
        _ = (view as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSValue(range: range), with: "AXSelectedTextRange")
    }

    var children: [Any] { value("AXChildren") as? [Any] ?? [] }

    func children(role: NSAccessibility.Role) -> [Any] {
        children.filter { self.role($0) == role }
    }

    func range(of text: String) -> NSRange {
        (storage.string as NSString).range(of: text)
    }

    func attributed(_ range: NSRange) -> NSAttributedString {
        value("AXAttributedStringForRange", NSValue(range: range)) as? NSAttributedString ?? NSAttributedString()
    }

    func attributes(of text: String) -> [NSAttributedString.Key: Any] {
        let found = attributed(range(of: text))
        return found.length > 0 ? found.attributes(at: 0, effectiveRange: nil) : [:]
    }

    func prefix(of text: String) -> String? {
        (attributes(of: text)[.accessibilityListItemPrefix] as? NSAttributedString)?.string
    }

    func notes(of text: String) -> [String] {
        attributes(of: text)[.accessibilityCustomText] as? [String] ?? []
    }

    func string(_ range: NSRange) -> String? {
        value("AXStringForRange", NSValue(range: range)) as? String
    }

    var selection: NSRange? { (value("AXSelectedTextRange") as? NSValue)?.rangeValue }

    var lineNumber: Int? { (value("AXInsertionPointLineNumber") as? NSNumber)?.intValue }

    func rotor(_ type: NSAccessibilityCustomRotor.RotorType) -> NSAccessibilityCustomRotor? {
        view.accessibilityCustomRotors().first { $0.type == type }
    }

    func search(
        _ type: NSAccessibilityCustomRotor.RotorType, after item: NSAccessibilityCustomRotor.ItemResult? = nil,
        _ direction: NSAccessibilityCustomRotor.SearchDirection = .next, filter: String = ""
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let rotor = rotor(type) else { return nil }
        let parameters = NSAccessibilityCustomRotor.SearchParameters()
        parameters.currentItem = item
        parameters.searchDirection = direction
        parameters.filterString = filter
        return rotor.itemSearchDelegate?.rotor(rotor, resultFor: parameters)
    }

    func all(_ type: NSAccessibilityCustomRotor.RotorType) -> [NSAccessibilityCustomRotor.ItemResult] {
        var found: [NSAccessibilityCustomRotor.ItemResult] = []
        var item = search(type)
        while let current = item, found.count < 50 {
            found.append(current)
            item = search(type, after: current)
        }
        return found
    }

    func label(_ object: Any) -> String? { element(object)?.accessibilityLabel() }

    func text(_ object: Any) -> String? { element(object)?.accessibilityValue() as? String }
}

@MainActor
@Suite struct PageAccessibilityTests {
    @Test func theTextAreaKeepsItsValueAndDropsTheAttachmentProxies() {
        let reader = VoiceOver("# Title\n\n![alt](https://x.org/a.png)\n\n| a | b |\n|---|---|\n| 1 | 2 |\n")
        defer { reader.finish() }
        #expect(reader.value("AXRole") as? String == NSAccessibility.Role.textArea.rawValue)
        #expect(reader.value("AXValue") as? String == reader.storage.string)
        #expect(reader.children.allSatisfy { $0 is PageElement })
        #expect(reader.children.count == 2)
        #expect((reader.view.accessibilityChildren() as? [PageElement])?.map(\.key) == (reader.children as? [PageElement])?.map(\.key))
    }

    @Test func headingsReadTheirLevelAndAreInTheHeadingsRotor() throws {
        let reader = VoiceOver("# One\n\nText\n\n## Two\n\nMore\n\n### Three\n")
        defer { reader.finish() }
        #expect(reader.notes(of: "One") == ["heading level 1"])
        #expect(reader.notes(of: "Two") == ["heading level 2"])
        #expect(reader.notes(of: "Three") == ["heading level 3"])
        #expect(reader.notes(of: "Text").isEmpty)
        let headings = reader.all(.heading)
        #expect(headings.map(\.customLabel) == ["One, heading level 1", "Two, heading level 2", "Three, heading level 3"])
        #expect(headings.allSatisfy { $0.targetElement === reader.view })
        #expect(headings.map(\.targetRange) == [reader.range(of: "One"), reader.range(of: "Two"), reader.range(of: "Three")])
        let back = try #require(reader.search(.heading, after: headings[2], .previous))
        #expect(back.targetRange == reader.range(of: "Two"))
        #expect(reader.search(.heading, after: headings[2]) == nil)
        #expect(reader.search(.heading, filter: "thr")?.customLabel == "Three, heading level 3")
    }

    @Test func listItemsReadTheirBulletOrNumber() {
        let reader = VoiceOver("- one\n- two\n  - nested\n\n1. first\n2. second\n\nafter\n")
        defer { reader.finish() }
        let list = reader.open.theme.list
        let marks: [Theme.List.Bullet: String] = [.disc: "•", .ring: "◦", .square: "▪", .dash: "–", .plus: "+"]
        #expect(reader.prefix(of: "one") == marks[list.bullet(atLevel: 0)])
        #expect(reader.prefix(of: "nested") == marks[list.bullet(atLevel: 1)])
        #expect(reader.prefix(of: "first") == "1.")
        #expect(reader.prefix(of: "second") == "2.")
        #expect(reader.prefix(of: "after") == nil)
        let index = { (text: String) in (reader.attributes(of: text)[.accessibilityListItemIndex] as? NSNumber)?.intValue }
        let level = { (text: String) in (reader.attributes(of: text)[.accessibilityListItemLevel] as? NSNumber)?.intValue }
        #expect([index("one"), index("two"), index("nested"), index("first"), index("second")] == [0, 1, 0, 0, 1])
        #expect([level("one"), level("nested"), level("second")] == [0, 1, 0])
        #expect(reader.string(reader.range(of: "one")) == "one")
    }

    @Test func aLongListReadAtOnceKeepsItsNumbering() {
        let items = (1...400).map { "- item \($0)\n  - inner \($0)" }.joined(separator: "\n")
        let reader = VoiceOver(items + "\n\n1. first\n2. second\n")
        defer { reader.finish() }
        let whole = reader.attributed(NSRange(location: 0, length: reader.storage.length))
        var found: [String: (index: Int, level: Int)] = [:]
        whole.enumerateAttribute(.accessibilityListItemIndex, in: NSRange(location: 0, length: whole.length)) { value, range, _ in
            guard let index = (value as? NSNumber)?.intValue else { return }
            let level = (whole.attribute(.accessibilityListItemLevel, at: range.location, effectiveRange: nil) as? NSNumber)?.intValue ?? -1
            found[(whole.string as NSString).substring(with: range)] = (index, level)
        }
        #expect(found["item 1"]?.index == 0)
        #expect(found["item 400"]?.index == 399)
        #expect(found["inner 400"]?.index == 0 && found["inner 400"]?.level == 1)
        #expect(found["first"]?.index == 0 && found["second"]?.index == 1)
        #expect(reader.attributes(of: "item 400")[.accessibilityListItemIndex] as? NSNumber == 399)
    }

    @Test func aCheckboxSaysDoneOrNotDoneAndPressingItTogglesIt() throws {
        let reader = VoiceOver("- [ ] buy milk\n- [x] sell bike\n")
        defer { reader.finish() }
        #expect(reader.prefix(of: "buy milk") == "Not done")
        #expect(reader.prefix(of: "sell bike") == "Done")
        let boxes = reader.children(role: .checkBox)
        try #require(boxes.count == 2)
        #expect(boxes.map { reader.label($0) } == ["buy milk", "sell bike"])
        #expect(boxes.map { (reader.element($0)?.accessibilityValue() as? NSNumber)?.intValue } == [0, 1])
        let frame = try #require((boxes[0] as? NSAccessibilityElement)?.accessibilityFrame())
        let text = reader.view.screenRect(of: try #require(reader.view.segmentFrame(reader.range(of: "buy"))))
        #expect(frame.width > 0 && frame.maxX <= text.minX && frame.maxY > text.minY && frame.minY < text.maxY)
        #expect(reader.view.accessibilityHitTest(NSPoint(x: frame.midX, y: frame.midY)) as? CheckboxElement === boxes[0] as? CheckboxElement)
        reader.press(boxes[0])
        #expect(reader.source == "- [x] buy milk\n- [x] sell bike\n")
        #expect((reader.element(boxes[0])?.accessibilityValue() as? NSNumber)?.intValue == 1)
        #expect(reader.children(role: .checkBox).first as? CheckboxElement === boxes[0] as? CheckboxElement)
        #expect(reader.prefix(of: "buy milk") == "Done")
        #expect(boxes[1] is CheckboxElement && (boxes[1] as! CheckboxElement).accessibilityPerformPress())
        #expect(reader.source == "- [x] buy milk\n- [ ] sell bike\n")
        reader.view.editUndoManager?.undo()
        #expect(reader.source == "- [x] buy milk\n- [x] sell bike\n")
    }

    @Test func calloutsSayTheirTypeBeforeTheirTextAndQuotesAreQuotes() throws {
        let reader = VoiceOver("> [!WARNING]\n> Hot plate\n> still hot\n\n> [!TIP]\n>\n> Short\n\n> Plain words\n\nAfter\n")
        defer { reader.finish() }
        #expect(reader.prefix(of: "Hot plate") == "Warning")
        #expect(reader.notes(of: "Hot plate") == ["Warning callout"])
        #expect(reader.notes(of: "still hot") == ["Warning callout"])
        let blocks = reader.open.model.blocks
        let title = try #require(blocks.firstIndex { $0.block.containers == [.callout(.tip)] && $0.text.isEmpty })
        let titleRange = reader.open.controller.page.range(ofBlock: title)
        let titleLine = reader.attributed(NSRange(location: titleRange.location, length: titleRange.length + 1))
        #expect((titleLine.attribute(.accessibilityListItemPrefix, at: 0, effectiveRange: nil) as? NSAttributedString)?.string == "Tip")
        #expect(titleRange.location < reader.range(of: "Short").location)
        #expect(reader.prefix(of: "Short") == nil)
        #expect(reader.notes(of: "Short") == ["Tip callout"])
        #expect(reader.notes(of: "Plain words") == ["quote"])
        #expect(reader.prefix(of: "Plain words") == nil)
        #expect(reader.notes(of: "After").isEmpty)
    }

    @Test func linksAreInTheLinksRotorAndPressingOneOpensIt() throws {
        var opened: [URL] = []
        let reader = VoiceOver("See [one](https://a.example/x) and [two words](https://b.example/y).\n\n# Next\n")
        defer { reader.finish() }
        reader.view.openURL = { opened.append($0) }
        let link = try #require(reader.attributes(of: "one")[.accessibilityLink] as? LinkElement)
        #expect(link.accessibilityRole() == .link)
        #expect(reader.label(link) == "one")
        #expect(link.accessibilityURL() == URL(string: "https://a.example/x"))
        let links = reader.all(.link)
        #expect(links.map(\.customLabel) == ["one", "two words"])
        #expect(links.first?.targetElement === link)
        #expect(reader.children(role: .link).count == 2)
        let second = try #require(links.last?.targetElement)
        reader.press(second)
        #expect(opened == [URL(string: "https://b.example/y")!])
        #expect(reader.source.hasPrefix("See [one]"))
        #expect(reader.open.model.activeIndex == nil)
    }

    @Test func tablesReportRowsColumnsAndHeadersAndMoveCellByCell() throws {
        let reader = VoiceOver("Before\n\n| Setting | Default | Note |\n|---|--:|---|\n| `BATCH` | 500 | Per **request** |\n| Timeout | 300 ms | Gives up |\n\nAfter\n")
        defer { reader.finish() }
        let table = try #require(reader.children(role: .table).first as? TableElement)
        #expect(reader.attributes(of: "\u{FFFC}")[.accessibilityAttachment] as? TableElement === table)
        #expect(table.accessibilityRowCount() == 3)
        #expect(table.accessibilityColumnCount() == 3)
        let headers = try #require(table.accessibilityColumnHeaderUIElements() as? [TableCellElement])
        #expect(headers.map(\.spokenText) == ["Setting", "Default", "Note"])
        let expected = [["Setting", "Default", "Note"], ["BATCH", "500", "Per request"], ["Timeout", "300 ms", "Gives up"]]
        var frames: [[NSRect]] = []
        for row in 0..<3 {
            var rowFrames: [NSRect] = []
            for column in 0..<3 {
                let cell = try #require(table.accessibilityCell(forColumn: column, row: row) as? TableCellElement)
                #expect(cell.spokenText == expected[row][column])
                #expect(cell.accessibilityRole() == .cell)
                #expect(cell.accessibilityRowIndexRange() == NSRange(location: row, length: 1))
                #expect(cell.accessibilityColumnIndexRange() == NSRange(location: column, length: 1))
                let text = try #require(cell.accessibilityChildren()?.first)
                #expect(reader.role(text) == .staticText)
                #expect(reader.text(text) == expected[row][column])
                if row > 0 { #expect((cell.accessibilityColumnHeaderUIElements() as? [TableCellElement])?.first === headers[column]) }
                rowFrames.append(cell.accessibilityFrame())
            }
            frames.append(rowFrames)
        }
        let tableFrame = table.accessibilityFrame()
        #expect(frames.joined().allSatisfy { $0.width > 0 && tableFrame.insetBy(dx: -1, dy: -1).contains($0) })
        #expect(frames.allSatisfy { $0[0].maxX <= $0[1].minX && $0[1].maxX <= $0[2].minX })
        #expect(frames[0][0].minY > frames[1][0].minY && frames[1][0].minY > frames[2][0].minY)
        let rows = try #require(table.accessibilityRows())
        #expect(rows.count == 3 && rows.allSatisfy { reader.role($0) == .row })
        #expect(rows.map { reader.element($0)?.accessibilityIndex() } == [0, 1, 2])
        let columns = try #require(table.accessibilityColumns())
        #expect(columns.count == 3 && columns.allSatisfy { reader.role($0) == .column })
        #expect((reader.element(columns[1])?.accessibilityChildren() as? [TableCellElement])?.map(\.spokenText) == ["Default", "500", "300 ms"])
        let hit = reader.view.accessibilityHitTest(NSPoint(x: frames[1][2].midX, y: frames[1][2].midY)) as? TextElement
        #expect(hit?.value == "Per request")
        #expect(reader.all(.table).map(\.customLabel) == ["Table, 3 rows, 3 columns"])
    }

    @Test func imagesReadTheirAltTextAndARemoteImageOffersToLoad() async throws {
        let loader = RecordingImageLoader([:])
        let source = "Look ![a badge](https://x.example/badge.svg) here.\n\n![The search path](search-path.svg)\n\n![Remote chart](https://y.example/chart.png)\n"
        let reader = VoiceOver(source, folder: Fixture.folder, loader: loader)
        defer { reader.finish() }
        let images = reader.children(role: .image)
        try #require(images.count == 3)
        #expect(images.map { reader.label($0) } == ["a badge, not loaded, from x.example", "The search path", "Remote chart, not loaded, from y.example"])
        let local = try #require(images[1] as? ImageElement)
        #expect(local.accessibilityCustomActions()?.isEmpty == true)
        #expect(!local.accessibilityPerformPress())
        let remote = try #require(images[2] as? ImageElement)
        #expect(remote.accessibilityCustomActions()?.map(\.name) == ["Load image"])
        #expect(reader.attributes(of: "\u{FFFC} here")[.accessibilityAttachment] as? ImageElement === images[0] as? ImageElement)
        #expect(reader.all(.image).map(\.customLabel) == ["a badge", "The search path", "Remote chart"])
        #expect(loader.requests.isEmpty)
        reader.press(remote)
        await reader.open.images.settle()
        #expect(loader.requests == ["https://y.example/chart.png"])
        #expect(reader.label(remote) == "Remote chart, couldn’t load")
        let action = try #require(remote.accessibilityCustomActions()?.first)
        let target = try #require(action.target as? NSObject)
        _ = target.perform(action.selector)
        await reader.open.images.settle()
        #expect(loader.requests.count == 2)
        reader.press(images[0])
        await reader.open.images.settle()
        #expect(loader.requests.contains("https://x.example/badge.svg"))
        #expect(reader.open.model.activeIndex == nil)
    }

    @Test func frontMatterReadsAsLabelAndValuePairs() throws {
        let reader = VoiceOver("---\nStatus: In review\nOwner: Priya Raman\n---\n\n# Plan\n")
        defer { reader.finish() }
        let matter = try #require(reader.children(role: .group).first)
        #expect(reader.label(matter) == "Front matter")
        let items = try #require(reader.element(matter)?.accessibilityChildren())
        #expect(items.map { reader.label($0) } == ["Status", "Owner"])
        #expect(items.map { reader.text($0) } == ["In review", "Priya Raman"])
        #expect(items.allSatisfy { reader.role($0) == .staticText })
        let code = VoiceOver("---\njust some words\nkey: value\n---\n\nText\n")
        defer { code.finish() }
        let block = try #require(code.children(role: .group).first)
        let lines = try #require(code.element(block)?.accessibilityChildren())
        #expect(lines.map { code.text($0) } == ["just some words\nkey: value"])
    }

    @Test func codeBlocksAreCodeWithTheirLanguage() {
        let reader = VoiceOver("```swift\nlet answer = 42\n```\n\n```\nplain words\n```\n\nText\n")
        defer { reader.finish() }
        #expect(reader.notes(of: "let answer") == ["code, swift"])
        #expect(reader.notes(of: "plain words") == ["code"])
        #expect(reader.notes(of: "Text").isEmpty)
    }

    @Test func theActiveBlockReadsItsSourceText() throws {
        let reader = VoiceOver("## Two\n\n- [ ] buy\n\nText\n")
        defer { reader.finish() }
        #expect(reader.string(reader.range(of: "Two")) == "Two")
        reader.open.activate("## Two")
        let heading = reader.open.controller.page.range(ofBlock: 0)
        #expect(reader.string(heading) == "## Two")
        #expect(reader.notes(of: "## Two") == ["heading level 2"])
        #expect(reader.all(.heading).map(\.customLabel) == ["Two, heading level 2"])
        reader.open.activate("- [ ] buy")
        let item = reader.open.controller.page.range(ofBlock: 1)
        #expect(reader.string(item) == "- [ ] buy")
        #expect(reader.prefix(of: "- [ ] buy") == nil)
        #expect(reader.children(role: .checkBox).isEmpty)
    }

    @Test func theCaretFollowsTheSelectionAndEditingWorks() throws {
        let reader = VoiceOver("First line here\n\nSecond line here\n\n- item one\n")
        defer { reader.finish() }
        let view = reader.view
        view.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(reader.selection == NSRange(location: 0, length: 0))
        let firstLine = try #require(reader.lineNumber)
        view.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(reader.selection == view.selectedRange())
        #expect(view.selectedRange().location == reader.range(of: "Second").location)
        #expect(reader.lineNumber == firstLine + 1)
        view.doCommand(by: #selector(NSResponder.moveWordForward(_:)))
        #expect(reader.selection == NSRange(location: reader.range(of: "Second").location + 6, length: 0))
        view.doCommand(by: #selector(NSResponder.moveRight(_:)))
        view.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        #expect(reader.selection == view.selectedRange())
        view.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(reader.source.contains("SecondX line here") || reader.source.contains("Second Xline here"))
        #expect(reader.value("AXValue") as? String == reader.storage.string)
        #expect(reader.selection == view.selectedRange())
        view.deleteBackward(nil)
        #expect(reader.source == "First line here\n\nSecond line here\n\n- item one\n")
        #expect(reader.value("AXValue") as? String == reader.storage.string)
        let target = reader.range(of: "item")
        reader.select(NSRange(location: target.location, length: 0))
        #expect(view.selectedRange() == NSRange(location: target.location, length: 0))
        view.insertText("an ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(reader.source == "First line here\n\nSecond line here\n\n- an item one\n")
        #expect(reader.value("AXValue") as? String == reader.storage.string)
        #expect(reader.selection == view.selectedRange())
        view.doCommand(by: #selector(NSResponder.moveToBeginningOfDocument(_:)))
        #expect(reader.lineNumber == firstLine)
    }

    @Test func withoutVoiceOverReadingKeysStillScroll() {
        let reader = VoiceOver("First\n\nSecond\n")
        defer { reader.finish() }
        reader.view.accessibility.voiceOver = false
        reader.view.setSelectedRange(NSRange(location: 0, length: 0))
        reader.view.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(reader.view.selectedRange().location == 0)
    }

    @Test func rightToLeftTextReadsInItsOwnOrder() throws {
        let hebrew = "שלום עולם"
        let arabic = "مرحبا بالعالم"
        let reader = VoiceOver("1. \(hebrew)\n2. \(arabic)\n\nEnglish then \(hebrew) here\n\n| שם | ערך |\n|---|---|\n| אלף | 1 |\n")
        defer { reader.finish() }
        #expect(reader.prefix(of: hebrew) == "1.")
        #expect(reader.prefix(of: arabic) == "2.")
        #expect(reader.string(reader.range(of: hebrew)) == hebrew)
        #expect(reader.attributes(of: hebrew)[.accessibilityLanguage] as? String == "he")
        #expect(reader.attributes(of: arabic)[.accessibilityLanguage] as? String == "ar")
        let mixed = reader.attributed(reader.range(of: "English then \(hebrew) here"))
        var languages: [String] = []
        mixed.enumerateAttribute(.accessibilityLanguage, in: NSRange(location: 0, length: mixed.length)) { value, range, _ in
            if let value = value as? String { languages.append("\(value):\((mixed.string as NSString).substring(with: range))") }
        }
        #expect(languages == ["he:\(hebrew)"])
        let table = try #require(reader.children(role: .table).first as? TableElement)
        #expect(table.header.map(\.spokenText) == ["שם", "ערך"])
        #expect(table.header[0].accessibilityFrame().minX > table.header[1].accessibilityFrame().maxX - 1)
    }

    @Test func compositionLeavesTheTextAlone() {
        let reader = VoiceOver("# Title\n\nText\n")
        defer { reader.finish() }
        reader.view.setSelectedRange(NSRange(location: reader.range(of: "Text").location, length: 0))
        reader.view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let full = NSRange(location: 0, length: reader.storage.length)
        #expect(reader.attributed(full).string == reader.storage.string)
        #expect(reader.value("AXValue") as? String == reader.storage.string)
        reader.view.unmarkText()
        #expect(reader.notes(of: "Title") == ["heading level 1"])
    }

    @Test func theSearchMoveSampleIsFullyLabelled() throws {
        let reader = VoiceOver(Fixture.searchMove, folder: Fixture.folder, loader: RecordingImageLoader([:]))
        defer { reader.finish() }
        let roles = reader.children.compactMap { reader.role($0) }
        #expect(roles.filter { $0 == .checkBox }.count == 4)
        #expect(roles.contains(.table) && roles.contains(.group))
        #expect(reader.children.allSatisfy { (reader.label($0) ?? "").isEmpty == false })
        #expect(reader.all(.heading).count == Fixture.searchMove.split(separator: "\n").filter { $0.hasPrefix("#") }.count)
        #expect(reader.prefix(of: "The public API") == "Note")
        #expect(reader.prefix(of: "Switch on a Tuesday") == "Important")
        #expect(reader.notes(of: "git clone") == ["code, bash"])
        let full = reader.attributed(NSRange(location: 0, length: reader.storage.length))
        #expect(full.string == reader.storage.string)
    }
}
