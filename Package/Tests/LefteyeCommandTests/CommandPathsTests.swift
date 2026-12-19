import Foundation
import Testing

@testable import LefteyeCommand

@Suite struct CommandPathsTests {
    let folder = URL(fileURLWithPath: "/Users/someone/notes", isDirectory: true)

    @Test func relativePathResolvesAgainstFolder() {
        #expect(CommandPaths.fileURL(for: "README.md", in: folder).path == "/Users/someone/notes/README.md")
        #expect(CommandPaths.fileURL(for: "../a b.md", in: folder).path == "/Users/someone/a b.md")
        #expect(CommandPaths.fileURL(for: "./x/./y.md", in: folder).path == "/Users/someone/notes/x/y.md")
    }

    @Test func absolutePathIsKept() {
        #expect(CommandPaths.fileURL(for: "/tmp/c.md", in: folder).path == "/tmp/c.md")
    }

    @Test func appIsFoundAboveTheHelper() {
        let helper = URL(fileURLWithPath: "/Applications/Lefteye.app/Contents/Helpers/lefteye")
        #expect(CommandPaths.containingApp(of: helper)?.path == "/Applications/Lefteye.app")
    }

    @Test func toolOutsideAnAppHasNoApp() {
        #expect(CommandPaths.containingApp(of: URL(fileURLWithPath: "/usr/local/bin/lefteye")) == nil)
        #expect(CommandPaths.containingApp(of: URL(fileURLWithPath: "/lefteye")) == nil)
    }

    @Test func symbolicLinksAreResolved() throws {
        let root = try TemporaryFolder()
        let manager = FileManager.default
        let helpers = root.url.appendingPathComponent("My Apps/Lefteye.app/Contents/Helpers")
        try manager.createDirectory(at: helpers, withIntermediateDirectories: true)
        let helper = helpers.appendingPathComponent("lefteye")
        try Data().write(to: helper)
        let bin = root.url.appendingPathComponent("bin")
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        try manager.createSymbolicLink(atPath: bin.appendingPathComponent("first").path, withDestinationPath: helper.path)
        try manager.createSymbolicLink(atPath: bin.appendingPathComponent("lefteye").path, withDestinationPath: "first")

        let resolved = CommandPaths.resolvingLinks(bin.appendingPathComponent("lefteye"))
        #expect(resolved.path == CommandPaths.resolvingLinks(helper).path)
        #expect(CommandPaths.containingApp(of: resolved)?.lastPathComponent == "Lefteye.app")
    }
}

struct TemporaryFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("LefteyeCommandTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
