import AppKit
import LefteyeCore

@MainActor @objc public protocol WritingCommands {
    func toggleBold(_ sender: Any?)
    func toggleItalic(_ sender: Any?)
    func insertLink(_ sender: Any?)
    func toggleCheckbox(_ sender: Any?)
}

@MainActor
public enum WritingMenu {
    public static func make() -> NSMenu {
        let menu = NSMenu(title: "Format")
        menu.addItem(withTitle: "Bold", action: #selector(WritingCommands.toggleBold(_:)), keyEquivalent: "b")
        menu.addItem(withTitle: "Italic", action: #selector(WritingCommands.toggleItalic(_:)), keyEquivalent: "i")
        menu.addItem(withTitle: "Link", action: #selector(WritingCommands.insertLink(_:)), keyEquivalent: "k")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Toggle Checkbox", action: #selector(WritingCommands.toggleCheckbox(_:)), keyEquivalent: "l")
        return menu
    }
}

extension PageTextView: WritingCommands {
    typealias Command = (String, Range<Int>, SourceBlocks) -> EditCommands.Result?

    @objc func toggleBold(_ sender: Any?) {
        write { EditCommands.toggleStrong(source: $0, selection: $1, blocks: $2) }
    }

    @objc func toggleItalic(_ sender: Any?) {
        write { EditCommands.toggleEmphasis(source: $0, selection: $1, blocks: $2) }
    }

    @objc func insertLink(_ sender: Any?) {
        write { EditCommands.insertLink(source: $0, selection: $1, blocks: $2) }
    }

    @objc func toggleCheckbox(_ sender: Any?) {
        write { EditCommands.toggleTask(source: $0, selection: $1, blocks: $2) }
    }

    override func insertLineBreak(_ sender: Any?) {
        guard isWriting else { return activateAtCaret() }
        if !write({ EditCommands.lineBreak(source: $0, selection: $1, blocks: $2) }) { insertNewline(sender) }
    }

    override func insertTab(_ sender: Any?) {
        guard isWriting else { return activateAtCaret() }
        if write({ EditCommands.indent(source: $0, selection: $1, blocks: $2) }) || isInListItem { return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        guard isWriting else { return activateAtCaret() }
        if write({ EditCommands.outdent(source: $0, selection: $1, blocks: $2) }) || isInListItem { return }
        super.insertBacktab(sender)
    }

    override func deleteBackward(_ sender: Any?) {
        if selectedRange().length == 0, write({ EditCommands.deleteBackward(source: $0, selection: $1, blocks: $2) }) { return }
        super.deleteBackward(sender)
    }

    func writeNewline(_ sender: Any?) {
        if !write({ EditCommands.newline(source: $0, selection: $1, blocks: $2) }) { super.insertNewline(sender) }
    }

    func command(for selector: Selector, modifierFlags: NSEvent.ModifierFlags) -> Selector {
        let flags = modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard flags == .shift else { return selector }
        switch selector {
        case #selector(insertNewline(_:)): return #selector(insertLineBreak(_:))
        case #selector(insertTab(_:)): return #selector(insertBacktab(_:))
        default: return selector
        }
    }

    private var isWriting: Bool {
        model.activeIndex != nil || isEmptyPage || selectedRange().length > 0
    }

    private var isInListItem: Bool {
        EditCommands.isInListItem(source: model.source, selection: sourceSelection, blocks: sourceBlocks)
    }

    private var sourceBlocks: SourceBlocks {
        SourceBlocks(model.blocks.lazy.map(\.block))
    }

    func validateWritingItem(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        switch item.action {
        case #selector(toggleBold(_:)), #selector(toggleItalic(_:)), #selector(insertLink(_:)), #selector(toggleCheckbox(_:)):
            return isEditable && !hasMarkedText()
        default:
            return nil
        }
    }

    @discardableResult
    private func write(_ command: Command) -> Bool {
        guard !hasMarkedText(), let result = command(model.source, sourceSelection, sourceBlocks) else { return false }
        perform(result.edit, selectingSource: result.selection)
        return true
    }
}

extension PageTextView {
    func taskOffset(at point: CGPoint) -> Int? {
        let origin = textContainerOrigin
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: CGPoint(x: 0, y: local.y)) as? BlockFragment else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard frame.minY <= local.y, local.y < frame.maxY, fragment.isCheckbox(at: CGPoint(x: local.x - frame.minX, y: local.y - frame.minY))
        else { return nil }
        let location = page.storage.offset(from: page.storage.documentRange.location, to: fragment.rangeInElement.location)
        guard let block = page.position(at: location)?.block, block < model.blocks.count else { return nil }
        return model.blocks[block].block.range.lowerBound
    }

    func toggleTask(atSource offset: Int) {
        let blocks = SourceBlocks(model.blocks.lazy.map(\.block))
        guard let command = EditCommands.toggleTask(source: model.source, selection: offset..<offset, blocks: blocks) else { return }
        performWithoutActivating(command.edit)
    }

    func open(_ target: LinkTarget) {
        switch target {
        case .web(let url), .file(let url): openURL(url)
        case .document(let url): openDocument(url)
        case .none: break
        }
    }
}
