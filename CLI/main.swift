import AppKit
import LefteyeCommand

func printError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func lefteyeApp() -> URL? {
    let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    if let app = CommandPaths.containingApp(of: CommandPaths.resolvingLinks(executable)) { return app }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: CommandPaths.bundleIdentifier)
}

func requireApp() -> URL {
    guard let app = lefteyeApp() else {
        printError("lefteye: can't find Lefteye.app")
        exit(69)
    }
    return app
}

func open(_ urls: [URL], with app: URL) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { continuation.resume(throwing: error) } else { continuation.resume() }
        }
    }
}

func fileURLs(for paths: [String]) -> (urls: [URL], failed: Bool) {
    let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    var urls: [URL] = []
    var failed = false
    for path in paths {
        let url = CommandPaths.fileURL(for: path, in: folder)
        let problem: String
        switch TextFile.check(url) {
        case .text:
            urls.append(url)
            continue
        case .missing: problem = "No such file"
        case .folder: problem = "Is a folder"
        case .unreadable: problem = "Permission denied"
        case .notText: problem = "Not a text file"
        }
        printError("lefteye: \(path): \(problem)")
        failed = true
    }
    return (urls, failed)
}

switch CommandArguments.parse(Array(CommandLine.arguments.dropFirst())) {
case .help:
    print(CommandArguments.usage, terminator: "")
case .version:
    let version = Bundle(url: requireApp())?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    print("lefteye \(version ?? "unknown")")
case .missingFiles:
    FileHandle.standardError.write(Data(CommandArguments.usage.utf8))
    exit(64)
case .unknownOption(let option):
    printError("lefteye: unknown option \(option)")
    FileHandle.standardError.write(Data(CommandArguments.usage.utf8))
    exit(64)
case .open(let paths):
    let (urls, failed) = fileURLs(for: paths)
    if !urls.isEmpty {
        let app = requireApp()
        do {
            try await open(urls, with: app)
        } catch {
            printError("lefteye: \(error.localizedDescription)")
            exit(1)
        }
    }
    exit(failed ? 1 : 0)
}
