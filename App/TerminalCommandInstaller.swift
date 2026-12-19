import AppKit
import LefteyeCommand

@MainActor
final class TerminalCommandInstaller: NSObject {
    private static let commandWidth: CGFloat = 360

    @objc func installTerminalCommand(_ sender: Any?) {
        let link = TerminalCommandLink(app: Bundle.main.bundleURL)
        switch link.placement {
        case .translocated:
            showAlert(
                "Move Lefteye to the Applications folder first",
                "macOS runs Lefteye from a temporary location until you move it. A link to that location would stop working.")
            return
        case .temporaryVolume:
            showAlert(
                "Move Lefteye to the Applications folder first",
                "Lefteye is running from a disk image or a removable disk. A link to it would stop working after you eject the disk.")
            return
        case .permanent:
            break
        }
        let path = link.link.path
        switch link.state() {
        case .installed:
            showAlert("The terminal command is already installed", "\(path) points to this copy of Lefteye.")
        case .ready:
            do {
                try link.install()
                showAlert("The terminal command is installed", "To open a file in Lefteye, type lefteye followed by the file name in Terminal.")
            } catch {
                showAdministratorCommand(link, message: "Lefteye can't write to \(folder(of: link))", information: Self.askForPassword)
            }
        case .blocked:
            showAdministratorCommand(link, message: "Lefteye can't write to \(folder(of: link))", information: Self.askForPassword)
        case .foreignLink(let destination):
            showAdministratorCommand(
                link, message: "\(path) belongs to another program",
                information: "It links to \(destination). Lefteye doesn't replace it. To use Lefteye's command instead, delete \(path), then run this command in Terminal. It asks for your administrator password.")
        case .occupied:
            showAdministratorCommand(
                link, message: "\(path) already exists",
                information: "It isn't a link to Lefteye, so Lefteye doesn't replace it. To use Lefteye's command instead, move or delete \(path), then run this command in Terminal. It asks for your administrator password.")
        }
    }

    private static let askForPassword = "To install the terminal command, run this command in Terminal. It asks for your administrator password."

    private func folder(of link: TerminalCommandLink) -> String {
        link.link.deletingLastPathComponent().path
    }

    private func showAlert(_ message: String, _ information: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = information
        alert.runModal()
    }

    private func showAdministratorCommand(_ link: TerminalCommandLink, message: String, information: String) {
        let command = link.administratorCommand
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = information
        let field = NSTextField(wrappingLabelWithString: command)
        field.isSelectable = true
        field.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.preferredMaxLayoutWidth = Self.commandWidth
        let height = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: Self.commandWidth, height: .greatestFiniteMagnitude)).height
        field.frame = NSRect(x: 0, y: 0, width: Self.commandWidth, height: ceil(height ?? field.fittingSize.height))
        alert.accessoryView = field
        alert.addButton(withTitle: "Copy Command")
        alert.addButton(withTitle: "Close")
        if alert.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        }
    }
}
