import Foundation
import Testing

@testable import LefteyeCommand

@Suite struct TerminalCommandLinkTests {
    let manager = FileManager.default

    func makeApp(at app: URL, identifier: String = "com.lefteye.Lefteye") throws -> URL {
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try manager.createDirectory(at: helpers, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": identifier]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
        let helper = helpers.appendingPathComponent("lefteye")
        try Data().write(to: helper)
        return helper
    }

    func setUp(_ root: borrowing TemporaryFolder) throws -> TerminalCommandLink {
        let helper = try makeApp(at: root.url.appendingPathComponent("Lefteye.app"))
        let bin = root.url.appendingPathComponent("bin")
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        return TerminalCommandLink(helper: helper, link: bin.appendingPathComponent("lefteye"))
    }

    func entries(in folder: URL) throws -> [String] {
        try manager.contentsOfDirectory(atPath: folder.path).sorted()
    }

    @Test func emptyWritableFolderIsReady() throws {
        let root = try TemporaryFolder()
        #expect(try setUp(root).state() == .ready)
    }

    @Test func installCreatesTheLink() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try link.install()
        #expect(try manager.destinationOfSymbolicLink(atPath: link.link.path) == link.helper.path)
        #expect(link.state() == .installed)
        #expect(try entries(in: link.link.deletingLastPathComponent()) == ["lefteye"])
    }

