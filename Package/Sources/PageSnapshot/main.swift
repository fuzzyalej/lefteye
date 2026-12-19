import AppKit
import LefteyeCore
import LefteyeUI

let usage = """
    Usage: page-snapshot <file.md> <output-folder> [--active <text>] [--width <points>] [--theme <id>]

    Writes <name>-light.png and <name>-dark.png at two pixels per point.
      --active  Opens the block that contains the first match of <text> for editing.
      --width   Sets the window width. The default fits the full column.
      --theme   Picks a theme by its ID. The default is plain.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var paths: [String] = []
var options: [String: String] = [:]
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    if argument.hasPrefix("--"), let value = arguments.popFirst() {
        options[argument] = value
    } else {
        paths.append(argument)
    }
}
guard paths.count == 2 else { fail(usage) }

NSApplication.shared.setActivationPolicy(.prohibited)
let file = URL(fileURLWithPath: paths[0])
let folder = URL(fileURLWithPath: paths[1], isDirectory: true)
var snapshot = PageSnapshot()
snapshot.baseURL = file.deletingLastPathComponent()
snapshot.activeText = options["--active"]
snapshot.width = options["--width"].flatMap(Double.init).map { CGFloat($0) }
if let id = options["--theme"] {
    guard let theme = Theme.all.first(where: { $0.id == id }) else { fail("No theme has the ID \(id).") }
    snapshot.theme = theme
}
do {
    let text = SourceText(data: try Data(contentsOf: file)).text
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for mode in PageSnapshot.Mode.allCases {
        let name = "\(file.deletingPathExtension().lastPathComponent)-\(mode.rawValue).png"
        try await snapshot.png(of: text, title: file.lastPathComponent, mode: mode)
            .write(to: folder.appendingPathComponent(name))
        print(folder.appendingPathComponent(name).path)
    }
} catch {
    fail(error.localizedDescription)
}
