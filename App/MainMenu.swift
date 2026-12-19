import AppKit
import LefteyeUI

@MainActor
enum MainMenu {
    private static let recentDocuments = RecentDocumentsMenu()
    private static let help = HelpLink()
    static let terminalCommand = TerminalCommandInstaller()

    static func make() -> NSMenu {
        let menu = NSMenu()
        for submenu in [appMenu(), fileMenu(), editMenu(), WritingMenu.make(), viewMenu(), windowMenu(), helpMenu()] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Lefteye")
        menu.addItem(withTitle: "About Lefteye", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        let install = menu.addItem(
            withTitle: "Install Terminal Command…", action: #selector(TerminalCommandInstaller.installTerminalCommand), keyEquivalent: "")
        install.target = terminalCommand
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        menu.addItem(withTitle: services.title, action: nil, keyEquivalent: "").submenu = services
        NSApplication.shared.servicesMenu = services
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide Lefteye", action: #selector(NSApplication.hide), keyEquivalent: "h")
        let hideOthers = menu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Lefteye", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(withTitle: "New", action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n")
        menu.addItem(withTitle: "Open…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        menu.addItem(withTitle: recentDocuments.menu.title, action: nil, keyEquivalent: "").submenu = recentDocuments.menu
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        menu.addItem(withTitle: "Save…", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        menu.addItem(withTitle: "Duplicate", action: #selector(NSDocument.duplicate(_:)), keyEquivalent: "S")
        menu.addItem(withTitle: "Rename…", action: #selector(NSDocument.rename(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Move To…", action: #selector(NSDocument.move(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Revert to Saved", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Page Setup…", action: #selector(NSDocument.runPageLayout(_:)), keyEquivalent: "P")
        menu.addItem(withTitle: "Print…", action: #selector(NSDocument.printDocument(_:)), keyEquivalent: "p")
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        menu.addItem(withTitle: "Delete", action: #selector(NSText.delete), keyEquivalent: "")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        menu.addItem(.separator())
        let find = findMenu()
        menu.addItem(withTitle: find.title, action: nil, keyEquivalent: "").submenu = find
        return menu
    }

    private static func findMenu() -> NSMenu {
        let menu = NSMenu(title: "Find")
        let items: [(String, NSTextFinder.Action, String, NSEvent.ModifierFlags)] = [
            ("Find…", .showFindInterface, "f", [.command]),
            ("Find and Replace…", .showReplaceInterface, "f", [.command, .option]),
            ("Find Next", .nextMatch, "g", [.command]),
            ("Find Previous", .previousMatch, "G", [.command]),
            ("Use Selection for Find", .setSearchString, "e", [.command]),
        ]
        for (title, action, key, modifiers) in items {
            let item = menu.addItem(withTitle: title, action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: key)
            item.tag = action.rawValue
            item.keyEquivalentModifierMask = modifiers
        }
        menu.addItem(withTitle: "Jump to Selection", action: #selector(NSTextView.centerSelectionInVisibleArea(_:)), keyEquivalent: "j")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Search Markdown Source", action: #selector(FindCommands.toggleSearchingMarkdownSource(_:)), keyEquivalent: "")
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(withTitle: "Bigger", action: #selector(PageViewController.makeTextBigger), keyEquivalent: "+")
        let unshifted = menu.addItem(withTitle: "Bigger", action: #selector(PageViewController.makeTextBigger), keyEquivalent: "=")
        unshifted.isHidden = true
        unshifted.allowsKeyEquivalentWhenHidden = true
        menu.addItem(withTitle: "Smaller", action: #selector(PageViewController.makeTextSmaller), keyEquivalent: "-")
        menu.addItem(withTitle: "Actual Size", action: #selector(PageViewController.makeTextStandardSize), keyEquivalent: "0")
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront), keyEquivalent: "")
        NSApplication.shared.windowsMenu = menu
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        let item = menu.addItem(withTitle: "Lefteye Help", action: #selector(HelpLink.showLefteyeHelp(_:)), keyEquivalent: "?")
        item.target = help
        NSApplication.shared.helpMenu = menu
        return menu
    }
}

@MainActor
final class RecentDocumentsMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "Open Recent")

    override init() {
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let documents = NSDocumentController.shared.recentDocumentURLs
        for url in documents {
            let item = menu.addItem(withTitle: url.lastPathComponent, action: #selector(open), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
        }
        if !documents.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments), keyEquivalent: "")
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSDocumentController.shared.presentError(error) }
        }
    }
}