    @Test func linkToAnotherLefteyeIsReplacedInPlace() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let other = try makeApp(at: root.url.appendingPathComponent("Old/Lefteye 2.app"))
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: other.path)
        #expect(link.state() == .ready)
        try link.install()
        #expect(link.state() == .installed)
        #expect(try entries(in: link.link.deletingLastPathComponent()) == ["lefteye"])
    }

    @Test func danglingLinkIntoALefteyeAppIsReplaced() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try manager.createSymbolicLink(
            atPath: link.link.path, withDestinationPath: "/Volumes/Lefteye/Lefteye.app/Contents/Helpers/lefteye")
        #expect(link.state() == .ready)
        try link.install()
        #expect(link.state() == .installed)
    }

    @Test func linkThroughAnotherLinkCountsAsInstalled() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let alias = root.url.appendingPathComponent("Alias.app")
        try manager.createSymbolicLink(atPath: alias.path, withDestinationPath: root.url.appendingPathComponent("Lefteye.app").path)
        try manager.createSymbolicLink(
            atPath: link.link.path, withDestinationPath: alias.appendingPathComponent("Contents/Helpers/lefteye").path)
        #expect(link.state() == .installed)
    }

    @Test func linkToAnotherProgramIsLeftAlone() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let program = root.url.appendingPathComponent("Cellar/lefteye/1.0/bin/lefteye")
        try manager.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: program)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: "../Cellar/lefteye/1.0/bin/lefteye")
        #expect(link.state() == .foreignLink(program.path))
        #expect(throws: TerminalCommandLink.InstallError.self) { try link.install() }
        #expect(try manager.destinationOfSymbolicLink(atPath: link.link.path) == "../Cellar/lefteye/1.0/bin/lefteye")
    }

    @Test func linkToAnotherAppsHelperIsLeftAlone() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let other = try makeApp(at: root.url.appendingPathComponent("Other.app"), identifier: "com.example.Other")
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: other.path)
        #expect(link.state() == .foreignLink(other.path))
        #expect(throws: TerminalCommandLink.InstallError.self) { try link.install() }
    }

    @Test func danglingLinkElsewhereIsLeftAlone() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: "/opt/gone/lefteye")
        #expect(link.state() == .foreignLink("/opt/gone/lefteye"))
    }

    @Test func linkToAFolderIsLeftAlone() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: root.url.path)
        #expect(link.state() == .foreignLink(root.url.path))
    }

    @Test func foreignLinkInReadOnlyFolderIsStillNamed() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: "/opt/other/lefteye")
        let bin = link.link.deletingLastPathComponent()
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bin.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path) }
        #expect(link.state() == .foreignLink("/opt/other/lefteye"))
    }

    @Test func missingFolderIsBlocked() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let elsewhere = TerminalCommandLink(helper: link.helper, link: root.url.appendingPathComponent("none/bin/lefteye"))
        #expect(elsewhere.state() == .blocked)
    }

    @Test func readOnlyFolderIsBlocked() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let bin = link.link.deletingLastPathComponent()
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bin.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path) }
        #expect(link.state() == .blocked)
        #expect(throws: (any Error).self) { try link.install() }
    }

    @Test func regularFileInTheWayIsOccupied() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try Data("#!/bin/sh\n".utf8).write(to: link.link)
        #expect(link.state() == .occupied)
        #expect(throws: TerminalCommandLink.InstallError.self) { try link.install() }
        #expect(try Data(contentsOf: link.link) == Data("#!/bin/sh\n".utf8))
    }

    @Test func folderInTheWayIsOccupied() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try manager.createDirectory(at: link.link, withIntermediateDirectories: false)
        #expect(link.state() == .occupied)
    }

    @Test func commandOnlyReplacesALefteyeLink() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        #expect(!link.administratorCommand.contains("ln -sf"))
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: "/Old/Lefteye.app/Contents/Helpers/lefteye")
        #expect(link.administratorCommand.contains(" ln -sfh "))
        try manager.removeItem(at: link.link)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: "/opt/other/lefteye")
        #expect(link.administratorCommand.contains(" ln -sh "))
        #expect(!link.administratorCommand.contains("-sf"))
        try manager.removeItem(at: link.link)
        try Data().write(to: link.link)
        #expect(!link.administratorCommand.contains("-sf"))
    }

    @Test func commandDoesNotFollowAForeignLinkToAFolder() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        let elsewhere = root.url.appendingPathComponent("elsewhere")
        try manager.createDirectory(at: elsewhere, withIntermediateDirectories: false)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: elsewhere.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", link.administratorCommand.replacingOccurrences(of: "sudo ", with: "")]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus != 0)
        #expect(try manager.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
        #expect(link.state() == .foreignLink(elsewhere.path))
    }

    @Test func commandReplacesAnotherLefteyeLink() throws {
        let root = try TemporaryFolder()
        let link = try setUp(root)
        try manager.createSymbolicLink(atPath: link.link.path, withDestinationPath: "/Old/Lefteye.app/Contents/Helpers/lefteye")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", link.administratorCommand.replacingOccurrences(of: "sudo ", with: "")]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(link.state() == .installed)
    }

    @Test func standardCommand() {
        let link = TerminalCommandLink(
            helper: URL(fileURLWithPath: "/Applications/Lefteye.app/Contents/Helpers/lefteye"),
            link: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/bin/lefteye"))
        #expect(link.administratorCommand.hasPrefix("sudo mkdir -p /nonexistent-"))
        #expect(link.administratorCommand.contains(" && sudo ln -sh /Applications/Lefteye.app/Contents/Helpers/lefteye /nonexistent-"))
    }

    @Test func commandQuotesWithSingleQuotes() {
        let path = "/Users/a/My \"Apps\" it's!/$x `y`/Lefteye.app/Contents/Helpers/lefteye"
        #expect(TerminalCommandLink.quoted(path) == #"'/Users/a/My "Apps" it'\''s!/$x `y`/Lefteye.app/Contents/Helpers/lefteye'"#)
        #expect(TerminalCommandLink.quoted("/usr/local/bin") == "/usr/local/bin")
        #expect(TerminalCommandLink.quoted("/a b") == "'/a b'")
        #expect(TerminalCommandLink.quoted("/été") == "'/été'")
    }

    @Test func controlCharactersUseAnsiQuoting() {
        #expect(TerminalCommandLink.quoted("/a\nb's\\c\t") == #"$'/a\nb\'s\\c\t'"#)
        #expect(TerminalCommandLink.quoted("/a\u{1}") == #"$'/a\x01'"#)
    }

    @Test func quotedPathsSurviveTheShell() throws {
        for path in ["/a b/it's!/$HOME `x`\\\"q\"", "/new\nline/ta\tb/\u{7f}", "/été 日本/ok"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-c", "printf %s \(TerminalCommandLink.quoted(path))"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(String(decoding: output, as: UTF8.self) == path)
        }
    }

    @Test func translocatedAppMustMove() {
        let moved = TerminalCommandLink(
            helper: URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/ABC/d/Lefteye.app/Contents/Helpers/lefteye"))
        #expect(moved.placement == .translocated)
        #expect(TerminalCommandLink.placement(of: moved.helper, readOnly: false, removable: false) == .translocated)
    }

    @Test func readOnlyOrRemovableVolumeMustMove() {
        let helper = URL(fileURLWithPath: "/Volumes/Lefteye/Lefteye.app/Contents/Helpers/lefteye")
        #expect(TerminalCommandLink.placement(of: helper, readOnly: true, removable: false) == .temporaryVolume)
        #expect(TerminalCommandLink.placement(of: helper, readOnly: false, removable: true) == .temporaryVolume)
        #expect(TerminalCommandLink.placement(of: helper, readOnly: false, removable: false) == .permanent)
    }

    @Test func appOnTheStartupDiskIsPermanent() throws {
        let root = try TemporaryFolder()
        #expect(try setUp(root).placement == .permanent)
    }
}
