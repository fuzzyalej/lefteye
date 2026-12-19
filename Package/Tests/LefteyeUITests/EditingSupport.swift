import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
struct EditingPage {
    let open: OpenPage
    let undo = UndoManager()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("lefteye-tests-\(UUID().uuidString)"))

    var model: PageModel { open.model }
    var textView: PageTextView { open.textView }
    var page: AttributedPage { open.controller.page }
    var storage: NSTextStorage { open.storage }
    var source: String { model.source }

    init(
        _ source: String, width: CGFloat? = nil, height: CGFloat = 900, theme: Theme = .plain, loader: (any ImageLoader)? = nil,
        staged: Bool = false
    ) {
        open = OpenPage(source, width: width, height: height, theme: theme, loader: loader, staged: staged)
        undo.groupsByEvent = false
        textView.undoManagerForEdits = undo
        textView.pasteboard = pasteboard
        textView.openURL = { Issue.record("Opened \($0)") }
        textView.openDocument = { Issue.record("Opened the document \($0)") }
        open.window.makeFirstResponder(textView)
    }

    func finish() {
        pasteboard.releaseGlobally()
        open.window.close()
    }

    func offset(of text: String, after earlier: String? = nil) -> Int {
        let start = earlier.flatMap { source.range(of: $0)?.upperBound } ?? source.startIndex
        let range = source.range(of: text, range: start..<source.endIndex)!
        return source.utf16.distance(from: source.startIndex, to: range.lowerBound)
    }

    func location(of text: String) -> Int {
        (storage.string as NSString).range(of: text).location
    }

    func caret(atSource offset: Int) {
        textView.select(source: offset..<offset)
        textView.activateAtCaret()
    }

    func point(at location: Int, share: CGFloat = 0.25) -> CGPoint {
        let contents = page.storage
        let start = contents.location(contents.documentRange.location, offsetBy: location)!
        let end = contents.location(start, offsetBy: 1)!
        var frame = CGRect.null
        open.layoutManager.enumerateTextSegments(in: NSTextRange(location: start, end: end)!, type: .standard) { _, segment, _, _ in
            frame = frame.union(segment)
            return false
        }
        let origin = textView.textContainerOrigin
        return CGPoint(x: frame.minX + origin.x + frame.width * share, y: frame.midY + origin.y)
    }

    func click(_ point: CGPoint) {
        let objectOffset = textView.sourceOffset(at: point)
        let isBelow = textView.isBelowText(point)
        textView.setSelectedRange(NSRange(location: textView.characterIndexForInsertion(at: point), length: 0))
        textView.finishClick(objectOffset: objectOffset, isBelowText: isBelow)
    }

    func mouseEvent(at point: CGPoint, modifierFlags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: textView.convert(point, to: nil), modifierFlags: modifierFlags, timestamp: 0,
            windowNumber: open.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func type(_ text: String) {
        textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func screenTop(ofBlockAt location: Int) -> CGFloat {
        textView.blockTop(atLocation: location)!
    }

    func expectInStep(_ note: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
        let blocks = model.blocks
        #expect(storage.string == blocks.map(\.text).joined(separator: "\n"), "\(note)", sourceLocation: sourceLocation)
        guard storage.string == blocks.map(\.text).joined(separator: "\n") else { return }
        for index in blocks.indices where page.range(ofBlock: index).length != blocks[index].text.utf16.count {
            Issue.record("block \(index) length \(note)", sourceLocation: sourceLocation)
        }
        let fresh = AttributedPage(model: model, theme: page.theme)
        if !page.wrapsCode {
            fresh.wrapsCode = false
            fresh.use(page.theme)
        }
        fresh.columnWidth = page.columnWidth
        fresh.margin = page.margin
        let difference = Look(page).firstDifference(from: Look(fresh))
        #expect(difference == nil, "\(note)", sourceLocation: sourceLocation)
        if let cursor = model.cursor, textView.selectedRange().length == 0, !textView.hasMarkedText() {
            #expect(textView.selectedRange().location == fresh.location(ofSource: cursor), "selection \(note)", sourceLocation: sourceLocation)
        }
    }
}
