import AppKit
import LefteyeUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let documentClass = MarkdownDocument.self
    private let settings: Settings
    private lazy var settingsWindow = SettingsWindowController(settings: settings) {
        MainMenu.terminalCommand.installTerminalCommand(nil)
    }

    init(settings: Settings) {
        self.settings = settings
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.activate()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        NSDocumentController.shared.openDocument(nil)
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @objc func showSettings(_ sender: Any?) {
        settingsWindow.showWindow(sender)
    }
}
